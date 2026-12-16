-- NEST v1.0 RC1: read-only deployment audit.
-- Run in the NEST Supabase SQL Editor, never in TURTLE.
-- Does not return family records, account emails, keys or notification contents.
begin read only;
select n.nspname as schema_name,c.relname as table_name,c.relrowsecurity as rls_enabled,
 has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') as anon_any_data_access,
 has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') as authenticated_any_data_access
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relkind in ('r','p') and c.relname like 'nest_%' order by c.relname;
select p.proname as function_name,pg_get_function_identity_arguments(p.oid) as arguments,
 p.prosecdef as security_definer,p.proconfig as configuration,
 has_function_privilege('anon',p.oid,'EXECUTE') as anon_execute,
 has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname like 'nest_%' order by p.proname;
select tablename,policyname,cmd,roles from pg_policies where schemaname='public' and tablename like 'nest_%' order by tablename,policyname;
rollback;
-- Review: core nest_families, nest_members, nest_items should have RLS enabled
-- and no direct data access for anon/authenticated in the original RPC design.
-- nest_read and nest_write should reject anon and allow authenticated.
-- Other RPC privileges require review according to their purpose.
-- Metadata alone does not prove isolation; separately test with authorized test accounts.
