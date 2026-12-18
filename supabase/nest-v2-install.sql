-- NEST 2.0: one-time installation with automatic rollback-only smoke tests.
-- Run ONLY in the existing NEST Supabase project, not TURTLE.
begin;
do $preflight$
begin
 if to_regclass('public.nest_families') is null or to_regclass('public.nest_members') is null
 or to_regclass('public.nest_items') is null or to_regclass('storage.objects') is null
 or to_regclass('storage.buckets') is null then raise exception 'NEST schema not found. Check project.'; end if;
 if not exists(select 1 from public.nest_members a join public.nest_members b
   on a.family_id=b.family_id and a.user_id<>b.user_id)
 then raise exception 'NEST family with two accounts not found'; end if;
 if not exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
   where n.nspname='storage' and c.relname='objects' and c.relrowsecurity)
 then raise exception 'Storage RLS is disabled'; end if;
 if to_regclass('public.nest_availability_v1') is not null
 or to_regclass('public.nest_attachments_v1') is not null
 or to_regclass('public.nest_category_layout_v1') is not null
 or exists(select 1 from storage.buckets where id='nest-family-files-v1')
 then raise exception 'NEST 2.0 objects already exist. Do not rerun installation.'; end if;
end $preflight$;


-- NEST 2.0 availability: independent additive storage; no changes to nest_items.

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

-- No direct client access: authenticated family members receive the same schedule.
create function public.nest_availability_read_v1(p_family uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare actor uuid := auth.uid(); result jsonb;
begin
 if actor is null or not exists(select 1 from public.nest_members m where m.user_id=actor and m.family_id=p_family)
 then raise exception 'Not a family member' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('revision',a.rev,'block',a.block)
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
    'excludedDays',to_jsonb(exceptions));
 end if;
 -- Serialize creation as well as updates, so two concurrent retries cannot race.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('nest-availability:'||p_family::text||':'||p_id::text,0));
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

