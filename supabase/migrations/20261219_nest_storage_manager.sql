-- Requires the existing v1 attachment module and v2 file cards.
-- No objects are deleted by this migration. Never remove rows from storage.objects by SQL.
begin;
alter table public.nest_attachments_v1 add column if not exists purge_actor uuid;
alter table public.nest_attachments_v1 add column if not exists purge_until timestamptz;

create or replace function public.nest_storage_index_v3(p_family uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.nest_members where family_id=p_family and user_id=auth.uid())
 then raise exception 'Family membership required' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object(
 'id',a.id,'entryID',a.entry_id,'filename',a.filename,'mime',a.mime,
 'bytes',coalesce((o.metadata->>'size')::bigint,a.bytes),'path',a.object_name,'hidden',a.hidden)
 order by a.id),'[]'::jsonb)
 from public.nest_attachments_v1 a join storage.objects o
 on o.bucket_id='nest-family-files-v1' and o.name=a.object_name where a.family_id=p_family);
end $$;

create or replace function public.nest_changes_v3(p_family uuid)
returns text language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.nest_members where family_id=p_family and user_id=auth.uid())
 then raise exception 'Family membership required' using errcode='42501'; end if;
 return (select md5(coalesce(string_agg(id::text||':'||rev::text,',' order by id),'')) from public.nest_items where family_id=p_family);
end $$;

-- A confirmed purge is irreversible. Allow resuming a failed Storage request
-- without permitting the old restore RPC to race an in-flight delete.
create or replace function public.nest_storage_claim_v3(p_family uuid,p_id uuid)
returns text language plpgsql security definer set search_path='' as $$
declare target text;
begin
 if not exists(select 1 from public.nest_members where family_id=p_family and user_id=auth.uid())
 then raise exception 'Family membership required' using errcode='42501'; end if;
 update public.nest_attachments_v1 set purge_actor=auth.uid(), purge_until=now()+interval '90 seconds'
 where family_id=p_family and id=p_id and hidden
 and (purge_actor is null or purge_actor=auth.uid() or purge_until<now())
 returning object_name into target;
 if target is null then raise exception 'Only hidden objects can be purged'; end if;
 return target;
end $$;

create or replace function public.nest_storage_no_restore_v3()
returns trigger language plpgsql set search_path='' as $$
begin
 if old.purge_actor is not null and not new.hidden then raise exception 'File is pending permanent deletion'; end if;
 return new;
end $$;
drop trigger if exists nest_storage_no_restore_v3 on public.nest_attachments_v1;
create trigger nest_storage_no_restore_v3 before update of hidden on public.nest_attachments_v1
 for each row execute function public.nest_storage_no_restore_v3();

create or replace function public.nest_storage_purge_allowed_v3(p_name text)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.nest_attachments_v1 a join public.nest_members m
 on a.family_id=m.family_id where m.user_id=auth.uid() and a.purge_actor=m.user_id
 and a.hidden and a.purge_until>now() and a.object_name=p_name);
$$;
revoke all on function public.nest_storage_no_restore_v3() from public,anon,authenticated;
revoke all on function public.nest_storage_index_v3(uuid),public.nest_changes_v3(uuid),
 public.nest_storage_claim_v3(uuid,uuid),public.nest_storage_purge_allowed_v3(text) from public,anon;
grant execute on function public.nest_storage_index_v3(uuid),public.nest_changes_v3(uuid),
 public.nest_storage_claim_v3(uuid,uuid),public.nest_storage_purge_allowed_v3(text) to authenticated;
grant execute on function public.nest_storage_purge_allowed_v3(text) to anon;

-- Storage remove requires both SELECT and DELETE for the exact claimed path.
alter policy nest_files_guard_read_v1 on storage.objects using (
 bucket_id<>'nest-family-files-v1' or public.nest_attachment_object_allowed_v1(name,false)
 or public.nest_storage_purge_allowed_v3(name));
alter policy nest_files_guard_delete_v1 on storage.objects using (
 bucket_id<>'nest-family-files-v1' or public.nest_storage_purge_allowed_v3(name));
drop policy if exists nest_purge_select_v3 on storage.objects;
create policy nest_purge_select_v3 on storage.objects for select to authenticated
 using(bucket_id='nest-family-files-v1' and public.nest_storage_purge_allowed_v3(name));
drop policy if exists nest_purge_delete_v3 on storage.objects;
create policy nest_purge_delete_v3 on storage.objects for delete to authenticated
 using(bucket_id='nest-family-files-v1' and public.nest_storage_purge_allowed_v3(name));

-- Synthetic authorization checks. Roll back fixture rows via a subtransaction.
do $test$
declare f uuid; u uuid; other uuid; i uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); p text;
begin
 select a.family_id,a.user_id,b.user_id into f,u,other from public.nest_members a
 join public.nest_members b on a.family_id=b.family_id and a.user_id<>b.user_id limit 1;
 if f is null or not exists(select 1 from storage.buckets where id='nest-family-files-v1' and not public)
 or has_function_privilege('anon','public.nest_storage_claim_v3(uuid,uuid)','execute')
 then raise exception 'Expected private bucket and two members'; end if;
 begin
 p:=f::text||'/'||e::text||'/'||i::text||'.pdf';
 insert into public.nest_attachments_v1(family_id,entry_id,id,actor_id,filename,mime,bytes,object_name)
 values(f,e,i,u,'test.pdf','application/pdf',10,p);
 perform set_config('request.jwt.claim.sub',u::text,true);
 begin
 perform public.nest_storage_claim_v3(f,i);
 raise exception 'Active file was claimable' using errcode='22000';
 exception when raise_exception then if sqlerrm<>'Only hidden objects can be purged' then raise; end if; end;
 update public.nest_attachments_v1 set hidden=true where id=i and family_id=f;
 perform public.nest_storage_claim_v3(f,i);
 if not public.nest_storage_purge_allowed_v3(p) then raise exception 'Claim failed'; end if;
 perform set_config('request.jwt.claim.sub',other::text,true);
 if public.nest_storage_purge_allowed_v3(p) then raise exception 'Actor mismatch'; end if;
 perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 begin
 perform public.nest_storage_index_v3(f);
 raise exception 'Outsider read index';
 exception when insufficient_privilege then null; end;
 raise exception 'Rollback fixtures' using errcode='ZX123';
 exception when sqlstate 'ZX123' then null; end;
end $test$;
commit;
select 'NEST Storage v3 installed and authorization checks passed' as result;
