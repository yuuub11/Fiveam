-- Settings -> Backup -> Delete cloud data: the records go, the account stays.
-- Usage and blocks stay too, so this does not reset the quotas.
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
end $$;
revoke all on function public.delete_my_cloud_data() from public, anon;
grant execute on function public.delete_my_cloud_data() to authenticated;
