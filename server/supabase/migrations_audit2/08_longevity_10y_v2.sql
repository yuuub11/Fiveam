-- Audit 2, longevity 10y v2:
-- 1. Fix study_os_archive_old_subject_tasks filter (status = 'completed').
-- 2. Schedule all 4 archive/pack pg_cron jobs idempotently.
-- 3. Relax single-user quota (account_bytes = 20 MB, big_account_bytes = 10 MB,
--    auto-unblock when under limit, study_os_row_limit = 100k).
-- 4. Fix study_os_upsert_archive_chunk dedup across _p* parts.
-- 5. Add batch RPCs: study_os_set_habit_days(jsonb),
--    study_os_merge_habit_years(jsonb), and study_os_sync_digest().

-- 1. Quotas & row limit
update public.study_os_limits set value = 20971520 where key = 'account_bytes';
update public.study_os_limits set value = 10485760 where key = 'big_account_bytes';

create or replace function public.study_os_row_limit()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  n bigint;
  r jsonb := to_jsonb(new);
  present boolean;
begin
  if (select auth.uid()) is not null
     and new.sync_user_id is distinct from (select auth.uid())::text then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if tg_table_name = 'study_os_kv' then
    select exists(select 1 from public.study_os_kv
                  where sync_user_id = new.sync_user_id and key = r->>'key')
      into present;
  elsif tg_table_name = 'study_os_deleted' then
    select exists(select 1 from public.study_os_deleted
                  where sync_user_id = new.sync_user_id
                    and kind = r->>'kind' and id = r->>'id')
      into present;
  else
    execute format('select exists(select 1 from public.%I where id = $1 and sync_user_id = $2)',
                   tg_table_name)
      into present using r->>'id', new.sync_user_id;
  end if;
  if present then
    return new;
  end if;
  execute format('select count(*) from public.%I where sync_user_id = $1', tg_table_name)
    into n using new.sync_user_id;
  if n >= 100000 and tg_table_name = 'study_os_deleted' then
    delete from public.study_os_deleted
     where sync_user_id = new.sync_user_id
       and deleted_at < now() - interval '400 days';
    select count(*) from public.study_os_deleted
     where sync_user_id = new.sync_user_id
      into n;
  end if;
  if n >= 100000 then
    raise exception 'row limit reached for %', tg_table_name;
  end if;
  return new;
end $$;
revoke all on function public.study_os_row_limit() from public, anon, authenticated;

-- 2. Auto-unblock when under account_bytes & day_bytes
create or replace function public.study_os_quota()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  u public.study_os_usage%rowtype;
  made timestamptz;
  old_bytes int := 0;
  new_bytes int := coalesce(octet_length(to_jsonb(new)::text), 0);
  delta int;
  reason text;
  r jsonb := to_jsonb(new);
begin
  if uid is null or new.sync_user_id is distinct from uid then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    old_bytes := coalesce(octet_length(to_jsonb(old)::text), 0);
  elsif tg_table_name = 'study_os_kv' then
    select coalesce(octet_length(to_jsonb(k)::text), 0) into old_bytes
      from public.study_os_kv k
     where k.sync_user_id = uid and k.key = r->>'key';
  else
    execute format(
      'select coalesce(octet_length(to_jsonb(t)::text), 0) from public.%I t where t.id = $1 and t.sync_user_id = $2',
      tg_table_name)
      into old_bytes using r->>'id', uid;
  end if;
  delta := new_bytes - coalesce(old_bytes, 0);

  if delta <= 0 then
    update public.study_os_usage
       set bytes = greatest(0, bytes + delta),
           blocked = case
             when blocked and greatest(0, bytes + delta) <= public.study_os_limit('account_bytes') then false
             else blocked
           end
     where sync_user_id = uid;
    return new;
  end if;

  insert into public.study_os_usage (sync_user_id) values (uid)
  on conflict (sync_user_id) do nothing;

  select * into u from public.study_os_usage where sync_user_id = uid for update;
  if u.day <> current_date then
    u.day := current_date;
    u.day_bytes := 0;
  end if;

  select created_at into made from auth.users where id = uid::uuid;
  if not found then
    raise exception 'account deleted' using errcode = '42501';
  end if;

  -- Auto-unblock if limits were raised and account is now under account_bytes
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
        select uid, email, reason, u.bytes from auth.users where id = uid::uuid
        on conflict (sync_user_id) do update
          set reason = excluded.reason, bytes = excluded.bytes, blocked_at = now();
      end if;
    end if;
    update public.study_os_usage
       set day = u.day, day_bytes = u.day_bytes,
           strikes = u.strikes, strike_day = u.strike_day,
           strike_at = u.strike_at, blocked = u.blocked
     where sync_user_id = uid;
    return null;
  end if;

  update public.study_os_usage
     set bytes = u.bytes + delta,
         day = u.day,
         day_bytes = u.day_bytes + delta,
         blocked = u.blocked,
         strikes = u.strikes
   where sync_user_id = uid;
  return new;
end $$;
revoke all on function public.study_os_quota() from public, anon, authenticated;

-- 3. Fix study_os_upsert_archive_chunk dedup across _p* parts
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
  -- Remove any existing copies of these item ids from all parts for this month
  -- so updates/re-archives never leave duplicates across _p* parts.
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

-- 4. Fix study_os_archive_old_subject_tasks filter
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

-- 5. Batch RPCs
create or replace function public.study_os_set_habit_days(p_ops jsonb)
returns integer language plpgsql set search_path = '' as $$
declare
  uid text := (select auth.uid())::text;
  op jsonb;
  v_habit_id text;
  v_day date;
  v_done boolean;
  n int := 0;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_ops is null or jsonb_typeof(p_ops) <> 'array' then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  for op in select * from jsonb_array_elements(p_ops) loop
    v_habit_id := op->>'habit_id';
    v_day := (op->>'day')::date;
    v_done := (op->>'done')::boolean;
    if v_habit_id is not null and v_day is not null and v_done is not null then
      perform public.study_os_set_habit_day(v_habit_id, v_day, v_done);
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
  v_merged text;
  res jsonb := '[]'::jsonb;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'bad arguments' using errcode = '22023';
  end if;
  for item in select * from jsonb_array_elements(p_items) loop
    v_habit_id := item->>'habit_id';
    v_year := (item->>'year')::int;
    v_bits := item->>'bits';
    if v_habit_id is not null and v_year is not null and v_bits is not null then
      v_merged := public.study_os_merge_habit_year(v_habit_id, v_year, v_bits);
      res := res || jsonb_build_array(jsonb_build_object(
        'habit_id', v_habit_id,
        'year', v_year,
        'bits', v_merged
      ));
    end if;
  end loop;
  return res;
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

-- 6. Idempotent pg_cron scheduling for all 4 archive/pack jobs
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;

select cron.unschedule(jobid) from cron.job where jobname = 'study_os_pack_old_habit_days';
select cron.schedule('study_os_pack_old_habit_days', '0 3 * * *',
  $$select public.study_os_pack_old_habit_days()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'study_os_archive_old_tasks';
select cron.schedule('study_os_archive_old_tasks', '5 3 * * *',
  $$select public.study_os_archive_old_tasks()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'study_os_archive_old_slots';
select cron.schedule('study_os_archive_old_slots', '15 3 * * *',
  $$select public.study_os_archive_old_slots()$$);

select cron.unschedule(jobid) from cron.job where jobname = 'study_os_archive_old_subject_tasks';
select cron.schedule('study_os_archive_old_subject_tasks', '20 3 * * *',
  $$select public.study_os_archive_old_subject_tasks()$$);
