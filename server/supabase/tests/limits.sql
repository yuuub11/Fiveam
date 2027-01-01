do $$
declare
  a text := (select id::text from auth.users order by created_at limit 1);
  n int;
  merged jsonb;
  years jsonb;
  too_many boolean := false;
begin
  insert into public.study_os_deleted (sync_user_id, kind, id)
  select 'cap-test', 'task', 'old' || g from generate_series(1, 30000) g;
  insert into public.study_os_deleted (sync_user_id, kind, id)
  select 'cap-test', 'task', 'new' || g from generate_series(1, 50) g;
  select count(*) into n
    from public.study_os_deleted where sync_user_id = 'cap-test';
  if n <> 30000 then raise exception 'LIMITS TEST FAILED: % markers', n; end if;

  perform set_config('request.jwt.claims',
    json_build_object('sub', a, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  years := (select jsonb_agg(jsonb_build_object(
    'habit_id', 'limits_test', 'year', 2000 + g,
    'bits', encode(decode(repeat('01', 46), 'hex'), 'base64')))
    from generate_series(1, 3) g);
  merged := public.study_os_merge_habit_years(years);
  if merged <> years then raise exception 'LIMITS TEST FAILED: merge %', merged; end if;
  if public.study_os_merge_habit_years('[]') <> '[]'::jsonb then
    raise exception 'LIMITS TEST FAILED: empty merge';
  end if;
  begin
    perform public.study_os_merge_habit_years(
      (select jsonb_agg('{}'::jsonb) from generate_series(1, 1001)));
  exception when invalid_parameter_value then too_many := true;
  end;
  if not too_many then raise exception 'LIMITS TEST FAILED: no size limit'; end if;
  raise exception 'LIMITS TEST PASSED, nothing was saved';
end $$;