-- Private attachment bucket. Existing items and other buckets are untouched.

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('nest-family-files-v1','nest-family-files-v1',false,10485760,array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
do $check$
begin
 if not exists(select 1 from storage.buckets where id='nest-family-files-v1' and not public
   and file_size_limit=10485760
   and allowed_mime_types @> array['application/pdf','image/jpeg','image/png']
   and allowed_mime_types <@ array['application/pdf','image/jpeg','image/png'])
 then raise exception 'Unexpected NEST bucket configuration'; end if;
end $check$;

create table public.nest_attachments_v1 (
 family_id uuid not null references public.nest_families(id),
 entry_id uuid not null,
 id uuid not null,
 actor_id uuid not null,
 filename text not null check(length(filename) between 1 and 180),
 mime text not null check(mime in ('application/pdf','image/jpeg','image/png')),
 bytes integer not null check(bytes between 1 and 10485760),
 object_name text not null unique,
 created_at timestamptz not null default now(),
 hidden boolean not null default false,
 primary key(family_id,id)
);
alter table public.nest_attachments_v1 enable row level security;
revoke all on public.nest_attachments_v1 from public,anon,authenticated;

create function public.nest_attachment_entry_allowed_v1(p_family uuid,p_entry uuid)
returns boolean language sql stable security definer set search_path='' as $fn$
 select auth.uid() is not null and exists(
  select 1 from public.nest_members m
  join public.nest_items e on e.family_id=m.family_id
  join public.nest_items l on l.family_id=e.family_id and l.id::text=e.data->>'parent'
  where m.user_id=auth.uid() and m.family_id=p_family and e.id=p_entry
   and e.data->>'type'='entry' and l.data->>'type'='list'
   and coalesce(e.data->>'deleted','false')<>'true' and coalesce(l.data->>'deleted','false')<>'true'
 );
$fn$;
revoke all on function public.nest_attachment_entry_allowed_v1(uuid,uuid) from public,anon,authenticated;

create function public.nest_attachment_object_allowed_v1(p_name text,p_upload boolean)
returns boolean language sql stable security definer set search_path='' as $fn$
 select exists(select 1 from public.nest_attachments_v1 a
   where a.object_name=p_name and not a.hidden
    and public.nest_attachment_entry_allowed_v1(a.family_id,a.entry_id)
    and (not p_upload or a.actor_id=auth.uid()));
$fn$;
revoke all on function public.nest_attachment_object_allowed_v1(text,boolean) from public;
grant execute on function public.nest_attachment_object_allowed_v1(text,boolean) to anon,authenticated;

-- Restrictive guards also defeat unrelated broad permissive storage policies.
create policy nest_files_guard_read_v1 on storage.objects as restrictive for select to public
 using(bucket_id<>'nest-family-files-v1' or public.nest_attachment_object_allowed_v1(name,false));
create policy nest_files_guard_insert_v1 on storage.objects as restrictive for insert to public
 with check(bucket_id<>'nest-family-files-v1' or public.nest_attachment_object_allowed_v1(name,true));
create policy nest_files_guard_update_v1 on storage.objects as restrictive for update to public
 using(bucket_id<>'nest-family-files-v1') with check(bucket_id<>'nest-family-files-v1');
create policy nest_files_guard_delete_v1 on storage.objects as restrictive for delete to public
 using(bucket_id<>'nest-family-files-v1');
create policy nest_files_read_v1 on storage.objects for select to authenticated
 using(bucket_id='nest-family-files-v1' and public.nest_attachment_object_allowed_v1(name,false));
create policy nest_files_insert_v1 on storage.objects for insert to authenticated
 with check(bucket_id='nest-family-files-v1' and public.nest_attachment_object_allowed_v1(name,true));

create function public.nest_attachment_reserve_v1(p_family uuid,p_entry uuid,p_id uuid,p_filename text,p_mime text,p_bytes integer)
returns text language plpgsql security definer set search_path='' as $fn$
declare path text; ext text; existing public.nest_attachments_v1%rowtype;
begin
 if not public.nest_attachment_entry_allowed_v1(p_family,p_entry)
 then raise exception 'Family entry required' using errcode='42501'; end if;
 if p_id is null or p_filename is null or length(btrim(p_filename)) not between 1 and 180
    or p_filename ~ '[[:cntrl:]/]' or strpos(p_filename,chr(92))>0
    or p_bytes is null or p_bytes not between 1 and 10485760
 then raise exception 'Invalid attachment'; end if;
 ext:=case p_mime when 'application/pdf' then 'pdf' when 'image/jpeg' then 'jpg' when 'image/png' then 'png' end;
 if ext is null then raise exception 'Invalid file type'; end if;
 path:=p_family::text||'/'||p_entry::text||'/'||p_id::text||'.'||ext;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('nest-attachment:'||p_family::text||':'||p_entry::text,0));
 select * into existing from public.nest_attachments_v1 where family_id=p_family and id=p_id;
 if found then
  if existing.actor_id=auth.uid() and existing.object_name=path and existing.filename=btrim(p_filename)
     and existing.mime=p_mime and existing.bytes=p_bytes and not existing.hidden then return path; end if;
  raise exception 'Attachment ID already used';
 end if;
 if (select count(*) from public.nest_attachments_v1 where family_id=p_family and entry_id=p_entry and not hidden)>=100
 then raise exception 'Attachment limit reached'; end if;
 insert into public.nest_attachments_v1(family_id,entry_id,id,actor_id,filename,mime,bytes,object_name)
 values(p_family,p_entry,p_id,auth.uid(),btrim(p_filename),p_mime,p_bytes,path);
 return path;
end $fn$;

