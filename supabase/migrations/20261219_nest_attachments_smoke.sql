-- Rollback-only authorization smoke test. Does not create real Storage files.
-- Run after installing 20261219_nest_attachments_v1.sql.
begin;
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
rollback;
select 'NEST attachment authorization smoke test passed; synthetic data rolled back' as result;
