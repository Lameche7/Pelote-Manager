-- Deploy only after confirming pg_cron, the existing push webhook and the
-- production migrations. Do not execute this draft on live.
select cron.unschedule(jobid) from cron.job where jobname='pilotoki-volunteer-notices';
select cron.schedule('pilotoki-volunteer-notices','*/5 * * * *',$$select volunteer_private.run_due_volunteer_notices();$$);
