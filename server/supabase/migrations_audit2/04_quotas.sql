create table if not exists public.study_os_limits (
  key text primary key,
  value bigint not null
);
insert into public.study_os_limits (key, value) values
  ('account_bytes', 1048576),
  ('day_bytes', 204800),
  ('db_guard_bytes', 419430400),
  ('young_days', 7),
  ('big_account_bytes', 524288),
  ('strikes_to_block', 3),
  ('signups_per_ip_hour', 20),
  ('db_full', 0)
on conflict (key) do nothing;
alter table public.study_os_limits enable row level security;
revoke all on public.study_os_limits from anon, authenticated;

create or replace function public.study_os_limit(p_key text)
returns bigint language sql stable security definer set search_path = '' as $$
  select value from public.study_os_limits where key = p_key
$$;
revoke all on function public.study_os_limit(text) from public, anon, authenticated;

create table if not exists public.study_os_usage (
  sync_user_id text primary key,
  bytes bigint not null default 0,
  day date not null default current_date,
  day_bytes bigint not null default 0,
  first_day date not null default current_date,
  strikes int not null default 0,
  strike_day date,
  blocked boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.study_os_usage add column if not exists strike_at timestamptz;
alter table public.study_os_usage enable row level security;
revoke all on public.study_os_usage from anon, authenticated;

create table if not exists public.study_os_blocked (
  id bigserial primary key,
  sync_user_id text,
  email text,
  ip inet,
  reason text not null,
  bytes bigint,
  blocked_at timestamptz not null default now()
);
create index if not exists study_os_blocked_user on public.study_os_blocked (sync_user_id);
alter table public.study_os_blocked enable row level security;
revoke all on public.study_os_blocked from anon, authenticated;

create table if not exists public.study_os_signups (
  ip inet not null,
  at timestamptz not null default now()
);
create index if not exists study_os_signups_ip_at on public.study_os_signups (ip, at);
alter table public.study_os_signups enable row level security;
revoke all on public.study_os_signups from anon, authenticated;

create or replace function public.study_os_quota()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  uid text;
  me uuid := (select auth.uid());
  delta bigint := 0;
  u public.study_os_usage%rowtype;
  reason text;
  made timestamptz;
  mail text;
begin
  if tg_op = 'DELETE' then
    uid := old.sync_user_id;
    delta := -octet_length(to_jsonb(old)::text);
  elsif tg_op = 'UPDATE' then
    uid := new.sync_user_id;
    delta := octet_length(to_jsonb(new)::text) - octet_length(to_jsonb(old)::text);
  else
    uid := new.sync_user_id;
    delta := octet_length(to_jsonb(new)::text);
  end if;
  if uid is null or uid = '' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  insert into public.study_os_usage (sync_user_id) values (uid)
  on conflict (sync_user_id) do nothing;
  select * into u from public.study_os_usage where sync_user_id = uid for update;
  if u.day <> current_date then
    u.day := current_date;
    u.day_bytes := 0;
  end if;

  if me is not null and delta > 0 then
    select created_at, email into made, mail from auth.users where id = me;
    if not found then
      raise exception 'account deleted' using errcode = '42501';
    end if;
    if u.blocked then
      reason := 'blocked';
    elsif u.bytes + delta > public.study_os_limit('account_bytes') then
      reason := 'account_bytes';
    elsif u.first_day <> current_date
          and u.day_bytes + delta > public.study_os_limit('day_bytes') then
      reason := 'day_bytes';
    elsif public.study_os_limit('db_full') = 1
          and (made > now() - make_interval(days => public.study_os_limit('young_days')::int)
               or u.bytes > public.study_os_limit('big_account_bytes')) then
      reason := 'db_full';
    end if;

    if reason is not null then
      if reason in ('account_bytes', 'day_bytes')
         and (u.strike_at is null or u.strike_at < now() - interval '10 minutes') then
        if u.strike_day is distinct from current_date then
          u.strike_day := current_date;
          u.strikes := 0;
        end if;
        u.strikes := u.strikes + 1;
        u.strike_at := now();
        if not u.blocked and u.strikes >= public.study_os_limit('strikes_to_block') then
          u.blocked := true;
          insert into public.study_os_blocked (sync_user_id, email, reason, bytes)
          values (uid, mail, reason, u.bytes);
        end if;
      end if;
      update public.study_os_usage
         set day = u.day, day_bytes = u.day_bytes, strikes = u.strikes,
             strike_day = u.strike_day, strike_at = u.strike_at,
             blocked = u.blocked, updated_at = now()
       where sync_user_id = uid;
      return null; -- skipped: the row is not written
    end if;
  end if;

  update public.study_os_usage
     set bytes = greatest(0, u.bytes + delta),
         day = u.day,
         day_bytes = u.day_bytes + greatest(delta, 0),
         updated_at = now()
   where sync_user_id = uid;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke all on function public.study_os_quota() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array[
    'study_os_tasks', 'study_os_slots', 'study_os_habits', 'study_os_habit_logs',
    'study_os_habit_years', 'study_os_subject_tasks', 'study_os_kv', 'study_os_deleted'
  ] loop
    execute format('drop trigger if exists a_quota on public.%I', t);
    execute format(
      'create trigger a_quota before insert or update or delete on public.%I
         for each row execute function public.study_os_quota()', t);
  end loop;
end $$;

drop policy if exists "own rows" on public.study_os_archive;
create policy "own rows read" on public.study_os_archive
  for select to authenticated
  using (sync_user_id = (select auth.uid())::text);

insert into public.study_os_usage (sync_user_id, bytes, first_day)
select sync_user_id, sum(b), current_date from (
  select sync_user_id, octet_length(to_jsonb(x)::text) b from public.study_os_tasks x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_slots x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habits x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habit_logs x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habit_years x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_subject_tasks x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_kv x
  union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_deleted x
) s group by sync_user_id
on conflict (sync_user_id) do update set bytes = excluded.bytes;

create or replace function public.study_os_quota_status()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'bytes', coalesce(u.bytes, 0),
    'limit', public.study_os_limit('account_bytes'),
    'day_bytes', case when u.day = current_date then coalesce(u.day_bytes, 0) else 0 end,
    'day_limit', public.study_os_limit('day_bytes'),
    'blocked', coalesce(u.blocked, false),
    'db_full', public.study_os_limit('db_full') = 1)
  from (select 1) one
  left join public.study_os_usage u on u.sync_user_id = (select auth.uid())::text
$$;
revoke all on function public.study_os_quota_status() from public, anon;
grant execute on function public.study_os_quota_status() to authenticated;

create or replace function public.study_os_before_user_created(event jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_ip inet;
  n int;
begin
  begin
    v_ip := (event->'metadata'->>'ip_address')::inet;
  exception when others then
    v_ip := null;
  end;
  if v_ip is null then return '{}'::jsonb; end if;
  select count(*) into n from public.study_os_signups
   where study_os_signups.ip = v_ip
     and at > now() - interval '1 hour';
  if n >= public.study_os_limit('signups_per_ip_hour') then
    if not exists (select 1 from public.study_os_blocked b
                    where b.ip = v_ip
                      and b.blocked_at > now() - interval '1 hour') then
      insert into public.study_os_blocked (ip, reason) values (v_ip, 'signups_per_ip');
    end if;
    return jsonb_build_object('error', jsonb_build_object(
      'message', 'Too many new accounts from this network. Try again later.',
      'http_code', 429));
  end if;
  insert into public.study_os_signups (ip) values (v_ip);
  return '{}'::jsonb;
end $$;
revoke all on function public.study_os_before_user_created(jsonb) from public, anon, authenticated;
grant execute on function public.study_os_before_user_created(jsonb) to supabase_auth_admin;
grant usage on schema public to supabase_auth_admin;
grant select, insert on public.study_os_signups to supabase_auth_admin;
grant select, insert on public.study_os_blocked to supabase_auth_admin;
grant usage on sequence public.study_os_blocked_id_seq to supabase_auth_admin;
grant select on public.study_os_limits to supabase_auth_admin;
create policy "auth admin" on public.study_os_signups to supabase_auth_admin using (true) with check (true);
create policy "auth admin" on public.study_os_blocked to supabase_auth_admin using (true) with check (true);
create policy "auth admin" on public.study_os_limits for select to supabase_auth_admin using (true);

create or replace function public.study_os_check_db_size()
returns void language sql security definer set search_path = '' as $$
  update public.study_os_limits
     set value = (pg_database_size(current_database())
                  > public.study_os_limit('db_guard_bytes'))::int
   where key = 'db_full';
  update public.study_os_blocked set ip = null
   where ip is not null and blocked_at < now() - interval '30 days';
  delete from public.study_os_signups where at < now() - interval '2 days';
$$;
revoke all on function public.study_os_check_db_size() from public, anon, authenticated;

select cron.schedule('study_os_check_db_size', '*/10 * * * *', 'select public.study_os_check_db_size()');
