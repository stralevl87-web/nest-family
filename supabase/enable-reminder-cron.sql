-- NEST: run ONLY after reminder migration, worker deployment and Vault setup.
-- Create Vault secret nest_cron_secret with exactly the same value as Edge secret NEST_CRON_SECRET.
-- Enable pg_cron and pg_net in Supabase first if necessary.
do $$
begin
 if not exists(select 1 from vault.decrypted_secrets where name='nest_cron_secret' and decrypted_secret ~ '^[a-f0-9]{64}$') then
  raise exception 'Missing or invalid Vault secret nest_cron_secret';
 end if;
 if to_regprocedure('public.nest_claim_reminders()') is null then raise exception 'Run reminder migration first'; end if;
end $$;

select cron.schedule('nest-reminders-every-minute','* * * * *',$job$
 select net.http_post(
  url:='https://hpwdogwajcpoirekmnep.supabase.co/functions/v1/nest-reminders',
  headers:=jsonb_build_object('Content-Type','application/json','x-nest-cron-secret',
   (select decrypted_secret from vault.decrypted_secrets where name='nest_cron_secret' limit 1)),
  body:='{"mode":"run"}'::jsonb,
  timeout_milliseconds:=90000
 );
$job$);

select jobname,schedule,active from cron.job where jobname='nest-reminders-every-minute';
