-- NEST v0.1: execute in a NEW Supabase project, never in the TURTLE database.
-- Create both users in Authentication > Users first (email confirmed).
begin;
create table if not exists public.nest_families (id uuid primary key default gen_random_uuid(), name text not null);
create table if not exists public.nest_members (user_id uuid primary key references auth.users(id) on delete cascade, family_id uuid not null references public.nest_families(id) on delete cascade);
create table if not exists public.nest_items (family_id uuid not null references public.nest_families(id) on delete cascade, id uuid not null, rev bigint not null check (rev>0), data jsonb not null, nonce uuid not null, primary key(family_id,id));
alter table public.nest_families enable row level security;
alter table public.nest_members enable row level security;
alter table public.nest_items enable row level security;
revoke all on public.nest_families,public.nest_members,public.nest_items from anon,authenticated;
create or replace function public.nest_read() returns table(id uuid,rev bigint,data jsonb)
language plpgsql security definer set search_path='' as $$
declare f uuid;
begin
 select m.family_id into f from public.nest_members m where m.user_id=auth.uid();
 if f is null then raise exception 'Family membership required' using errcode='42501'; end if;
 return query select i.id,i.rev,i.data from public.nest_items i where i.family_id=f;
end; $$;
create or replace function public.nest_write(p_id uuid,p_base bigint,p_data jsonb,p_nonce uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare f uuid; old public.nest_items%rowtype; new_rev bigint;
begin
 select m.family_id into f from public.nest_members m where m.user_id=auth.uid();
 if f is null then raise exception 'Family membership required' using errcode='42501'; end if;
 if p_id is null or p_nonce is null or p_base is null or p_base<0 or p_data is null or jsonb_typeof(p_data)<>'object' or length(p_data::text)>24000 or (p_data->>'id') is distinct from p_id::text or coalesce(p_data->>'type','') not in ('task','event','list','entry') or coalesce(length(trim(p_data->>'title')),0) not between 1 and 180 then raise exception 'Invalid item'; end if;
 -- Serialize writes to a given record, including first creation.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text||':'||p_id::text,0));
 select * into old from public.nest_items i where i.family_id=f and i.id=p_id;
 if found and old.nonce=p_nonce then return jsonb_build_object('conflict',false,'rev',old.rev); end if;
 if coalesce(old.rev,0)<>p_base then return jsonb_build_object('conflict',true,'rev',coalesce(old.rev,0),'item',old.data); end if;
 new_rev:=p_base+1;
 insert into public.nest_items(family_id,id,rev,data,nonce) values(f,p_id,new_rev,p_data,p_nonce)
 on conflict(family_id,id) do update set rev=excluded.rev,data=excluded.data,nonce=excluded.nonce;
 return jsonb_build_object('conflict',false,'rev',new_rev);
end; $$;
revoke all on function public.nest_read() from public,anon;
revoke all on function public.nest_write(uuid,bigint,jsonb,uuid) from public,anon;
grant execute on function public.nest_read() to authenticated;
grant execute on function public.nest_write(uuid,bigint,jsonb,uuid) to authenticated;
commit;
