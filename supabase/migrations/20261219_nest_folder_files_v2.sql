-- Apply after the already installed attachment v1 module.
-- Only widens the allowed parent to typed file cards, not ordinary lists.
-- Existing entry uploads, private bucket, policies and RPCs are unchanged.
begin;
create or replace function public.nest_attachment_entry_allowed_v1(p_family uuid,p_entry uuid)
returns boolean language sql stable security definer set search_path='' as $fn$
 select auth.uid() is not null and exists(
  select 1 from public.nest_members m
  join public.nest_items e on e.family_id=m.family_id
  where m.user_id=auth.uid() and m.family_id=p_family and e.id=p_entry
    and coalesce(e.data->>'deleted','false')<>'true'
    and (
      (e.data->>'type'='list' and e.data#>>'{nestContent,kind}'='files'
       and jsonb_typeof(e.data->'nestSpace')='object')
      or (e.data->>'type'='entry' and exists(
        select 1 from public.nest_items l where l.family_id=e.family_id
          and l.id::text=e.data->>'parent' and l.data->>'type'='list'
          and coalesce(l.data->>'deleted','false')<>'true'
      ))
    )
 );
$fn$;
revoke all on function public.nest_attachment_entry_allowed_v1(uuid,uuid) from public,anon,authenticated;
commit;
select 'NEST folder file access upgraded; bucket remains private' as result;
