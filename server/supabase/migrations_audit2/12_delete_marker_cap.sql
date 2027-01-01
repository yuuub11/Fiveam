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
