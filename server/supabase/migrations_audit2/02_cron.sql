create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname = 'study_os_prune_deleted';
select cron.schedule('study_os_prune_deleted', '10 3 * * *',
  $$select public.study_os_prune_deleted()$$);