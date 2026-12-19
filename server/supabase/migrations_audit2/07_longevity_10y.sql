-- Longevity 10-15+ year hardening migration (run in Supabase SQL Editor).
-- Idempotent: safe to re-run.

-- 1. Safe date parser: invalid dates (e.g. '2026-02-30') return null instead
--    of aborting the entire archive/pack cron job for all users.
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
revoke all on function public.study_os_try_date(text) from public, anon, authenticated;

-- 2. Fix study_os_quota() BEFORE INSERT phantom bytes on upsert / ON CONFLICT
--    and exclude study_os_deleted from quota accounting.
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
    -- Existing row in an upsert: BEFORE UPDATE accounts for the exact delta.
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
      return null;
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

-- Delete markers must never consume quota or block deletions.
drop trigger if exists a_quota on public.study_os_deleted;

-- 3. Weekly usage recalculation (heals any historical drift).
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

select public.study_os_recalc_usage();
select cron.unschedule(jobid) from cron.job where jobname = 'study_os_recalc_usage';
select cron.schedule('study_os_recalc_usage', '0 4 * * 0', $$select public.study_os_recalc_usage()$$);

-- 4. Prune deleted markers after 400 days (matches client) + prune pg_cron logs.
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

-- 5. Archive helper (512 KB chunking) & hardened archive / pack jobs.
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
                where not exists (select 1 from jsonb_array_elements(p_items) f
                                   where f->>'id' = e->>'id')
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
       and (o->>'isCompleted')::boolean is true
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

create index if not exists idx_study_os_archive_items_gin
  on public.study_os_archive using gin ((data->'items') jsonb_path_ops);

-- 6. study_os_set_habit_day returns boolean so client knows if quota skipped insert.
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
  if b is null then
    return not p_done;
  end if;
  b := set_bit(b, p_day - make_date(y, 1, 1), case when p_done then 1 else 0 end);
  update public.study_os_habit_years
     set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
   where id = rid and sync_user_id = uid;
  return true;
end $$;
revoke all on function public.study_os_set_habit_day(text, date, boolean) from public, anon;
grant execute on function public.study_os_set_habit_day(text, date, boolean) to authenticated;

-- 7. delete_my_account clears usage & blocked rows too.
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
