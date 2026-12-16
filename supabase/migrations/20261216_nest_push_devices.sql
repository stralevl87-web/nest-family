-- NEST v0.3.1: persistent Web Push subscriptions.
-- Run in Nest Family only. No changes to existing tasks or events.
begin;
create table if not exists public.nest_push_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.nest_members(user_id) on delete cascade,
  endpoint text not null unique,
  subscription jsonb not null,
  person text not null check(person in ('a','d')),
  timezone text not null,
  updated_at timestamptz not null default now()
);
alter table public.nest_push_devices enable row level security;
revoke all on public.nest_push_devices from public,anon,authenticated;
create index if not exists nest_push_devices_user_idx on public.nest_push_devices(user_id);

create or replace function public.nest_push_register(p_subscription jsonb,p_person text,p_timezone text)
returns uuid
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); ep text; result_id uuid;
begin
  if u is null or not exists(select 1 from public.nest_members m where m.user_id=u) then
    raise exception 'Family membership required' using errcode='42501';
  end if;
  ep:=p_subscription->>'endpoint';
  if p_person is null or p_person not in ('a','d') or
     p_timezone is null or length(p_timezone)>100 or
     not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=p_timezone) or
     p_subscription is null or jsonb_typeof(p_subscription)<>'object' or length(p_subscription::text)>12000 or
     ep is null or length(ep)>4096 or
     ep !~ '^https://([a-z0-9-]+[.])*push[.]apple[.]com/[^[:space:]#]+$' and
     ep !~ '^https://(fcm[.]googleapis[.]com|updates[.]push[.]services[.]mozilla[.]com)/[^[:space:]#]+$' or
     coalesce(p_subscription#>>'{keys,p256dh}','') !~ '^[A-Za-z0-9_-]{87}$' or
     coalesce(p_subscription#>>'{keys,auth}','') !~ '^[A-Za-z0-9_-]{22}$' then
    raise exception 'Invalid push subscription';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('nest-push:'||u::text,0));
  if not exists(select 1 from public.nest_push_devices d where d.user_id=u and d.endpoint=ep)
    and (select count(*) from public.nest_push_devices d where d.user_id=u)>=10 then
    raise exception 'Device limit reached';
  end if;
  insert into public.nest_push_devices as d(user_id,endpoint,subscription,person,timezone)
  values(u,ep,jsonb_build_object('endpoint',ep,'keys',jsonb_build_object(
    'p256dh',p_subscription#>>'{keys,p256dh}','auth',p_subscription#>>'{keys,auth}'
  )),p_person,p_timezone)
  on conflict(endpoint) do update set subscription=excluded.subscription,
    person=excluded.person,timezone=excluded.timezone,updated_at=now()
    where d.user_id=u
  returning d.id into result_id;
  if result_id is null then raise exception 'Device belongs to another account' using errcode='42501'; end if;
  return result_id;
end; $$;

create or replace function public.nest_push_unregister(p_endpoint text)
returns boolean
language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode='42501'; end if;
  delete from public.nest_push_devices d where d.user_id=auth.uid() and d.endpoint=p_endpoint;
  return found;
end; $$;

revoke all on function public.nest_push_register(jsonb,text,text) from public,anon,authenticated;
revoke all on function public.nest_push_unregister(text) from public,anon,authenticated;
grant execute on function public.nest_push_register(jsonb,text,text) to authenticated;
grant execute on function public.nest_push_unregister(text) to authenticated;
commit;

-- Safe verification: counts only; never display push endpoints or keys.
select count(*) as registered_devices from public.nest_push_devices;
