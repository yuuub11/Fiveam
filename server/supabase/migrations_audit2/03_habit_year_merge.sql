-- Audit 2, run 4 (applied as migration audit2_habit_year_merge).
-- 1. study_os_merge_habit_year: OR-merges the bits of one habit year sent by
--    a device (days that exist only there), returns the merged bits.
-- 2. study_os_set_habit_day: an unmark also deletes the old per-day log row,
--    so an old client cannot bring the day back.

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
returns void language plpgsql set search_path = '' as $$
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
  if b is null then return; end if;
  b := set_bit(b, p_day - make_date(y, 1, 1), case when p_done then 1 else 0 end);
  update public.study_os_habit_years
     set data = jsonb_set(data, '{bits}', to_jsonb(encode(b, 'base64')))
   where id = rid and sync_user_id = uid;
end $$;
revoke all on function public.study_os_set_habit_day(text, date, boolean) from public, anon;
grant execute on function public.study_os_set_habit_day(text, date, boolean) to authenticated;
