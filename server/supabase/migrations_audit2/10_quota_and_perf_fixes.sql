-- Audit remediation: SA-1 (DELETE + ON CONFLICT in study_os_quota),
-- SA-2 (SECURITY DEFINER uid = me::text check),
-- SA-3 (study_os_set_habit_days quota-skip return + safe date cast).
-- Idempotent: safe to re-run.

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
begin
  if me is not null then
    if exists (select 1 from new_rows where sync_user_id is distinct from me) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  end if;
  for uid in select distinct sync_user_id from new_rows where sync_user_id is not null loop
    execute format('select count(*) from public.%I where sync_user_id = $1', tg_table_name)
      into n using uid;
    if n > 100000 and tg_table_name = 'study_os_deleted' then
      delete from public.study_os_deleted
       where sync_user_id = uid and deleted_at < now() - interval '400 days';
      select count(*) from public.study_os_deleted where sync_user_id = uid into n;
    end if;
    if n > 100000 then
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
  -- Reject cross-user writes before any existence check or quota mutation.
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
  -- Reject deleted accounts for all authenticated writes/deletes, not only delta > 0.
  if me is not null then
    select created_at, email into made, mail from auth.users where id = me;
    if not found then raise exception 'account deleted' using errcode = '42501'; end if;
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

drop function if exists public.study_os_set_habit_day(text, date, boolean);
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
