-- ── Daily jobs (pg_cron) ───────────────────────────────────────────────
-- Delete markers older than 90 days go every day at 03:10 UTC. The jobs
-- that pack old habit days and archive old tasks are scheduled once the
-- app reads year rows and the archive (audit 2, run 4):
--   select cron.schedule('study_os_pack_old_habit_days', '0 3 * * *',
--     $$select public.study_os_pack_old_habit_days()$$);
--   select cron.schedule('study_os_archive_old_tasks', '5 3 * * *',
--     $$select public.study_os_archive_old_tasks()$$);
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname = 'study_os_prune_deleted';
select cron.schedule('study_os_prune_deleted', '10 3 * * *',
  $$select public.study_os_prune_deleted()$$);