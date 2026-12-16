-- NEST: read-only diagnostics, no secrets or push endpoints returned.
-- Run in Nest Family. A single result provides all stages.
with latest as (
 select i.family_id,i.id,i.data from public.nest_items i
 where i.data->>'type'='task' and nullif(i.data->>'reminderTime','') is not null
 order by i.data->>'modified' desc limit 1
), task as (
 select l.*,case when l.data->>'date' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 and l.data->>'reminderTime' ~ '^[0-9]{2}:[0-9]{2}$'
 and exists(select 1 from pg_timezone_names z where z.name=l.data->>'reminderTz')
 then ((l.data->>'date')::date+(l.data->>'reminderTime')::time) at time zone (l.data->>'reminderTz') end as due
 from latest l
)
select jsonb_pretty(jsonb_build_object(
 'server_now',now(),
 'cron_jobs',(select coalesce(jsonb_agg(jsonb_build_object('name',jobname,'active',active,'schedule',schedule)),'[]'::jsonb)
 from cron.job where jobname='nest-reminders-every-minute'),
 'cron_runs',(select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
  select status,start_time,end_time,left(return_message,160) as message from cron.job_run_details
  where jobid in (select jobid from cron.job where jobname='nest-reminders-every-minute')
  order by start_time desc limit 5) r),
 'http_responses',(select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
  select status_code,timed_out,created,left(error_msg,160) as error_msg,
  case when content like '{%' then left(content,500) else null end as response
  from net._http_response order by created desc limit 5) r),
 'latest_task',(select jsonb_build_object('date',t.data->>'date','time',t.data->>'reminderTime',
  'timezone',t.data->>'reminderTz','owner',t.data->>'owner','done',t.data->>'done','deleted',t.data->>'deleted',
  'due_utc',t.due,'due_calculation_at_original_time',(select count(*) from public.nest_due_reminders(t.data,t.due+interval '1 minute')),
  'due_now',(select count(*) from public.nest_due_reminders(t.data,now())),
  'matching_devices',(select count(*) from public.nest_push_devices d join public.nest_members m on m.user_id=d.user_id
   where m.family_id=t.family_id and coalesce(t.data->>'owner','u') in (d.person,'g','u','k1','k2')),
  'log',(select coalesce(jsonb_agg(jsonb_build_object('status',l.status,'due',l.due_at,'claimed',l.claimed_at)),'[]'::jsonb)
    from public.nest_reminder_log l where l.item_id=t.id)) from task t),
 'devices',(select coalesce(jsonb_agg(jsonb_build_object('person',person,'timezone',timezone,'updated_at',updated_at)),'[]'::jsonb) from public.nest_push_devices)
)) as diagnosis;
