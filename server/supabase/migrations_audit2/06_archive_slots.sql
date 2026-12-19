-- Longevity plan, session 4: old plan items go to the monthly archive.
--
-- Why: plan items (study_os_slots) are never deleted, and they count to
-- the 1 MB per account (04_quotas.sql). One row is ~460 bytes, so 6 items
-- a day fill the quota in about a year; then sync stops ("cloud full").
-- The archive (study_os_archive) does not count. Tasks already move there
-- (study_os_archive_old_tasks); this does the same for plan items.
--
-- Clients: they ignore DELETE events of the live tables (deletes made by
-- the user come as markers in study_os_deleted), so a moved row stays on
-- every device. A new device reads the archive (SyncService.pullArchive;
-- slot months are read from app build with this change on).

-- ── Server job: plan items of days before yesterday → monthly archive ──
-- The same rule and row form as study_os_archive_old_tasks: id
-- "slot_<YYYY-MM>", data {"kind": "slot", "month", "items": [...]}. Plan
-- items store their day as "logicalDate" (camelCase). One user's month
-- that fails (for example over the 1 MB archive row limit) is skipped and
-- stays in the live table; the other users still move.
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
       and (o->>'logicalDate') ~ '^\d{4}-\d{2}-\d{2}$'
       and (o->>'logicalDate')::date < current_date - 1
     group by 1, 2
  loop
    begin
      insert into public.study_os_archive as a (id, sync_user_id, data)
      values ('slot_' || r.month, r.sync_user_id,
              jsonb_build_object('kind', 'slot', 'month', r.month, 'items', r.items))
      on conflict (id, sync_user_id) do update
        -- An item archived before and changed again: the new copy wins.
        set data = jsonb_set(a.data, '{items}', (
          select coalesce(jsonb_agg(e order by e->>'logicalDate', e->>'startTime'), '[]'::jsonb)
            from (
              select e from jsonb_array_elements(a.data->'items') e
               where not exists (select 1 from jsonb_array_elements(r.items) f
                                  where f->>'id' = e->>'id')
              union all
              select f from jsonb_array_elements(r.items) f
            ) s(e)));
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

-- ── A delete marker also removes the item from the archive ─────────────
-- Markers older than 90 days are pruned (study_os_prune_deleted). Without
-- this, a device set up later would bring a deleted, archived task or plan
-- item back from the archive. Runs as the owner: clients may only read
-- the archive.
create or replace function public.study_os_unarchive_deleted()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.kind not in ('task', 'slot') then return new; end if;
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

-- ── Schedule ───────────────────────────────────────────────────────────
-- After the task job (03:05 UTC). Scheduled by a separate step, only when
-- the owner says so (it changes stored data):
--   select cron.schedule('study_os_archive_old_slots', '7 3 * * *',
--     $$select public.study_os_archive_old_slots()$$);
