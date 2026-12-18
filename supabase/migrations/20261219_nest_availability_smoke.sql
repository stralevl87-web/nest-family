-- Run after migration, in Supabase SQL editor as database administrator.
-- All synthetic changes roll back; no existing schedule is changed.
begin;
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
rollback;
select 'NEST availability smoke test passed; synthetic data rolled back' as result;