create function public.nest_attachment_list_v1(p_family uuid,p_entry uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare result jsonb;
begin
 if not public.nest_attachment_entry_allowed_v1(p_family,p_entry)
 then raise exception 'Family entry required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'entryID',a.entry_id,'filename',a.filename,
   'mime',a.mime,'bytes',a.bytes,'path',a.object_name,'hidden',a.hidden) order by a.created_at,a.id),'[]'::jsonb)
 into result from public.nest_attachments_v1 a
 where a.family_id=p_family and a.entry_id=p_entry
 and exists(select 1 from storage.objects o where o.bucket_id='nest-family-files-v1' and o.name=a.object_name);
 return result;
end $fn$;

-- Soft removal only; both parents can restore. Never delete binary data via SQL.
create function public.nest_attachment_hide_v1(p_family uuid,p_entry uuid,p_id uuid,p_hidden boolean)
returns boolean language plpgsql security definer set search_path='' as $fn$
begin
 if not public.nest_attachment_entry_allowed_v1(p_family,p_entry)
 then raise exception 'Family entry required' using errcode='42501'; end if;
 if p_hidden is null then raise exception 'Invalid hidden value'; end if;
 update public.nest_attachments_v1 set hidden=p_hidden where family_id=p_family and entry_id=p_entry and id=p_id;
 return found;
end $fn$;
revoke all on function public.nest_attachment_reserve_v1(uuid,uuid,uuid,text,text,integer) from public,anon,authenticated;
revoke all on function public.nest_attachment_list_v1(uuid,uuid) from public,anon,authenticated;
revoke all on function public.nest_attachment_hide_v1(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.nest_attachment_reserve_v1(uuid,uuid,uuid,text,text,integer) to authenticated;
grant execute on function public.nest_attachment_list_v1(uuid,uuid) to authenticated;
grant execute on function public.nest_attachment_hide_v1(uuid,uuid,uuid,boolean) to authenticated;

-- Family category layout: additive, no rewriting of existing list rows.

create table public.nest_category_layout_v1 (
 family_id uuid not null references public.nest_families(id),
 space text not null check(space in ('a','d','v','e','g')),
 revision bigint not null check(revision>0),
 categories jsonb not null,
 primary key(family_id,space)
);
alter table public.nest_category_layout_v1 enable row level security;
revoke all on public.nest_category_layout_v1 from public,anon,authenticated;

create function public.nest_category_layout_read_v1(p_family uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 if not exists(select 1 from public.nest_members m where m.family_id=p_family and m.user_id=auth.uid())
 then raise exception 'Family membership required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('space',space,'revision',revision,'categories',categories))
 from public.nest_category_layout_v1 where family_id=p_family),'[]'::jsonb);
end $fn$;

