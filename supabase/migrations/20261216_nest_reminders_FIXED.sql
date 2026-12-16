-- NEST v0.5 FIX 2 — corrected named dollar quotes; one atomic transaction.
-- Run in Nest Family only. Does not change existing tasks or events.
begin;
create table if not exists public.nest_reminder_log (
 id uuid primary key default gen_random_uuid(),
 device_id uuid not null references public.nest_push_devices(id) on delete cascade,
 item_id uuid not null,
 occurrence date not null,
 slot text not null,
 due_at timestamptz not null,
 status text not null default 'claimed' check(status in ('claimed','accepted','failed')),
 claimed_at timestamptz not null default now(),
 finished_at timestamptz,
 unique(device_id,item_id,occurrence,slot,due_at)
);
alter table public.nest_reminder_log enable row level security;
revoke all on public.nest_reminder_log from public,anon,authenticated;

create or replace function public.nest_occurs_on(p_data jsonb,p_day date)
returns boolean language plpgsql immutable set search_path='' as $nest_occurs$
declare start_day date; rule text; last_day integer;
begin
 if coalesce(p_data->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then return false; end if;
 start_day:=(p_data->>'date')::date;
 if p_day<start_day then return false; end if;
 rule:=coalesce(nullif(p_data->>'repeat',''),'none');
 if rule='none' then return p_day=start_day; end if;
 if nullif(p_data->>'repeatUntil','') is not null and p_day>(p_data->>'repeatUntil')::date then return false; end if;
 if rule='daily' then return true; end if;
 if rule='weekdays' then return extract(isodow from p_day) between 1 and 5; end if;
 if rule='weekly' then return (p_day-start_day)%7=0; end if;
 if rule='biweekly' then return (p_day-start_day)%14=0; end if;
 if rule not in ('monthly','yearly') then return false; end if;
 last_day:=extract(day from date_trunc('month',p_day::timestamp)+interval '1 month - 1 day');
 return extract(day from p_day)=least(extract(day from start_day),last_day)
   and (rule='monthly' or extract(month from p_day)=extract(month from start_day));
exception when data_exception then return false;
end; $nest_occurs$;

create or replace function public.nest_due_reminders(p_data jsonb,p_now timestamptz)
returns table(occurrence date,slot text,due_at timestamptz)
language plpgsql stable set search_path='' as $nest_due$
declare tz text; day0 date; d date; clock_time time; off text; n int; due timestamptz; kind text;
begin
 kind:=p_data->>'type';
 if kind is null or kind not in ('task','event') or p_data->>'deleted'='true' then return; end if;
 tz:=p_data->>'reminderTz';
 if tz is null or not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=tz) then return; end if;
 if kind='task' then
  if coalesce(p_data->>'reminderTime','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return; end if;
  clock_time:=(p_data->>'reminderTime')::time;
 else
  if coalesce(p_data->>'time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or
     jsonb_typeof(p_data->'reminderOffsets') is distinct from 'array' then return; end if;
  clock_time:=(p_data->>'time')::time;
 end if;
 day0:=(p_now at time zone tz)::date;
 for i in -1..2 loop
  d:=day0+i;
  if not public.nest_occurs_on(p_data,d) then continue; end if;
  if kind='task' then
   if p_data->>'done'='true' or coalesce(p_data->'completedDates','[]'::jsonb) ? d::text then continue; end if;
   due:=(d+clock_time) at time zone tz;
   if due<=p_now and due>p_now-interval '10 minutes' then
    occurrence:=d;slot:='task';due_at:=due;return next;
   end if;
  else
   for off in select distinct value from jsonb_array_elements_text(p_data->'reminderOffsets') loop
    if off not in ('0','5','15','30','60','1440') then continue; end if;
    n:=off::int; due:=((d+clock_time) at time zone tz)-make_interval(mins=>n);
    if due<=p_now and due>p_now-interval '10 minutes' then
     occurrence:=d;slot:='event:'||off;due_at:=due;return next;
    end if;
   end loop;
  end if;
 end loop;
exception when data_exception then return;
end; $nest_due$;

create or replace function public.nest_claim_reminders()
returns table(log_id uuid,subscription jsonb,item_title text,kind text)
language sql security definer set search_path='' as $nest_claim$
 with candidates as (
  select d.id as device_id,i.id as item_id,r.occurrence,r.slot,r.due_at,
         d.subscription,i.data->>'title' as item_title,i.data->>'type' as kind
  from public.nest_push_devices d
  join public.nest_members m on m.user_id=d.user_id
  join public.nest_items i on i.family_id=m.family_id
  cross join lateral public.nest_due_reminders(i.data,now()) r
  where coalesce(i.data->>'owner','u') in (d.person,'g','u','k1','k2')
  and not exists(select 1 from public.nest_reminder_log l
    where l.device_id=d.id and l.item_id=i.id and l.occurrence=r.occurrence and l.slot=r.slot and l.due_at=r.due_at)
  order by r.due_at,d.id,i.id limit 20
 ), claimed as (
  insert into public.nest_reminder_log(device_id,item_id,occurrence,slot,due_at)
  select c.device_id,c.item_id,c.occurrence,c.slot,c.due_at from candidates c
  on conflict(device_id,item_id,occurrence,slot,due_at) do nothing
  returning id,device_id,item_id,occurrence,slot,due_at
 )
 select l.id,c.subscription,c.item_title,c.kind from claimed l join candidates c
 using(device_id,item_id,occurrence,slot,due_at);
$nest_claim$;

create or replace function public.nest_finish_reminder(p_id uuid,p_ok boolean)
returns void language sql security definer set search_path='' as $nest_finish$
 update public.nest_reminder_log set status=case when p_ok then 'accepted' else 'failed' end,finished_at=now()
 where id=p_id and status='claimed';
$nest_finish$;
revoke all on function public.nest_occurs_on(jsonb,date) from public,anon,authenticated;
revoke all on function public.nest_due_reminders(jsonb,timestamptz) from public,anon,authenticated;
revoke all on function public.nest_claim_reminders() from public,anon,authenticated;
revoke all on function public.nest_finish_reminder(uuid,boolean) from public,anon,authenticated;
grant execute on function public.nest_claim_reminders() to service_role;
grant execute on function public.nest_finish_reminder(uuid,boolean) to service_role;

-- Tests run before commit; no user data created.
do $nest_smoke$
begin
 if not public.nest_occurs_on('{"date":"2026-01-31","repeat":"monthly"}','2026-02-28') then raise exception 'Monthly test failed'; end if;
 if public.nest_occurs_on('{"date":"2026-12-16","repeat":"weekdays"}','2026-12-19') then raise exception 'Weekday test failed'; end if;
 if (select count(*) from public.nest_due_reminders('{"type":"event","date":"2026-12-17","time":"09:00","reminderTz":"Europe/Minsk","reminderOffsets":[1440,15]}','2026-12-16 06:01:00+00'))<>1 then raise exception 'Day before test failed'; end if;
 if (select count(*) from public.nest_due_reminders('{"type":"task","date":"2026-12-16","repeat":"daily","reminderTime":"09:00","reminderTz":"Europe/Minsk","completedDates":["2026-12-16"]}','2026-12-16 06:01:00+00'))<>0 then raise exception 'Completed task test failed'; end if;
end $nest_smoke$;
-- NEST v0.5: optional family task notifications (separate from reminders).
alter table public.nest_push_devices add column if not exists task_alerts boolean not null default false;
create table if not exists public.nest_task_alerts (
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null references public.nest_families(id) on delete cascade,
 item_id uuid not null,
 actor_id uuid not null,
 kind text not null check(kind in ('assigned','completed')),
 target_person text,
 completion_day text,
 created_at timestamptz not null default now()
);
alter table public.nest_task_alerts enable row level security;
revoke all on public.nest_task_alerts from public,anon,authenticated;
create index if not exists nest_task_alerts_recent_idx on public.nest_task_alerts(created_at);

create or replace function public.nest_push_task_alerts(p_endpoint text,p_enabled boolean default null)
returns boolean language plpgsql security definer set search_path='' as $nest_prefs$
declare enabled boolean;
begin
 if auth.uid() is null then raise exception 'Sign in first' using errcode='42501'; end if;
 if p_enabled is not null then
  update public.nest_push_devices d set task_alerts=p_enabled
   where d.user_id=auth.uid() and d.endpoint=p_endpoint;
 end if;
 select d.task_alerts into enabled from public.nest_push_devices d
 where d.user_id=auth.uid() and d.endpoint=p_endpoint;
 if enabled is null then raise exception 'Device not registered'; end if;
 return enabled;
end; $nest_prefs$;

create or replace function public.nest_emit_task_alert()
returns trigger language plpgsql security definer set search_path='' as $nest_emit$
declare actor uuid:=auth.uid(); previous jsonb:='{}'::jsonb; dest text; was_dates jsonb; now_dates jsonb; completed text;
begin
 if actor is null or not exists(select 1 from public.nest_members m where m.user_id=actor and m.family_id=new.family_id) then return new; end if;
 if new.data->>'type' is distinct from 'task' or new.data->>'deleted'='true' then return new; end if;
 if tg_op='UPDATE' then previous:=old.data; end if;
 if previous->>'deleted'='true' then return new; end if;
 dest:=new.data->>'owner';
 if dest in ('a','d') and dest is distinct from previous->>'owner' and coalesce(new.data->>'done','false')<>'true' then
  insert into public.nest_task_alerts(family_id,item_id,actor_id,kind,target_person)
  values(new.family_id,new.id,actor,'assigned',dest);
 end if;
 -- A completed imported task or a restored task must not notify.
 if tg_op='UPDATE' then
  if new.data->>'done'='true' and coalesce(previous->>'done','false')<>'true' then
   insert into public.nest_task_alerts(family_id,item_id,actor_id,kind)
   values(new.family_id,new.id,actor,'completed');
  end if;
  was_dates:=case when jsonb_typeof(previous->'completedDates')='array' then previous->'completedDates' else '[]'::jsonb end;
  now_dates:=case when jsonb_typeof(new.data->'completedDates')='array' then new.data->'completedDates' else '[]'::jsonb end;
  -- Coalesce multiple offline completions into one alert for this edit.
  select max(v) into completed from jsonb_array_elements_text(now_dates) as n(v)
  where v ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' and not(was_dates ? v);
  if completed is not null then
   insert into public.nest_task_alerts(family_id,item_id,actor_id,kind,completion_day)
   values(new.family_id,new.id,actor,'completed',completed);
  end if;
 end if;
 return new;
exception when others then
 raise warning 'NEST task alert enqueue failed (SQLSTATE %)', SQLSTATE;
 return new;
end; $nest_emit$;
drop trigger if exists nest_task_alert_trigger on public.nest_items;
create trigger nest_task_alert_trigger after insert or update of data on public.nest_items
for each row execute function public.nest_emit_task_alert();

create or replace function public.nest_claim_task_alerts()
returns table(log_id uuid,subscription jsonb,item_title text,kind text)
language sql security definer set search_path='' as $nest_alerts$
 with candidates as (
  select d.id as device_id,i.id as item_id,(a.created_at at time zone 'UTC')::date as occurrence,
    'alert:'||a.id::text as slot,a.created_at as due_at,d.subscription,i.data->>'title' as item_title,a.kind
  from public.nest_task_alerts a
  join public.nest_items i on i.family_id=a.family_id and i.id=a.item_id
  join public.nest_members m on m.family_id=a.family_id and m.user_id<>a.actor_id
  join public.nest_push_devices d on d.user_id=m.user_id and d.task_alerts
  where a.created_at>now()-interval '10 minutes' and coalesce(i.data->>'deleted','false')<>'true'
   and ( (a.kind='assigned' and d.person=a.target_person and i.data->>'owner'=a.target_person and coalesce(i.data->>'done','false')<>'true')
    or (a.kind='completed' and ((a.completion_day is null and i.data->>'done'='true') or
     (a.completion_day is not null and coalesce(i.data->'completedDates','[]'::jsonb) ? a.completion_day))) )
   and not exists(select 1 from public.nest_reminder_log l where l.device_id=d.id and l.item_id=i.id
      and l.occurrence=(a.created_at at time zone 'UTC')::date and l.slot='alert:'||a.id::text and l.due_at=a.created_at)
  order by a.created_at,d.id limit 20
 ), claimed as (
  insert into public.nest_reminder_log(device_id,item_id,occurrence,slot,due_at)
  select c.device_id,c.item_id,c.occurrence,c.slot,c.due_at from candidates c
  on conflict(device_id,item_id,occurrence,slot,due_at) do nothing
  returning id,device_id,item_id,occurrence,slot,due_at
 )
 select l.id,c.subscription,c.item_title,c.kind from claimed l join candidates c
 using(device_id,item_id,occurrence,slot,due_at);
$nest_alerts$;
revoke all on function public.nest_emit_task_alert() from public,anon,authenticated;
revoke all on function public.nest_push_task_alerts(text,boolean) from public,anon,authenticated;
revoke all on function public.nest_claim_task_alerts() from public,anon,authenticated;
grant execute on function public.nest_push_task_alerts(text,boolean) to authenticated;
grant execute on function public.nest_claim_task_alerts() to service_role;
commit;
select 'NEST v0.5 migration OK' as result;
