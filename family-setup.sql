-- Replace the two placeholder emails with the actual emails of the two confirmed users.
-- Run once after supabase.sql. Safe to rerun for the same pair.
do $$
declare a uuid; d uuid; f uuid; df uuid;
begin
 select id into a from auth.users where lower(email)=lower('alexey@example.com');
 select id into d from auth.users where lower(email)=lower('diana@example.com');
 if a is null or d is null or a=d then raise exception 'Create two different confirmed users first and replace the example emails'; end if;
 select family_id into f from public.nest_members where user_id=a;
 select family_id into df from public.nest_members where user_id=d;
 if f is not null and df is not null and f<>df then raise exception 'Users belong to different families'; end if;
 f:=coalesce(f,df);
 if f is null then insert into public.nest_families(name) values('NEST') returning id into f; end if;
 insert into public.nest_members(user_id,family_id) values(a,f),(d,f) on conflict(user_id) do nothing;
end $$;
