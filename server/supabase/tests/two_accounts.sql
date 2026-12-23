-- Two accounts, one database: neither may read or change rows of the other.
-- Run in the Supabase SQL editor after a change of schema.sql.
-- It always ends with an error on purpose, so nothing is saved:
-- "ACCESS TEST PASSED" is success, "ACCESS TEST FAILED" lists the holes.
do $$
declare
  a text := gen_random_uuid()::text;
  b text := gen_random_uuid()::text;
  bad text[] := '{}';
  checks int := 0;
  t text;
  n bigint;
  cols text;
  vals text;
begin
  -- The server refuses rows of an account that does not exist.
  insert into auth.users (id) values (a::uuid), (b::uuid);

  foreach t in array array['study_os_tasks', 'study_os_slots', 'study_os_habits',
                           'study_os_habit_logs', 'study_os_subject_tasks',
                           'study_os_habit_years', 'study_os_kv', 'study_os_deleted',
                           'study_os_archive'] loop
    cols := case t when 'study_os_kv' then 'key, value'
                   when 'study_os_deleted' then 'kind, id'
                   else 'id, data' end;
    vals := case t when 'study_os_kv' then '''access_test'', ''{}'''
                   when 'study_os_deleted' then '''task'', ''access_test'''
                   when 'study_os_archive' then '''task_2000-01'', ''[]'''
                   else '''access_test'', ''{}''' end;

    -- Account A writes its row (the archive is written by the server).
    perform set_config('request.jwt.claims',
      json_build_object('sub', a, 'role', 'authenticated')::text, true);
    if t <> 'study_os_archive' then
      perform set_config('role', 'authenticated', true);
    end if;
    execute format('insert into public.%I (sync_user_id, %s) values (%L, %s)',
                   t, cols, a, vals);
    perform set_config('role', 'authenticated', true);
    execute format('select count(*) from public.%I where sync_user_id = %L', t, a) into n;
    if n <> 1 then bad := bad || (t || ': the owner cannot read'); end if;

    -- Account B.
    perform set_config('request.jwt.claims',
      json_build_object('sub', b, 'role', 'authenticated')::text, true);
    execute format('select count(*) from public.%I', t) into n;
    if n <> 0 then bad := bad || (t || ': B reads'); end if;
    begin
      execute format('update public.%I set sync_user_id = sync_user_id where sync_user_id = %L', t, a);
      get diagnostics n = row_count;
      if n <> 0 then bad := bad || (t || ': B updates'); end if;
    exception when insufficient_privilege then null;
    end;
    begin
      execute format('delete from public.%I where sync_user_id = %L', t, a);
      get diagnostics n = row_count;
      if n <> 0 then bad := bad || (t || ': B deletes'); end if;
    exception when insufficient_privilege then null;
    end;
    begin
      execute format('insert into public.%I (sync_user_id, %s) values (%L, %s)',
                     t, cols, a, replace(replace(vals, 'access_test', 'access_test_b'), '2000-01', '2000-02'));
      bad := bad || (t || ': B writes as A');
    exception when insufficient_privilege then null;
    end;

    -- Not signed in.
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    perform set_config('role', 'anon', true);
    begin
      execute format('select count(*) from public.%I', t) into n;
      if n <> 0 then bad := bad || (t || ': anon reads'); end if;
    exception when insufficient_privilege then null;
    end;

    -- The row of A is still there.
    perform set_config('role', 'none', true);
    execute format('select count(*) from public.%I where sync_user_id = %L', t, a) into n;
    if n <> 1 then bad := bad || (t || ': the row of A is gone'); end if;
    checks := checks + 7;
  end loop;

  -- Server tables: no account reads them.
  foreach t in array array['study_os_limits', 'study_os_usage', 'study_os_blocked',
                           'study_os_signups'] loop
    foreach cols in array array['authenticated', 'anon'] loop
      perform set_config('role', cols, true);
      begin
        execute format('select count(*) from public.%I', t) into n;
        bad := bad || (t || ': ' || cols || ' reads');
      exception when insufficient_privilege then null;
      end;
      perform set_config('role', 'none', true);
      checks := checks + 1;
    end loop;
  end loop;

  if cardinality(bad) > 0 then
    raise exception 'ACCESS TEST FAILED: %', array_to_string(bad, '; ');
  end if;
  raise exception 'ACCESS TEST PASSED: % checks, nothing was saved', checks;
end $$;
