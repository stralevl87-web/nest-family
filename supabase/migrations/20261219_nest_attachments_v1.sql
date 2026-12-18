-- Private attachment bucket. Existing items and other buckets are untouched.
begin;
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
commit;
select 'NEST private attachments schema installed' as result;
