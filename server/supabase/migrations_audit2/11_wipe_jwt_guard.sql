alter table public.study_os_usage add column if not exists wiped_at timestamptz;

create or replace function public.delete_my_cloud_data()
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
  insert into public.study_os_usage (sync_user_id, bytes, wiped_at, updated_at)
  values (uid::text, 0, now(), now())
  on conflict (sync_user_id) do update
     set bytes = 0,
         wiped_at = now(),
         updated_at = now();
end $$;
revoke all on function public.delete_my_cloud_data() from public, anon;
grant execute on function public.delete_my_cloud_data() to authenticated;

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
  jwt_iat double precision;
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
  if me is not null then
    select created_at, email into made, mail from auth.users where id = me;
    if not found then raise exception 'account deleted' using errcode = '42501'; end if;
    if u.wiped_at is not null then
      jwt_iat := nullif(auth.jwt()->>'iat', '')::double precision;
      if jwt_iat is not null and to_timestamp(jwt_iat) < u.wiped_at then
        raise exception 'session invalidated by data wipe' using errcode = '42501';
      end if;
    end if;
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
