create table if not exists public.study_os_tasks (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_tasks_size
    check (octet_length(data::text) <= 32768 and length(id) <= 200)
);

create table if not exists public.study_os_slots (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_slots_size
    check (octet_length(data::text) <= 32768 and length(id) <= 200)
);

create table if not exists public.study_os_habits (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_habits_size
    check (octet_length(data::text) <= 32768 and length(id) <= 200)
);

create table if not exists public.study_os_habit_logs (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_habit_logs_size
    check (octet_length(data::text) <= 8192 and length(id) <= 260)
);

create table if not exists public.study_os_subject_tasks (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_subject_tasks_size
    check (octet_length(data::text) <= 32768 and length(id) <= 200)
);

create table if not exists public.study_os_kv (
  sync_user_id text not null,
  key text not null,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (sync_user_id, key),
  constraint study_os_kv_size
    check (octet_length(value::text) <= 262144 and length(key) <= 100)
);

create table if not exists public.study_os_deleted (
  sync_user_id text not null,
  kind text not null check (kind in ('task', 'slot', 'habit', 'log', 'subject')),
  id text not null,
  deleted_at timestamptz not null default now(),
  primary key (sync_user_id, kind, id),
  constraint study_os_deleted_size check (length(id) <= 260)
);

drop index if exists public.idx_study_os_tasks_user;
drop index if exists public.idx_study_os_slots_user;
drop index if exists public.idx_study_os_habits_user;
drop index if exists public.idx_study_os_habit_logs_user;
drop index if exists public.idx_study_os_subject_tasks_user;

