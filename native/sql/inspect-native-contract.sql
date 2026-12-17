-- Read-only contract inspection. Run in Supabase SQL Editor.
-- No changes to functions, tables, permissions or family data.
BEGIN TRANSACTION READ ONLY;

SELECT jsonb_build_object(
  'functions', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'schema', n.nspname, 'name', p.proname,
      'arguments', pg_get_function_identity_arguments(p.oid),
      'returns', pg_get_function_result(p.oid),
      'security_definer', p.prosecdef,
      'configuration', p.proconfig,
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'definition', pg_get_functiondef(p.oid)
    ) ORDER BY n.nspname,p.proname,p.oid)
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname IN ('nest_read','nest_write')
      AND p.prokind='f'
  ), '[]'::jsonb),
  'table_metadata', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'table', c.relname, 'rls', c.relrowsecurity, 'force_rls', c.relforcerowsecurity
    ) ORDER BY c.relname)
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relkind IN ('r','p') AND c.relname LIKE 'nest%'
  ), '[]'::jsonb),
  'policies', coalesce((
    SELECT jsonb_agg(to_jsonb(p) ORDER BY p.tablename,p.policyname)
    FROM pg_policies p WHERE p.schemaname='public' AND p.tablename LIKE 'nest%'
  ), '[]'::jsonb),
  'constraints', coalesce((
    SELECT jsonb_agg(jsonb_build_object('table', c.relname, 'name', k.conname,
      'definition', pg_get_constraintdef(k.oid)) ORDER BY c.relname,k.conname)
    FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname LIKE 'nest%'
  ), '[]'::jsonb)
) AS native_contract;

ROLLBACK;
