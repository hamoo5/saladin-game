-- Run the live-event settlement worker every minute.
-- pg_cron is available on Supabase; this avoids waiting for a player to open a panel.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname='saladin-settle-live-events';
select cron.schedule(
 'saladin-settle-live-events',
 '* * * * *',
 $job$
  select private.settle_fort_rallies();
  select private.ensure_palace_cycle();
  update public.tribe_crusade_raids set status='battle',updated_at=now()
   where status='gathering' and gather_ends_at<=now();
  update public.tribe_crusade_raids set status='expired',updated_at=now()
   where status='battle' and ends_at<=now();
 $job$
);