create function public.nest_category_layout_write_v1(p_family uuid,p_space text,p_base bigint,p_categories jsonb)
returns bigint language plpgsql security definer set search_path='' as $fn$
declare prior public.nest_category_layout_v1%rowtype; required text[]; item jsonb; normalized jsonb; next_rev bigint;
begin
 if not exists(select 1 from public.nest_members m where m.family_id=p_family and m.user_id=auth.uid())
 then raise exception 'Family membership required' using errcode='42501'; end if;
 required:=case p_space
 when 'a' then array['health','purchases','wishlist','development','city','home','rest']
 when 'd' then array['health','wishlist','home','city','purchases','development','rest']
 when 'v' then array['health','school','clubs','wishlist','purchases','games']
 when 'e' then array['health','wishlist','learning']
 when 'g' then array['children','home','leisure','kitchen','repair'] end;
 if required is null or p_base is null or p_base<0 or jsonb_typeof(p_categories) is distinct from 'array'
 then raise exception 'Invalid category layout'; end if;
 if jsonb_array_length(p_categories)>60 or length(p_categories::text)>24000
 then raise exception 'Too many categories'; end if;
 for item in select value from jsonb_array_elements(p_categories) loop
  if jsonb_typeof(item) is distinct from 'object' or jsonb_typeof(item->'id') is distinct from 'string'
     or jsonb_typeof(item->'title') is distinct from 'string'
     or (not (item->>'id'=any(required)) and item->>'id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
     or length(item->>'title') not between 1 and 80 or btrim(item->>'title')<>item->>'title'
     or item->>'title' ~ '[[:cntrl:]]' then raise exception 'Invalid category'; end if;
 end loop;
 if (select count(distinct x->>'id') from jsonb_array_elements(p_categories) as t(x))<>jsonb_array_length(p_categories)
 or (select count(distinct lower(x->>'title')) from jsonb_array_elements(p_categories) as t(x))<>jsonb_array_length(p_categories)
 or exists(select 1 from unnest(required) as r(id) where not exists(select 1 from jsonb_array_elements(p_categories) as t(x) where x->>'id'=r.id))
 then raise exception 'Missing or duplicate category'; end if;
 select jsonb_agg(jsonb_build_object('id',x->>'id','title',x->>'title') order by ord) into normalized
 from jsonb_array_elements(p_categories) with ordinality as t(x,ord);
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('nest-category:'||p_family::text||':'||p_space,0));
 select * into prior from public.nest_category_layout_v1 where family_id=p_family and space=p_space;
 if found then
  if prior.revision=p_base+1 and prior.categories=normalized then return prior.revision; end if;
  if prior.revision<>p_base then raise exception 'Category layout conflict' using errcode='40001'; end if;
  if exists(select 1 from jsonb_array_elements(prior.categories) as old(x)
      where not exists(select 1 from jsonb_array_elements(normalized) as new(y) where y->>'id'=x->>'id'))
  then raise exception 'Existing categories cannot be removed'; end if;
 elsif p_base<>0 then raise exception 'Category layout conflict' using errcode='40001';
 end if;
 next_rev:=p_base+1;
 insert into public.nest_category_layout_v1(family_id,space,revision,categories)
 values(p_family,p_space,next_rev,normalized)
 on conflict(family_id,space) do update set revision=excluded.revision,categories=excluded.categories;
 return next_rev;
