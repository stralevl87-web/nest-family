-- NEST v0.6: family-scoped health overview. No subscription or secret values exposed.
begin;
create or replace function public.nest_health()
returns jsonb language plpgsql security definer set search_path='' as $nest_health$
declare f uuid; u uuid:=auth.uid(); device_count int; own_count int; result jsonb;
begin
 select m.family_id into f from public.nest_members m where m.user_id=u;
 if f is null then raise exception 'Family membership required' using errcode='42501'; end if;
 select count(*),count(*) filter(where d.user_id=u) into device_count,own_count
 from public.nest_push_devices d join public.nest_members m on m.user_id=d.user_id where m.family_id=f;
 select jsonb_build_object('serverTime',now(),'devices',device_count,'ownDevices',own_count,
  'recent',coalesce((select jsonb_agg(to_jsonb(q)) from (
    select l.status,l.due_at,l.finished_at,l.slot,i.data->>'title' as title,d.person
    from public.nest_reminder_log l join public.nest_push_devices d on d.id=l.device_id
    join public.nest_members m on m.user_id=d.user_id
    left join public.nest_items i on i.id=l.item_id and i.family_id=m.family_id
    where m.family_id=f and l.claimed_at>now()-interval '7 days'
    order by l.claimed_at desc limit 25
  ) q),'[]'::jsonb)) into result;
 return result;
end;
$nest_health$;
revoke all on function public.nest_health() from public,anon,authenticated;
grant execute on function public.nest_health() to authenticated;
commit;
select 'NEST health migration OK' as result;
