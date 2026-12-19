-- Audit 2, run 3: habit days as year bits, a monthly archive, clean-up.
-- Additive: no existing table or row changes. The jobs that move rows
-- (pack old habit days, archive old tasks) exist here but are scheduled
-- only after the app reads year rows and the archive (run 4).

-- ── Read a data value stored as an object or as JSON text ──────────────
-- Older app versions send "data" as a JSON string; newer ones as an object.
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

-- ── Habit days: one row per user, habit and year ───────────────────────
-- id = "<habitId>_y<year>", data = {"habit_id", "year", "bits"}; bits is
-- base64 of 46 bytes, bit n = day n + 1 of the year, lowest bit first
-- (get_bit / set_bit order; the app: lib/core/utils/year_bits.dart).
create table if not exists public.study_os_habit_years (
  id text not null,
  sync_user_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (id, sync_user_id),
  constraint study_os_habit_years_size
    check (octet_length(data::text) <= 1024 and length(id) <= 220)
);

-- ── Archive: one row per user, kind and month ──────────────────────────
-- id = "<kind>_<YYYY-MM>", data = {"kind", "month", "items": [...]}.
-- Postgres compresses large values itself (TOAST).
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
    execute format('drop trigger if exists row_limit on public.%I', t);
    execute format('create trigger row_limit before insert on public.%I '
                   'for each row execute function public.study_os_row_limit()', t);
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

-- ── One mark: set or clear one day bit (atomic, as the signed-in user) ──
create or replace function public.study_os_set_habit_day(
  p_habit_id text, p_day date, p_done boolean)
returns void language plpgsql security invoker set search_path = '' as $$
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
  if b is null then return; end if; -- clearing a day of a year with no row
  b := set_bit(b, p_day - make_date(y, 1, 1), case when p_done then 1 else 0 end);
  -- A year row is never deleted (a device that pulls by change time would
  -- not see the delete): an empty year keeps 46 zero bytes.
  update public.study_os_habit_years
     set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
   where id = rid and sync_user_id = uid;
end $$;
revoke all on function public.study_os_set_habit_day(text, date, boolean) from public, anon;
grant execute on function public.study_os_set_habit_day(text, date, boolean) to authenticated;

-- ── Server job: habit days older than a year → year bits ───────────────
-- Runs as the owner (cron). Returns how many day rows were packed.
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
           extract(year from (o->>'logical_date')::date)::int as y,
           array_agg((o->>'logical_date')::date) as days,
           array_agg(l.id) as ids
      from public.study_os_habit_logs l
      cross join lateral (select public.study_os_obj(l.data) as o) x
     where o is not null
       and coalesce(o->>'habit_id', '') <> ''
       and (o->>'logical_date') ~ '^\d{4}-\d{2}-\d{2}$'
       and (o->>'logical_date')::date < current_date - 366
       and coalesce(o->>'completed_count', '1') <> '0'
     group by 1, 2, 3
  loop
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
  end loop;
  return n;
end $$;
revoke all on function public.study_os_pack_old_habit_days() from public, anon, authenticated;

-- ── Server job: tasks of days before yesterday → monthly archive ───────
-- A task moves at 03:00 UTC (05:00 Kyiv) once its logical day is two days
-- old, so the user can still tick yesterday's tasks. Returns how many moved.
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
       and (o->>'logical_date') ~ '^\d{4}-\d{2}-\d{2}$'
       and (o->>'logical_date')::date < current_date - 1
     group by 1, 2
  loop
    insert into public.study_os_archive as a (id, sync_user_id, data)
    values ('task_' || r.month, r.sync_user_id,
            jsonb_build_object('kind', 'task', 'month', r.month, 'items', r.items))
    on conflict (id, sync_user_id) do update
      -- A task archived before and changed again: the new copy replaces it.
      set data = jsonb_set(a.data, '{items}', (
        select coalesce(jsonb_agg(e order by e->>'logical_date'), '[]'::jsonb)
          from (
            select e from jsonb_array_elements(a.data->'items') e
             where not exists (select 1 from jsonb_array_elements(r.items) f
                                where f->>'id' = e->>'id')
            union all
            select f from jsonb_array_elements(r.items) f
          ) s(e)));
    delete from public.study_os_tasks
     where sync_user_id = r.sync_user_id and id = any(r.ids);
    n := n + cardinality(r.ids);
  end loop;
  return n;
end $$;
revoke all on function public.study_os_archive_old_tasks() from public, anon, authenticated;

-- ── Server job: delete markers older than 90 days ──────────────────────
create or replace function public.study_os_prune_deleted()
returns integer language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  delete from public.study_os_deleted where deleted_at < now() - interval '90 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.study_os_prune_deleted() from public, anon, authenticated;

-- ── A deleted habit takes its year rows too ────────────────────────────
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

-- ── Account deletion covers the new tables ─────────────────────────────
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
  delete from auth.users where id = uid;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