end $fn$;
revoke all on function public.nest_category_layout_read_v1(uuid) from public,anon,authenticated;
revoke all on function public.nest_category_layout_write_v1(uuid,text,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.nest_category_layout_read_v1(uuid) to authenticated;
grant execute on function public.nest_category_layout_write_v1(uuid,text,bigint,jsonb) to authenticated;

-- Verify all three modules before committing any schema changes.
savepoint nest_v2_smoke;

-- Run after migration, in Supabase SQL editor as database administrator.
-- All synthetic changes roll back; no existing schedule is changed.

do $test$
declare f uuid; a uuid; d uuid; id uuid:=gen_random_uuid(); b jsonb;
 visible jsonb; revision bigint; stranger uuid:=gen_random_uuid();
begin
 select m.family_id,m.user_id,n.user_id into f,a,d
 from public.nest_members m join public.nest_members n
 on n.family_id=m.family_id and n.user_id<>m.user_id limit 1;
 if f is null then raise exception 'Need two family members for smoke test'; end if;
 if has_table_privilege('authenticated','public.nest_availability_v1','SELECT')
 or has_table_privilege('authenticated','public.nest_availability_v1','INSERT')
 or has_function_privilege('anon','public.nest_availability_read_v1(uuid)','EXECUTE')
 or has_function_privilege('anon','public.nest_availability_write_v1(uuid,uuid,bigint,jsonb)','EXECUTE')
 then raise exception 'Unexpected direct access'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 b:=jsonb_build_object('id',id,'ownerID',d,'title','SYNTHETIC AVAILABILITY TITLE','firstDay','2026-12-19',
 'startMinute',540,'endMinute',600,'weekdays',jsonb_build_array(1,3,5),'excludedDays','[]'::jsonb);
 revision:=public.nest_availability_write_v1(f,id,0,b);
 if revision<>1 or public.nest_availability_write_v1(f,id,0,b)<>1 then raise exception 'Create/retry failed'; end if;
 select value into visible from jsonb_array_elements(public.nest_availability_read_v1(f)) where value->'block'->>'id'=id::text;
 if visible->'block'->>'title' is distinct from 'SYNTHETIC AVAILABILITY TITLE'
 or visible->'block'->>'ownerID' is distinct from a::text then raise exception 'Owner projection failed'; end if;
 perform set_config('request.jwt.claim.sub',d::text,true);
 select value into visible from jsonb_array_elements(public.nest_availability_read_v1(f)) where value->'block'->>'id'=id::text;
 if visible->'block'->>'title' is distinct from 'SYNTHETIC AVAILABILITY TITLE'
 or visible->'block'->>'startMinute' is distinct from '540'
 or visible->'block'->>'endMinute' is distinct from '600' then raise exception 'Shared view failed'; end if;
 begin
  perform public.nest_availability_write_v1(f,id,1,b);
  raise exception 'Other parent changed owner record';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 begin
  perform public.nest_availability_read_v1(f);
  raise exception 'Stranger read family schedule';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 b:=jsonb_set(b,'{title}','"UPDATED SHARED TITLE"'::jsonb);
 if public.nest_availability_write_v1(f,id,1,b)<>2 then raise exception 'Update failed'; end if;
 begin
  perform public.nest_availability_write_v1(f,id,1,jsonb_set(b,'{title}','"STALE"'::jsonb));
  raise exception 'Stale revision accepted';
 exception when serialization_failure then null; end;
 perform set_config('request.jwt.claim.sub',d::text,true);
 select value into visible from jsonb_array_elements(public.nest_availability_read_v1(f)) where value->'block'->>'id'=id::text;
 if visible->'block'->>'title' is distinct from 'UPDATED SHARED TITLE' then raise exception 'Shared update failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 if public.nest_availability_write_v1(f,id,2,null)<>3 then raise exception 'Delete failed'; end if;
 if exists(select 1 from jsonb_array_elements(public.nest_availability_read_v1(f)) where value->'block'->>'id'=id::text) then raise exception 'Deleted row visible'; end if;
end $test$;

-- Rollback-only authorization smoke test. Does not create real Storage files.
-- Run after installing 20261219_nest_attachments_v1.sql.

do $test$
declare f uuid; a uuid; d uuid; stranger uuid:=gen_random_uuid();
 l uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); p text;