do $$
declare t text;
begin
  foreach t in array array['study_os_tasks', 'study_os_slots', 'study_os_habits',
                           'study_os_habit_logs', 'study_os_subject_tasks',
                           'study_os_kv', 'study_os_deleted'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "own rows" on public.%I', t);
    execute format(
      'create policy "own rows" on public.%I for all to authenticated '
      'using (sync_user_id = (select auth.uid())::text) '
      'with check (sync_user_id = (select auth.uid())::text)', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke truncate, trigger, references on public.%I from authenticated', t);
  end loop;
end $$;

create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in'; end if;
  delete from public.study_os_tasks      where sync_user_id = uid::text;
  delete from public.study_os_slots      where sync_user_id = uid::text;
  delete from public.study_os_habits     where sync_user_id = uid::text;
  delete from public.study_os_habit_logs where sync_user_id = uid::text;
  delete from public.study_os_subject_tasks where sync_user_id = uid::text;
  delete from public.study_os_kv         where sync_user_id = uid::text;
  delete from public.study_os_deleted    where sync_user_id = uid::text;
  delete from auth.users where id = uid;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

do $$
declare t text;
begin
  foreach t in array array['study_os_tasks', 'study_os_slots', 'study_os_habits',
                           'study_os_habit_logs', 'study_os_subject_tasks',
                           'study_os_kv', 'study_os_deleted'] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

create or replace function public.study_os_touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

create or replace function public.study_os_touch_deleted_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.deleted_at := now();
  return new;
end $$;

revoke all on function public.study_os_touch_updated_at() from public, anon, authenticated;
revoke all on function public.study_os_touch_deleted_at() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['study_os_tasks', 'study_os_slots', 'study_os_habits',
                           'study_os_habit_logs', 'study_os_subject_tasks'] loop
    execute format('drop trigger if exists touch_updated_at on public.%I', t);
    execute format('create trigger touch_updated_at before insert or update on public.%I '
                   'for each row execute function public.study_os_touch_updated_at()', t);
    execute format('create index if not exists %I on public.%I (sync_user_id, updated_at)',
                   'idx_' || t || '_user_updated', t);
  end loop;
end $$;

drop trigger if exists touch_updated_at on public.study_os_kv;
create trigger touch_updated_at before insert or update on public.study_os_kv
  for each row execute function public.study_os_touch_updated_at();

create or replace function public.study_os_delete_habit_logs()
returns trigger language plpgsql set search_path = '' as $$
begin
  delete from public.study_os_habit_logs l
   where l.sync_user_id = old.sync_user_id
     and length(l.id) = length(old.id) + 11
     and left(l.id, length(old.id) + 1) = old.id || '_';
  return old;
end $$;
revoke all on function public.study_os_delete_habit_logs() from public, anon, authenticated;
drop trigger if exists delete_habit_logs on public.study_os_habits;
create trigger delete_habit_logs after delete on public.study_os_habits
  for each row execute function public.study_os_delete_habit_logs();

drop trigger if exists touch_deleted_at on public.study_os_deleted;
create trigger touch_deleted_at before insert or update on public.study_os_deleted
  for each row execute function public.study_os_touch_deleted_at();
create index if not exists idx_study_os_deleted_user_deleted
  on public.study_os_deleted (sync_user_id, deleted_at);

create or replace function public.study_os_obj(d jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
begin
  if jsonb_typeof(d) = 'string' then
    return (d #>> '{}')::jsonb;
  end if;
  return d;
exception when others then
  return null;
end $$;
revoke all on function public.study_os_obj(jsonb) from public, anon;

create table if not exists public.study_os_habit_years (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_habit_years_size
    check (octet_length(data::text) <= 1024 and length(id) <= 220)
);
comment on table public.study_os_habit_years is
  'id: <habitId>_y<year>. data.bits: base64 of 46 bytes, bit n is day n + 1 of the year, lowest bit first.';

create table if not exists public.study_os_archive (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_archive_size
    check (octet_length(data::text) <= 1048576 and length(id) <= 60)
);

do $$
declare t text;
begin
  foreach t in array array['study_os_habit_years', 'study_os_archive'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "own rows" on public.%I', t);
    execute format(
      'create policy "own rows" on public.%I for all to authenticated '
      'using (sync_user_id = (select auth.uid())::text) '
      'with check (sync_user_id = (select auth.uid())::text)', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke truncate, trigger, references on public.%I from authenticated', t);
    execute format('drop trigger if exists touch_updated_at on public.%I', t);
    execute format('create trigger touch_updated_at before insert or update on public.%I '
                   'for each row execute function public.study_os_touch_updated_at()', t);
    execute format('create index if not exists %I on public.%I (sync_user_id, updated_at)',
                   'idx_' || t || '_user_updated', t);
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

create or replace function public.study_os_try_date(p_text text)
returns date language plpgsql immutable set search_path = '' as $$
begin
  if p_text is null or p_text !~ '^\d{4}-\d{2}-\d{2}$' then
    return null;
  end if;
  return p_text::date;
exception when others then
  return null;
end $$;
revoke all on function public.study_os_try_date(text) from public, anon;
grant execute on function public.study_os_try_date(text) to authenticated;

create or replace function public.study_os_upsert_archive_chunk(
  p_user text,
  p_kind text,
  p_month text,
  p_items jsonb,
  p_order text default 'logical_date'
) returns void language plpgsql security definer set search_path = '' as $$
declare
  base_id text := p_kind || '_' || p_month;
  target_id text;
  cur_bytes int;
  add_bytes int := octet_length(p_items::text);
  part int := 1;
begin
  update public.study_os_archive a
     set data = jsonb_set(a.data, '{items}', (
       select coalesce(jsonb_agg(e order by e->>p_order), '[]'::jsonb)
         from jsonb_array_elements(a.data->'items') e
        where not exists (select 1 from jsonb_array_elements(p_items) f
                           where f->>'id' = e->>'id')
     ))
   where a.sync_user_id = p_user
     and (a.id = base_id or a.id like base_id || '_p%')
     and exists (
       select 1 from jsonb_array_elements(a.data->'items') e
        where exists (select 1 from jsonb_array_elements(p_items) f
                       where f->>'id' = e->>'id')
     );

  loop
    target_id := case when part = 1 then base_id else base_id || '_p' || part end;
    select octet_length(a.data::text) into cur_bytes
      from public.study_os_archive a
     where a.sync_user_id = p_user and a.id = target_id;
    if not found then
      insert into public.study_os_archive (id, sync_user_id, data)
      values (target_id, p_user, jsonb_build_object('kind', p_kind, 'month', p_month, 'items', p_items));
      return;
    end if;
    if cur_bytes + add_bytes <= 524288 then
      update public.study_os_archive a
         set data = jsonb_set(a.data, '{items}', (
           select coalesce(jsonb_agg(e order by e->>p_order), '[]'::jsonb)
             from (
               select e from jsonb_array_elements(a.data->'items') e
               union all
               select f from jsonb_array_elements(p_items) f
             ) s(e)))
       where a.sync_user_id = p_user and a.id = target_id;
      return;
    end if;
    part := part + 1;
  end loop;
end $$;
revoke all on function public.study_os_upsert_archive_chunk(text, text, text, jsonb, text) from public, anon, authenticated;

create or replace function public.study_os_pack_old_habit_days()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  b bytea;
  d date;
  n int := 0;
begin
  for r in
    select l.sync_user_id,
           o->>'habit_id' as habit_id,
           extract(year from public.study_os_try_date(o->>'logical_date'))::int as y,
           array_agg(public.study_os_try_date(o->>'logical_date')) as days,
           array_agg(l.id) as ids
      from public.study_os_habit_logs l
      cross join lateral (select public.study_os_obj(l.data) as o) x
     where o is not null
       and coalesce(o->>'habit_id', '') <> ''
       and public.study_os_try_date(o->>'logical_date') < current_date - 366
       and coalesce(o->>'completed_count', '1') <> '0'
     group by 1, 2, 3
  loop
    begin
      insert into public.study_os_habit_years (id, sync_user_id, data)
      values (r.habit_id || '_y' || r.y, r.sync_user_id, jsonb_build_object(
        'habit_id', r.habit_id, 'year', r.y,
        'bits', encode(decode(repeat('00', 46), 'hex'), 'base64')))
      on conflict (id, sync_user_id) do nothing;
      select decode(data->>'bits', 'base64') into b
        from public.study_os_habit_years
       where id = r.habit_id || '_y' || r.y and sync_user_id = r.sync_user_id
         for update;
      foreach d in array r.days loop
        b := set_bit(b, d - make_date(r.y, 1, 1), 1);
      end loop;
      update public.study_os_habit_years
         set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
       where id = r.habit_id || '_y' || r.y and sync_user_id = r.sync_user_id;
      delete from public.study_os_habit_logs
       where sync_user_id = r.sync_user_id and id = any(r.ids);
      n := n + cardinality(r.ids);
    exception when others then
      raise warning 'study_os_pack_old_habit_days: % % skipped: %',
        r.sync_user_id, r.habit_id, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function public.study_os_pack_old_habit_days() from public, anon, authenticated;

create or replace function public.study_os_archive_old_tasks()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  n int := 0;
begin
  for r in
    select t.sync_user_id,
           left(o->>'logical_date', 7) as month,
           jsonb_agg(jsonb_strip_nulls(o - 'alarm_id') order by o->>'logical_date') as items,
           array_agg(t.id) as ids
      from public.study_os_tasks t
      cross join lateral (select public.study_os_obj(t.data) as o) x
     where o is not null
       and public.study_os_try_date(o->>'logical_date') < current_date - 1
     group by 1, 2
  loop
    begin
      perform public.study_os_upsert_archive_chunk(r.sync_user_id, 'task', r.month, r.items, 'logical_date');
      delete from public.study_os_tasks
       where sync_user_id = r.sync_user_id and id = any(r.ids);
      n := n + cardinality(r.ids);
    exception when others then
      raise warning 'study_os_archive_old_tasks: % % skipped: %',
        r.sync_user_id, r.month, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function public.study_os_archive_old_tasks() from public, anon, authenticated;

create or replace function public.study_os_prune_deleted()
returns integer language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  delete from public.study_os_deleted where deleted_at < now() - interval '400 days';
  get diagnostics n = row_count;
  begin
    delete from cron.job_run_details where end_time < now() - interval '14 days';
  exception when others then
    null;
  end;
  return n;
end $$;
revoke all on function public.study_os_prune_deleted() from public, anon, authenticated;

create or replace function public.study_os_delete_habit_logs()
returns trigger language plpgsql set search_path = '' as $$
begin
  delete from public.study_os_habit_logs l
   where l.sync_user_id = old.sync_user_id
     and length(l.id) = length(old.id) + 11
     and left(l.id, length(old.id) + 1) = old.id || '_';
  delete from public.study_os_habit_years y
   where y.sync_user_id = old.sync_user_id
     and y.data->>'habit_id' = old.id;
  return old;
end $$;
revoke all on function public.study_os_delete_habit_logs() from public, anon, authenticated;

create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in'; end if;
  delete from public.study_os_tasks         where sync_user_id = uid::text;
  delete from public.study_os_slots         where sync_user_id = uid::text;
  delete from public.study_os_habits        where sync_user_id = uid::text;
  delete from public.study_os_habit_logs    where sync_user_id = uid::text;
  delete from public.study_os_habit_years   where sync_user_id = uid::text;
  delete from public.study_os_archive       where sync_user_id = uid::text;
  delete from public.study_os_subject_tasks where sync_user_id = uid::text;
  delete from public.study_os_kv            where sync_user_id = uid::text;
  delete from public.study_os_deleted       where sync_user_id = uid::text;
  delete from public.study_os_usage         where sync_user_id = uid::text;
  delete from public.study_os_blocked       where sync_user_id = uid::text;
  delete from auth.users where id = uid;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

create or replace function public.delete_my_cloud_data()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in'; end if;
  delete from public.study_os_tasks         where sync_user_id = uid::text;
  delete from public.study_os_slots         where sync_user_id = uid::text;
  delete from public.study_os_habits        where sync_user_id = uid::text;
  delete from public.study_os_habit_logs    where sync_user_id = uid::text;
  delete from public.study_os_habit_years   where sync_user_id = uid::text;
  delete from public.study_os_archive       where sync_user_id = uid::text;
  delete from public.study_os_subject_tasks where sync_user_id = uid::text;
  delete from public.study_os_kv            where sync_user_id = uid::text;
  delete from public.study_os_deleted       where sync_user_id = uid::text;
  insert into public.study_os_usage (sync_user_id, bytes, wiped_at, updated_at)
  values (uid::text, 0, now(), now())
  on conflict (sync_user_id) do update
     set bytes = 0,
         wiped_at = now(),
         updated_at = now();
end $$;
revoke all on function public.delete_my_cloud_data() from public, anon;
grant execute on function public.delete_my_cloud_data() to authenticated;

create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname = 'study_os_prune_deleted';
select cron.schedule('study_os_prune_deleted', '10 3 * * *',
  $$select public.study_os_prune_deleted()$$);

create or replace function public.study_os_merge_habit_year(p_habit_id text, p_year integer, p_bits text)
returns text language plpgsql set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  rid text;
  b bytea;
  add bytea;
  i int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_habit_id is null or p_habit_id = '' or length(p_habit_id) > 200
     or p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  add := decode(p_bits, 'base64');
  if length(add) <> 46 then raise exception 'bad bits' using errcode = '22023'; end if;
  rid := p_habit_id || '_y' || p_year;
  insert into public.study_os_habit_years (id, sync_user_id, data)
  values (rid, uid, jsonb_build_object('habit_id', p_habit_id, 'year', p_year, 'bits', p_bits))
  on conflict (id, sync_user_id) do nothing;
  if found then return p_bits; end if;
  select decode(data->>'bits', 'base64') into b
    from public.study_os_habit_years where id = rid and sync_user_id = uid for update;
  for i in 0..45 loop
    b := set_byte(b, i, get_byte(b, i) | get_byte(add, i));
  end loop;
  update public.study_os_habit_years
     set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
   where id = rid and sync_user_id = uid;
  return encode(b, 'base64');
end $$;
revoke all on function public.study_os_merge_habit_year(text, integer, text) from public, anon;
grant execute on function public.study_os_merge_habit_year(text, integer, text) to authenticated;

create or replace function public.study_os_set_habit_day(p_habit_id text, p_day date, p_done boolean)
returns boolean language plpgsql set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  y int;
  rid text;
  b bytea;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_habit_id is null or p_habit_id = '' or length(p_habit_id) > 200
     or p_day is null or p_done is null then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  y := extract(year from p_day)::int;
  rid := p_habit_id || '_y' || y;
  if not p_done then
    delete from public.study_os_habit_logs
     where sync_user_id = uid and id = p_habit_id || '_' || to_char(p_day, 'YYYY-MM-DD');
  end if;
  if p_done then
    insert into public.study_os_habit_years (id, sync_user_id, data)
    values (rid, uid, jsonb_build_object(
      'habit_id', p_habit_id, 'year', y,
      'bits', encode(decode(repeat('00', 46), 'hex'), 'base64')))
    on conflict (id, sync_user_id) do nothing;
  end if;
  select decode(data->>'bits', 'base64') into b
    from public.study_os_habit_years
   where id = rid and sync_user_id = uid
     for update;
  if b is null then return not p_done; end if;
  b := set_bit(b, p_day - make_date(y, 1, 1), case when p_done then 1 else 0 end);
  update public.study_os_habit_years
     set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
   where id = rid and sync_user_id = uid;
  return true;
end $$;
revoke all on function public.study_os_set_habit_day(text, date, boolean) from public, anon;
grant execute on function public.study_os_set_habit_day(text, date, boolean) to authenticated;

create table if not exists public.study_os_limits (
  key text primary key,
  value bigint not null
);
insert into public.study_os_limits (key, value) values
  ('account_bytes', 20971520),
  ('day_bytes', 204800),
  ('db_guard_bytes', 419430400),
  ('young_days', 7),
  ('big_account_bytes', 10485760),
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
  strike_at timestamptz,
  blocked boolean not null default false,
  wiped_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.study_os_usage add column if not exists strike_at timestamptz;
alter table public.study_os_usage add column if not exists wiped_at timestamptz;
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
comment on table public.study_os_blocked is
  'To unblock: delete the row and, for an account, set blocked = false in study_os_usage.';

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
  r jsonb;
  present boolean := false;
begin
  if tg_op = 'INSERT' then
    r := to_jsonb(new);
    if tg_table_name = 'study_os_kv' then
      select exists(select 1 from public.study_os_kv
                    where sync_user_id = new.sync_user_id and key = r->>'key')
        into present;
    else
      execute format('select exists(select 1 from public.%I where id = $1 and sync_user_id = $2)',
                     tg_table_name)
        into present using r->>'id', new.sync_user_id;
    end if;
    if present then
      return new;
    end if;
    uid := new.sync_user_id;
    delta := octet_length(r::text);
  elsif tg_op = 'DELETE' then
    uid := old.sync_user_id;
    delta := -octet_length(to_jsonb(old)::text);
  else
    uid := new.sync_user_id;
    delta := octet_length(to_jsonb(new)::text) - octet_length(to_jsonb(old)::text);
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
    if u.blocked and u.bytes + delta <= public.study_os_limit('account_bytes')
       and (u.first_day = current_date or u.day_bytes + delta <= public.study_os_limit('day_bytes')) then
      u.blocked := false;
      u.strikes := 0;
      delete from public.study_os_blocked where sync_user_id = uid;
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
    'study_os_habit_years', 'study_os_subject_tasks', 'study_os_kv'
  ] loop
    execute format('drop trigger if exists a_quota on public.%I', t);
    execute format(
      'create trigger a_quota before insert or update or delete on public.%I
         for each row execute function public.study_os_quota()', t);
  end loop;
  drop trigger if exists a_quota on public.study_os_deleted;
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
drop policy if exists "auth admin" on public.study_os_signups;
create policy "auth admin" on public.study_os_signups to supabase_auth_admin using (true) with check (true);
drop policy if exists "auth admin" on public.study_os_blocked;
create policy "auth admin" on public.study_os_blocked to supabase_auth_admin using (true) with check (true);
drop policy if exists "auth admin" on public.study_os_limits;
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

select cron.schedule('study_os_check_db_size', '0 * * * *', 'select public.study_os_check_db_size()');

create or replace function public.study_os_recalc_usage()
returns void language sql security definer set search_path = '' as $$
  with totals as (
    select sync_user_id, sum(b) as bytes from (
      select sync_user_id, octet_length(to_jsonb(x)::text) b from public.study_os_tasks x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_slots x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habits x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habit_logs x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_habit_years x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_subject_tasks x
      union all select sync_user_id, octet_length(to_jsonb(x)::text) from public.study_os_kv x
    ) s
    group by sync_user_id
  )
  insert into public.study_os_usage (sync_user_id, bytes, first_day)
  select sync_user_id, bytes, current_date from totals
  on conflict (sync_user_id) do update
     set bytes = excluded.bytes,
         updated_at = now();

  update public.study_os_usage u
     set bytes = 0, updated_at = now()
   where u.bytes <> 0
     and not exists (select 1 from public.study_os_tasks t where t.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_slots s where s.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_habits h where h.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_habit_logs l where l.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_habit_years y where y.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_subject_tasks st where st.sync_user_id = u.sync_user_id)
     and not exists (select 1 from public.study_os_kv k where k.sync_user_id = u.sync_user_id);
$$;
revoke all on function public.study_os_recalc_usage() from public, anon, authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'study_os_recalc_usage';
select cron.schedule('study_os_recalc_usage', '0 4 * * 0', $$select public.study_os_recalc_usage()$$);

create table if not exists public.app_release (
  platform text primary key
    check (platform in ('android', 'windows-x64', 'windows-arm64', 'web')),
  latest text not null,
  latest_build integer not null check (latest_build > 0),
  min_build integer not null default 0 check (min_build >= 0),
  url text not null default '',
  notes_uk text not null default '',
  notes_en text not null default '',
  updated_at timestamptz not null default now(),
  constraint app_release_min_le_latest check (min_build <= latest_build)
);

alter table public.app_release enable row level security;
comment on column public.app_release.min_build is
  'Builds below this number must update before they sync again. 0: every build may sync.';
comment on column public.app_release.url is
  'What the Update button opens. While it is empty, Android and Windows show no dialog.';

drop policy if exists "read releases" on public.app_release;
create policy "read releases" on public.app_release
  for select to anon, authenticated using (true);

grant select on public.app_release to anon, authenticated;
revoke insert, update, delete on public.app_release from anon, authenticated;

insert into public.app_release (platform, latest, latest_build, min_build, url)
values
  ('android', '1.0.0', 1, 0, ''),
  ('windows-x64', '1.0.0', 1, 0, ''),
  ('windows-arm64', '1.0.0', 1, 0, ''),
  ('web', '1.0.0', 1, 0, '')
on conflict (platform) do nothing;

create or replace function public.study_os_archive_old_slots()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  n int := 0;
begin
  for r in
    select s.sync_user_id,
           left(o->>'logicalDate', 7) as month,
           jsonb_agg(jsonb_strip_nulls(o - 'alarmId') order by o->>'logicalDate', o->>'startTime') as items,
           array_agg(s.id) as ids
      from public.study_os_slots s
      cross join lateral (select public.study_os_obj(s.data) as o) x
     where o is not null
       and public.study_os_try_date(o->>'logicalDate') < current_date - 1
     group by 1, 2
  loop
    begin
      perform public.study_os_upsert_archive_chunk(r.sync_user_id, 'slot', r.month, r.items, 'logicalDate');
      delete from public.study_os_slots
       where sync_user_id = r.sync_user_id and id = any(r.ids);
      n := n + cardinality(r.ids);
    exception when others then
      raise warning 'study_os_archive_old_slots: % % skipped: %',
        r.sync_user_id, r.month, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function public.study_os_archive_old_slots() from public, anon, authenticated;

create or replace function public.study_os_archive_old_subject_tasks()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  n int := 0;
begin
  for r in
    select st.sync_user_id,
           to_char(st.updated_at at time zone 'UTC', 'YYYY-MM') as month,
           jsonb_agg(o order by st.updated_at) as items,
           array_agg(st.id) as ids
      from public.study_os_subject_tasks st
      cross join lateral (select public.study_os_obj(st.data) as o) x
     where o is not null
       and o->>'status' = 'completed'
       and st.updated_at < now() - interval '30 days'
     group by 1, 2
  loop
    begin
      perform public.study_os_upsert_archive_chunk(r.sync_user_id, 'subject', r.month, r.items, 'id');
      delete from public.study_os_subject_tasks
       where sync_user_id = r.sync_user_id and id = any(r.ids);
      n := n + cardinality(r.ids);
    exception when others then
      raise warning 'study_os_archive_old_subject_tasks: % % skipped: %',
        r.sync_user_id, r.month, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function public.study_os_archive_old_subject_tasks() from public, anon, authenticated;

create or replace function public.study_os_unarchive_deleted()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.kind not in ('task', 'slot', 'subject') then return new; end if;
  update public.study_os_archive a
     set data = jsonb_set(a.data, '{items}', (
       select coalesce(jsonb_agg(e), '[]'::jsonb)
         from jsonb_array_elements(a.data->'items') e
        where e->>'id' is distinct from new.id))
   where a.sync_user_id = new.sync_user_id
     and a.id like new.kind || '\_%'
     and a.data->'items' @> jsonb_build_array(jsonb_build_object('id', new.id));
  return new;
end $$;
revoke all on function public.study_os_unarchive_deleted() from public, anon, authenticated;

drop trigger if exists unarchive_deleted on public.study_os_deleted;
create trigger unarchive_deleted after insert on public.study_os_deleted
  for each row execute function public.study_os_unarchive_deleted();

create index if not exists idx_study_os_archive_items_gin
  on public.study_os_archive using gin ((data->'items') jsonb_path_ops);


create or replace function public.study_os_set_habit_days(p_ops jsonb)
returns integer language plpgsql set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  op jsonb;
  v_habit_id text;
  v_day date;
  v_done boolean;
  ok boolean;
  n int := 0;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_ops is null or jsonb_typeof(p_ops) <> 'array' then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  if jsonb_array_length(p_ops) > 1000 then
    raise exception 'too many operations' using errcode = '22023';
  end if;
  for op in select * from jsonb_array_elements(p_ops) loop
    v_habit_id := op->>'habit_id';
    v_day := public.study_os_try_date(op->>'day');
    v_done := (op->>'done')::boolean;
    if v_habit_id is not null and v_day is not null and v_done is not null then
      ok := public.study_os_set_habit_day(v_habit_id, v_day, v_done);
      if not ok then
        return 0;
      end if;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function public.study_os_set_habit_days(jsonb) from public, anon;
grant execute on function public.study_os_set_habit_days(jsonb) to authenticated;

create or replace function public.study_os_merge_habit_years(p_items jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  item jsonb;
  v_habit_id text;
  v_year int;
  v_bits text;
  merged jsonb[] := '{}';
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  if jsonb_array_length(p_items) > 1000 then
    raise exception 'too many years' using errcode = '22023';
  end if;
  for item in select * from jsonb_array_elements(p_items) loop
    v_habit_id := item->>'habit_id';
    v_year := (item->>'year')::int;
    v_bits := item->>'bits';
    if v_habit_id is not null and v_year is not null and v_bits is not null then
      merged := merged || jsonb_build_object(
        'habit_id', v_habit_id,
        'year', v_year,
        'bits', public.study_os_merge_habit_year(v_habit_id, v_year, v_bits)
      );
    end if;
  end loop;
  return to_jsonb(merged);
end $$;
revoke all on function public.study_os_merge_habit_years(jsonb) from public, anon;
grant execute on function public.study_os_merge_habit_years(jsonb) to authenticated;

create or replace function public.study_os_sync_digest()
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  return jsonb_build_object(
    'server_time', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'tasks', (select max(updated_at) from public.study_os_tasks where sync_user_id = uid),
    'habits', (select max(updated_at) from public.study_os_habits where sync_user_id = uid),
    'habit_logs', (select max(updated_at) from public.study_os_habit_logs where sync_user_id = uid),
    'habit_years', (select max(updated_at) from public.study_os_habit_years where sync_user_id = uid),
    'subject_tasks', (select max(updated_at) from public.study_os_subject_tasks where sync_user_id = uid),
    'slots', (select max(updated_at) from public.study_os_slots where sync_user_id = uid),
    'deleted', (select max(deleted_at) from public.study_os_deleted where sync_user_id = uid),
    'kv', (select max(updated_at) from public.study_os_kv where sync_user_id = uid),
    'archive', (select max(updated_at) from public.study_os_archive where sync_user_id = uid)
  );
end $$;
revoke all on function public.study_os_sync_digest() from public, anon;
grant execute on function public.study_os_sync_digest() to authenticated;

create index if not exists idx_study_os_kv_user_updated
  on public.study_os_kv (sync_user_id, updated_at);

drop index if exists public.study_os_blocked_user;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.study_os_signups'::regclass and contype = 'p'
  ) then
    alter table public.study_os_signups
      add column if not exists id bigint generated always as identity primary key;
  end if;
end $$;

update public.study_os_limits set value = 20971520 where key = 'account_bytes';
update public.study_os_limits set value = 10485760 where key = 'big_account_bytes';

create or replace function public.study_os_row_limit_stmt()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  me text := (select auth.uid())::text;
  uid text;
  n bigint;
  cap constant bigint := case when tg_table_name = 'study_os_deleted' then 30000 else 100000 end;
begin
  if me is not null then
    if exists (select 1 from new_rows where sync_user_id is distinct from me) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  end if;
  for uid in select distinct sync_user_id from new_rows where sync_user_id is not null loop
    execute format('select count(*) from public.%I where sync_user_id = $1', tg_table_name)
      into n using uid;
    if n > cap and tg_table_name = 'study_os_deleted' then
      delete from public.study_os_deleted d
       using (
         select kind, id from public.study_os_deleted
          where sync_user_id = uid
          order by deleted_at, kind, id
          limit n - cap
       ) oldest
       where d.sync_user_id = uid and d.kind = oldest.kind and d.id = oldest.id;
    elsif n > cap then
      raise exception 'row limit reached for %', tg_table_name;
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.study_os_row_limit_stmt() from public, anon, authenticated;

do $$
declare tbl text;
begin
  foreach tbl in array array[
    'study_os_tasks', 'study_os_slots', 'study_os_habits',
    'study_os_habit_logs', 'study_os_habit_years',
    'study_os_subject_tasks', 'study_os_deleted',
    'study_os_kv', 'study_os_archive'
  ] loop
    execute format('drop trigger if exists row_limit on public.%I', tbl);
    execute format(
      'create trigger row_limit after insert on public.%I '
      'referencing new table as new_rows '
      'for each statement execute function public.study_os_row_limit_stmt()', tbl);
  end loop;
end $$;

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
  r jsonb;
  present boolean := false;
  jwt_iat double precision;
  lim_account bigint;
  lim_day bigint;
  lim_db_full bigint;
  lim_young_days bigint;
  lim_big_account bigint;
  lim_strikes bigint;
begin
  if tg_op = 'DELETE' then
    uid := old.sync_user_id;
    delta := -octet_length(to_jsonb(old)::text);
  elsif tg_op = 'UPDATE' then
    uid := new.sync_user_id;
    delta := octet_length(to_jsonb(new)::text) - octet_length(to_jsonb(old)::text);
  else
    uid := new.sync_user_id;
  end if;
  if me is not null and uid is distinct from me::text then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' then
    if uid is null or uid = '' then return new; end if;
    r := to_jsonb(new);
    if tg_table_name = 'study_os_kv' then
      select exists(select 1 from public.study_os_kv where sync_user_id = uid and key = r->>'key') into present;
    elsif tg_table_name = 'study_os_deleted' then
      select exists(select 1 from public.study_os_deleted where sync_user_id = uid and kind = r->>'kind' and id = r->>'id') into present;
    else
      execute format('select exists(select 1 from public.%I where id = $1 and sync_user_id = $2)', tg_table_name)
        into present using r->>'id', uid;
    end if;
    if present then return new; end if;
    delta := octet_length(r::text);
  end if;
  if uid is null or uid = '' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  insert into public.study_os_usage (sync_user_id) values (uid) on conflict (sync_user_id) do nothing;
  select * into u from public.study_os_usage where sync_user_id = uid for update;
  if u.day <> current_date then
    u.day := current_date;
    u.day_bytes := 0;
  end if;
  if me is not null then
    select created_at, email into made, mail from auth.users where id = me;
    if not found then raise exception 'account deleted' using errcode = '42501'; end if;
    if u.wiped_at is not null then
      jwt_iat := nullif(auth.jwt()->>'iat', '')::double precision;
      if jwt_iat is not null and to_timestamp(jwt_iat) < u.wiped_at then
        raise exception 'session invalidated by data wipe' using errcode = '42501';
      end if;
    end if;
  end if;
  if me is not null and delta > 0 then
    select
      max(case when key = 'account_bytes' then value end),
      max(case when key = 'day_bytes' then value end),
      max(case when key = 'db_full' then value end),
      max(case when key = 'young_days' then value end),
      max(case when key = 'big_account_bytes' then value end),
      max(case when key = 'strikes_to_block' then value end)
    into lim_account, lim_day, lim_db_full, lim_young_days, lim_big_account, lim_strikes
    from public.study_os_limits;
    if u.blocked
       and u.bytes + delta <= coalesce(lim_account, 20971520)
       and (u.first_day = current_date or u.day_bytes + delta <= coalesce(lim_day, 5242880)) then
      u.blocked := false;
      u.strikes := 0;
      delete from public.study_os_blocked where sync_user_id = uid;
    end if;
    if u.blocked then reason := 'blocked';
    elsif u.bytes + delta > coalesce(lim_account, 20971520) then reason := 'account_bytes';
    elsif u.first_day <> current_date and u.day_bytes + delta > coalesce(lim_day, 5242880) then reason := 'day_bytes';
    elsif coalesce(lim_db_full, 0) = 1
          and (made > now() - make_interval(days => coalesce(lim_young_days, 14)::int)
               or u.bytes > coalesce(lim_big_account, 10485760)) then reason := 'db_full';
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
        if not u.blocked and u.strikes >= coalesce(lim_strikes, 5) then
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
      return null;
    end if;
  end if;
  update public.study_os_usage
     set bytes = greatest(0, u.bytes + delta),
         day = u.day,
         day_bytes = u.day_bytes + greatest(delta, 0),
         blocked = u.blocked,
         strikes = u.strikes,
         updated_at = now()
   where sync_user_id = uid;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke all on function public.study_os_quota() from public, anon, authenticated;

select cron.schedule('study_os_pack_old_habit_days', '0 3 * * *',
  $$select public.study_os_pack_old_habit_days()$$);
select cron.schedule('study_os_archive_old_tasks', '5 3 * * *',
  $$select public.study_os_archive_old_tasks()$$);
select cron.schedule('study_os_archive_old_slots', '7 3 * * *',
  $$select public.study_os_archive_old_slots()$$);
select cron.schedule('study_os_archive_old_subject_tasks', '20 3 * * *',
  $$select public.study_os_archive_old_subject_tasks()$$);
select cron.schedule('study_os_prune_cron_logs', '30 3 * * 0',
  $$delete from cron.job_run_details where end_time < now() - interval '14 days'$$);
