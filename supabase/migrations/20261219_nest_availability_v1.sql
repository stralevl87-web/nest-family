-- NEST 2.0 availability: independent additive storage; no changes to nest_items.
begin;
create table public.nest_availability_v1 (
 family_id uuid not null,
 id uuid not null,
 owner_id uuid not null,
 rev bigint not null check (rev > 0),
 block jsonb not null,
 deleted boolean not null default false,
 primary key(family_id,id)
);
alter table public.nest_availability_v1 enable row level security;
revoke all on public.nest_availability_v1 from public, anon, authenticated;

-- No direct client access: even a family member receives only the redacted projection.
create function public.nest_availability_read_v1(p_family uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare actor uuid := auth.uid(); result jsonb;
begin
 if actor is null or not exists(select 1 from public.nest_members m where m.user_id=actor and m.family_id=p_family)
 then raise exception 'Not a family member' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('revision',a.rev,'block',
   case when a.owner_id=actor or a.block->>'visibility'='full' then a.block
        else jsonb_set(a.block,'{title}',to_jsonb('Занят / занята'::text)) end)
   order by a.block->>'firstDay', a.id),'[]'::jsonb) into result
 from public.nest_availability_v1 a where a.family_id=p_family and not a.deleted;
 return result;
end $fn$;

create function public.nest_availability_write_v1(p_family uuid,p_id uuid,p_base bigint,p_block jsonb)
returns bigint language plpgsql security definer set search_path='' as $fn$
declare actor uuid := auth.uid(); existing public.nest_availability_v1%rowtype;
 normalized jsonb; first_day date; until_day date; weekdays integer[]; exceptions text[];
 start_min integer; end_min integer; next_rev bigint; deleting boolean := p_block is null or p_block='null'::jsonb;
begin
 if actor is null or not exists(select 1 from public.nest_members m where m.user_id=actor and m.family_id=p_family)
 then raise exception 'Not a family member' using errcode='42501'; end if;
 if p_id is null or p_base is null or p_base<0 then raise exception 'Invalid revision'; end if;
 if not deleting then
  if jsonb_typeof(p_block) is distinct from 'object'
    or jsonb_typeof(p_block->'title') is distinct from 'string'
    or length(btrim(p_block->>'title')) not between 1 and 180
    or coalesce(p_block->>'visibility','') not in ('full','busy')
    or jsonb_typeof(p_block->'weekdays') is distinct from 'array'
    or jsonb_typeof(p_block->'excludedDays') is distinct from 'array'
    or jsonb_typeof(p_block->'startMinute') is distinct from 'number'
    or jsonb_typeof(p_block->'endMinute') is distinct from 'number'
    or coalesce(p_block->>'firstDay','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
    or jsonb_array_length(p_block->'weekdays')>7
    or jsonb_array_length(p_block->'excludedDays')>366
   then raise exception 'Invalid block'; end if;
  first_day := (p_block->>'firstDay')::date;
  if p_block->>'repeatUntil' is not null then
   if (p_block->>'repeatUntil') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid end date'; end if;
   until_day := (p_block->>'repeatUntil')::date;
  end if;
  start_min := (p_block->>'startMinute')::integer;
  end_min := (p_block->>'endMinute')::integer;
  select coalesce(array_agg(v::integer order by v::integer),array[]::integer[]) into weekdays
    from jsonb_array_elements_text(p_block->'weekdays') as w(v);
  select coalesce(array_agg(v order by v),array[]::text[]) into exceptions
    from jsonb_array_elements_text(p_block->'excludedDays') as e(v);
  if start_min<0 or start_min>=1440 or end_min<=start_min or end_min>1440
   or exists(select 1 from unnest(weekdays) as w(v) where v is null or v not between 1 and 7)
   or cardinality(weekdays)<>(select count(distinct v) from unnest(weekdays) as w(v))
   or cardinality(exceptions)<>(select count(distinct v) from unnest(exceptions) as e(v))
   or (cardinality(weekdays)=0 and (until_day is not null or cardinality(exceptions)>0))
   or until_day<first_day
   or exists(select 1 from unnest(exceptions) as e(v) where v is null or v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v::date<first_day)
   then raise exception 'Invalid schedule'; end if;
  -- Rebuild allowlisted data, derive identity on the server. No hidden fields.
  normalized:=jsonb_build_object('id',p_id,'ownerID',actor,'title',btrim(p_block->>'title'),
    'firstDay',to_char(first_day,'YYYY-MM-DD'),'startMinute',start_min,'endMinute',end_min,
    'weekdays',to_jsonb(weekdays),'repeatUntil',case when until_day is null then null else to_char(until_day,'YYYY-MM-DD') end,
    'excludedDays',to_jsonb(exceptions),'visibility',p_block->>'visibility');
 end if;
 select * into existing from public.nest_availability_v1 where family_id=p_family and id=p_id for update;
 if not found then
  if deleting or p_base<>0 then raise exception 'Schedule conflict' using errcode='40001'; end if;
  insert into public.nest_availability_v1(family_id,id,owner_id,rev,block)
   values(p_family,p_id,actor,1,normalized);
  return 1;
 end if;
 if existing.owner_id<>actor then raise exception 'Only owner may edit' using errcode='42501'; end if;
 -- A network retry of the exact same accepted write is harmless.
 if existing.rev=p_base+1 and existing.deleted=deleting
   and (deleting or existing.block=normalized) then return existing.rev; end if;
 if existing.rev<>p_base or existing.deleted then raise exception 'Schedule conflict' using errcode='40001'; end if;
 next_rev:=existing.rev+1;
 update public.nest_availability_v1 set rev=next_rev,deleted=deleting,
    block=case when deleting then '{}'::jsonb else normalized end
 where family_id=p_family and id=p_id;
 return next_rev;
end $fn$;

revoke all on function public.nest_availability_read_v1(uuid) from public,anon,authenticated;
revoke all on function public.nest_availability_write_v1(uuid,uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.nest_availability_read_v1(uuid) to authenticated;
grant execute on function public.nest_availability_write_v1(uuid,uuid,bigint,jsonb) to authenticated;
commit;
select 'NEST availability schema installed' as result;