begin
 select m.family_id,m.user_id,n.user_id into f,a,d
 from public.nest_members m join public.nest_members n on n.family_id=m.family_id and n.user_id<>m.user_id limit 1;
 if f is null then raise exception 'Two family members required'; end if;
 if not exists(select 1 from storage.buckets where id='nest-family-files-v1' and not public)
 or has_table_privilege('authenticated','public.nest_attachments_v1','SELECT')
 or has_function_privilege('anon','public.nest_attachment_reserve_v1(uuid,uuid,uuid,text,text,integer)','EXECUTE')
 then raise exception 'Unexpected attachment access'; end if;
 insert into public.nest_items(family_id,id,rev,data,nonce) values
 (f,l,1,jsonb_build_object('id',l,'type','list','title','SYNTHETIC LIST'),gen_random_uuid()),
 (f,e,1,jsonb_build_object('id',e,'type','entry','title','SYNTHETIC ENTRY','parent',l),gen_random_uuid());
 perform set_config('request.jwt.claim.sub',a::text,true);
 p:=public.nest_attachment_reserve_v1(f,e,i,'synthetic.pdf','application/pdf',100);
 if p is distinct from f::text||'/'||e::text||'/'||i::text||'.pdf'
 or not public.nest_attachment_object_allowed_v1(p,true)
 or not public.nest_attachment_object_allowed_v1(p,false)
 then raise exception 'Owner reservation failed'; end if;
 if public.nest_attachment_reserve_v1(f,e,i,'synthetic.pdf','application/pdf',100) is distinct from p
 then raise exception 'Retry failed'; end if;
 if public.nest_attachment_list_v1(f,e) is distinct from '[]'::jsonb
 then raise exception 'Incomplete upload listed'; end if;
 perform set_config('request.jwt.claim.sub',d::text,true);
 if not public.nest_attachment_object_allowed_v1(p,false)
 or public.nest_attachment_object_allowed_v1(p,true)
 then raise exception 'Second parent access mismatch'; end if;
 -- Separate mutation and STABLE authorization reads into distinct SQL statements.
 -- A STABLE function uses the snapshot at the start of its calling statement.
 if not public.nest_attachment_hide_v1(f,e,i,true)
 then raise exception 'Soft removal mutation failed'; end if;
 if public.nest_attachment_object_allowed_v1(p,false)
 or public.nest_attachment_object_allowed_v1(p,true)
 then raise exception 'Hidden attachment still accessible'; end if;
 if not public.nest_attachment_hide_v1(f,e,i,false)
 then raise exception 'Restore mutation failed'; end if;
 if not public.nest_attachment_object_allowed_v1(p,false)
 then raise exception 'Restored attachment still inaccessible'; end if;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 if public.nest_attachment_object_allowed_v1(p,false)
 or public.nest_attachment_object_allowed_v1(p,true)
 then raise exception 'Outsider accessed object'; end if;
 begin
  perform public.nest_attachment_list_v1(f,e);
  raise exception 'Outsider listed attachments';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 update public.nest_items set data=data||'{"deleted":true}'::jsonb where family_id=f and id=l;
 if public.nest_attachment_object_allowed_v1(p,false) then raise exception 'Deleted list exposed attachment'; end if;
end $test$;

-- Rollback-only shared category authorization and revision smoke test.

do $test$
declare f uuid; a uuid; d uuid; stranger uuid:=gen_random_uuid(); layout jsonb; updated jsonb;
begin
 select m.family_id,m.user_id,n.user_id into f,a,d
 from public.nest_members m join public.nest_members n on n.family_id=m.family_id and n.user_id<>m.user_id limit 1;
 if f is null then raise exception 'Two family members required'; end if;
 -- Test an isolated layout within the transaction, preserving original rows.
 if exists(select 1 from public.nest_category_layout_v1 where family_id=f and space='e') then raise exception 'Unexpected pre-existing layout'; end if;
 layout:='[{"id":"health","title":"Здоровье"},{"id":"wishlist","title":"Вишлисты"},{"id":"learning","title":"Развивашки"}]'::jsonb;
 perform set_config('request.jwt.claim.sub',a::text,true);
 if public.nest_category_layout_write_v1(f,'e',0,layout)<>1 then raise exception 'Create failed'; end if;
 if public.nest_category_layout_write_v1(f,'e',0,layout)<>1 then raise exception 'Retry failed'; end if;
 perform set_config('request.jwt.claim.sub',d::text,true);
 if not exists(select 1 from jsonb_array_elements(public.nest_category_layout_read_v1(f)) as t(x) where x->>'space'='e' and x->'categories'=layout)
 then raise exception 'Second parent cannot read'; end if;
 updated:=jsonb_set(layout,'{0,title}','"Медицина"'::jsonb);
 if public.nest_category_layout_write_v1(f,'e',1,updated)<>2 then raise exception 'Update failed'; end if;
 begin
  perform public.nest_category_layout_write_v1(f,'e',0,layout);
  raise exception 'Stale revision accepted';
 exception when serialization_failure then null; end;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 begin
  perform public.nest_category_layout_read_v1(f);
  raise exception 'Outsider read category layout';
 exception when insufficient_privilege then null; end;
end $test$;

rollback to savepoint nest_v2_smoke;
release savepoint nest_v2_smoke;
commit;
select 'NEST 2.0 CLOUD READY — 3 modules installed; smoke tests passed; synthetic data rolled back' as result;
