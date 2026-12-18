-- Family category layout: additive, no rewriting of existing list rows.
begin;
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
commit;
select 'NEST category layout schema installed' as result;
