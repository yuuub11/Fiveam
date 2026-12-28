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

