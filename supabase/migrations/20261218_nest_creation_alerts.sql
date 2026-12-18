-- Family creation alerts: apply only to the NEST Supabase project.
-- Requires 20261216_nest_reminders_FIXED.sql. Existing consent, scheduling and deduplication remain.
begin;
alter table public.nest_task_alerts drop constraint if exists nest_task_alerts_kind_check;
alter table public.nest_task_alerts add constraint nest_task_alerts_kind_check
 check(kind in ('assigned','completed','created_task','created_event'));

create or replace function public.nest_emit_task_alert()
returns trigger language plpgsql security definer set search_path='' as $nest_emit$
declare actor uuid:=auth.uid(); previous jsonb:='{}'::jsonb; dest text; was_dates jsonb; now_dates jsonb; completed text;
begin
 if actor is null or not exists(select 1 from public.nest_members m where m.user_id=actor and m.family_id=new.family_id) then return new; end if;
 if new.data->>'deleted'='true' then return new; end if;
 if tg_op='INSERT' then
  if new.data->>'type' in ('task','event') then
   insert into public.nest_task_alerts(family_id,item_id,actor_id,kind)
   values(new.family_id,new.id,actor,case when new.data->>'type'='task' then 'created_task' else 'created_event' end);
  end if;
  -- Creation already notifies the other account; never also enqueue assignment.
  return new;
 end if;
 if new.data->>'type' is distinct from 'task' then return new; end if;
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
   and ( (a.kind='created_task' and i.data->>'type'='task')
    or (a.kind='created_event' and i.data->>'type'='event')
    or (a.kind='assigned' and d.person=a.target_person and i.data->>'owner'=a.target_person and coalesce(i.data->>'done','false')<>'true')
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
revoke all on function public.nest_claim_task_alerts() from public,anon,authenticated;
grant execute on function public.nest_claim_task_alerts() to service_role;

-- Verify the deployed trigger and the author exclusion/deduplication contract.
do $check$
declare definition text;
begin
 if not exists(select 1 from pg_catalog.pg_trigger
   where tgrelid='public.nest_items'::regclass and tgname='nest_task_alert_trigger' and not tgisinternal and tgenabled<>'D') then
  raise exception 'Family alert trigger not active';
 end if;
 definition:=pg_catalog.pg_get_functiondef('public.nest_claim_task_alerts()'::regprocedure);
 if strpos(definition,'m.user_id<>a.actor_id')=0 or strpos(definition,'created_event')=0 or strpos(definition,'on conflict(device_id,item_id,occurrence,slot,due_at) do nothing')=0 then
  raise exception 'Recipient or deduplication contract missing';
 end if;
end $check$;
commit;
select 'NEST creation alerts migration OK' as result;
