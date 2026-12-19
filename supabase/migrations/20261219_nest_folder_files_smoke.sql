-- Rollback-only test for the new typed file card parent.
begin;
do $test$
declare f uuid; a uuid; d uuid; stranger uuid:=gen_random_uuid();
 card uuid:=gen_random_uuid(); ordinary uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); p text;
begin
 select m.family_id,m.user_id,n.user_id into f,a,d
 from public.nest_members m join public.nest_members n on n.family_id=m.family_id and n.user_id<>m.user_id limit 1;
 if f is null then raise exception 'Two family members required'; end if;
 if not exists(select 1 from storage.buckets where id='nest-family-files-v1' and not public)
 or has_function_privilege('anon','public.nest_attachment_reserve_v1(uuid,uuid,uuid,text,text,integer)','EXECUTE')
 then raise exception 'Unexpected attachment access'; end if;
 insert into public.nest_items(family_id,id,rev,data,nonce) values
 (f,card,1,jsonb_build_object('id',card,'type','list','title','SYNTHETIC FILES','nestSpace',jsonb_build_object('space','v','category','school'),'nestContent',jsonb_build_object('kind','files')),gen_random_uuid()),
 (f,ordinary,1,jsonb_build_object('id',ordinary,'type','list','title','SYNTHETIC LIST'),gen_random_uuid());
 perform set_config('request.jwt.claim.sub',a::text,true);
 p:=public.nest_attachment_reserve_v1(f,card,i,'synthetic.pdf','application/pdf',100);
 if p is distinct from f::text||'/'||card::text||'/'||i::text||'.pdf'
 or not public.nest_attachment_object_allowed_v1(p,true)
 then raise exception 'File card reservation failed'; end if;
 if public.nest_attachment_entry_allowed_v1(f,ordinary) then raise exception 'Ordinary list widened'; end if;
 perform set_config('request.jwt.claim.sub',d::text,true);
 if not public.nest_attachment_object_allowed_v1(p,false)
 or public.nest_attachment_object_allowed_v1(p,true) then raise exception 'Second parent access mismatch'; end if;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 if public.nest_attachment_object_allowed_v1(p,false)
 or public.nest_attachment_object_allowed_v1(p,true) then raise exception 'Outsider allowed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 update public.nest_items set data=data||'{"deleted":true}'::jsonb where family_id=f and id=card;
 if public.nest_attachment_object_allowed_v1(p,false) then raise exception 'Deleted card exposed attachment'; end if;
end $test$;
rollback;
select 'NEST folder file authorization smoke test passed; synthetic data rolled back' as result;
