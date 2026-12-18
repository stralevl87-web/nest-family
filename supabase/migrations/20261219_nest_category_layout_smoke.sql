-- Rollback-only shared category authorization and revision smoke test.
begin;
do $test$
declare f uuid; a uuid; d uuid; stranger uuid:=gen_random_uuid(); layout jsonb; updated jsonb;
begin
 select m.family_id,m.user_id,n.user_id into f,a,d
 from public.nest_members m join public.nest_members n on n.family_id=m.family_id and n.user_id<>m.user_id limit 1;
 if f is null then raise exception 'Two family members required'; end if;
 -- Test an isolated layout within the transaction, preserving original rows.
 delete from public.nest_category_layout_v1 where family_id=f and space='e';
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
rollback;
select 'NEST category layout smoke test passed; changes rolled back' as result;
