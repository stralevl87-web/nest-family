-- Read-only: identify exact task, receipt, reminder and expense tables before clearing test data.
SELECT table_name, string_agg(column_name || ':' || data_type, ', ' ORDER BY ordinal_position) AS columns
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name LIKE 'nest%'
GROUP BY table_name
ORDER BY table_name;

SELECT pg_get_functiondef('public.nest_read()'::regprocedure) AS read_contract;
