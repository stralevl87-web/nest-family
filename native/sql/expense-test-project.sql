-- ISOLATED TEST PROJECT ONLY. Never execute on the current NEST project.
-- Review and test before production. Uses separate membership and storage.
BEGIN;
-- Fail closed if a real NEST family schema is present.
DO $
BEGIN
  IF pg_catalog.to_regclass('public.nest_members') IS NOT NULL
     OR pg_catalog.to_regclass('public.nest_items') IS NOT NULL THEN
    RAISE EXCEPTION 'Use a NEW isolated test Supabase project, not the existing NEST project';
  END IF;
END;
$;
CREATE TABLE public.nest_expense_test_members_v1 (
    user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    family_id uuid NOT NULL
);
ALTER TABLE public.nest_expense_test_members_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.nest_expense_test_members_v1 FROM PUBLIC, anon, authenticated;
CREATE FUNCTION public.nest_expense_test_marker_v1()
RETURNS text LANGUAGE sql STABLE SET search_path TO ''
AS $ SELECT 'nest-expense-isolated-test-v1'::text $;
REVOKE ALL ON FUNCTION public.nest_expense_test_marker_v1() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.nest_expense_test_marker_v1() TO anon, authenticated;
CREATE FUNCTION public.nest_expense_test_scope_v1()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $
DECLARE f uuid;
BEGIN
 SELECT family_id INTO f FROM public.nest_expense_test_members_v1 WHERE user_id=auth.uid() FOR SHARE;
 IF f IS NULL THEN RAISE EXCEPTION 'Test membership required' USING ERRCODE='42501'; END IF;
 RETURN f;
END;
$;
REVOKE ALL ON FUNCTION public.nest_expense_test_scope_v1() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_test_scope_v1() TO authenticated;
CREATE TABLE public.nest_expense_state_v1 (
    family_id uuid PRIMARY KEY,
    revision bigint NOT NULL CHECK (revision > 0 AND revision < 9007199254740991),
    ledger jsonb NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.nest_expense_receipt_v1 (
    family_id uuid NOT NULL,
    user_id uuid NOT NULL,
    nonce uuid NOT NULL,
    base bigint NOT NULL,
    payload_hash bytea NOT NULL,
    revision bigint NOT NULL,
    PRIMARY KEY (family_id,user_id,nonce)
);
ALTER TABLE public.nest_expense_state_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.nest_expense_receipt_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.nest_expense_state_v1, public.nest_expense_receipt_v1 FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.nest_expense_read_v1(p_family uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; s public.nest_expense_state_v1%ROWTYPE;
BEGIN
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=auth.uid() FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    RETURN pg_catalog.jsonb_build_object('family',f,'revision',COALESCE(s.revision,0),
        'ledger',COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb));
END;
$$;


-- Strict input checks for the isolated test contract. All invalid input is
-- rejected before snapshot or receipt creation. No caller-supplied identities.
CREATE FUNCTION public.nest_expense_test_date_v1(v text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path TO ''
AS $
BEGIN
    IF v IS NULL OR v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    PERFORM public.nest_expense_test_validate_v1(p_ledger);
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;
 OR left(v,4)='0000' THEN RETURN false; END IF;
    RETURN pg_catalog.to_char(v::date,'YYYY-MM-DD')=v;
EXCEPTION WHEN others THEN RETURN false;
END;
$;
CREATE FUNCTION public.nest_expense_test_validate_v1(j jsonb)
RETURNS void LANGUAGE plpgsql SET search_path TO ''
AS $
#variable_conflict use_column
DECLARE x jsonb; n numeric; v text; ids uuid[]; refs uuid[];
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_object_keys(j) AS t(key)
               WHERE key NOT IN ('version','expenses','rules','skipped','deleted','budgets','coverageStart','favoriteIDs','categoryOverrides'))
       OR (j ? 'coverageStart' AND j->'coverageStart' <> 'null'::jsonb
           AND NOT public.nest_expense_test_date_v1(j->>'coverageStart'))
    THEN RAISE EXCEPTION 'Invalid ledger fields' USING ERRCODE='22023'; END IF;
    FOR x IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'expenses') LOOP
        IF pg_catalog.jsonb_typeof(x) IS DISTINCT FROM 'object'
           OR NOT (x ?& ARRAY['id','day','minor','currency','category','owner','note','exceptional'])
           OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_object_keys(x) AS t(key)
                      WHERE key NOT IN ('id','day','minor','currency','category','owner','payer','note','exceptional','recurringKey','refundOf'))
           OR NOT public.nest_expense_test_date_v1(x->>'day')
           OR pg_catalog.jsonb_typeof(x->'minor') IS DISTINCT FROM 'number'
           OR pg_catalog.jsonb_typeof(x->'exceptional') IS DISTINCT FROM 'boolean'
           OR pg_catalog.jsonb_typeof(x->'note') IS DISTINCT FROM 'string'
           OR pg_catalog.jsonb_typeof(x->'category') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(x->>'note')>3000 OR pg_catalog.char_length(x->>'category') NOT BETWEEN 1 AND 180
           OR pg_catalog.btrim(x->>'category')=''
           OR COALESCE(x->>'currency','') !~ '^[A-Z]{3}(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;

           OR COALESCE(x->>'owner','') NOT IN ('a','d','g')
           OR COALESCE(x->>'payer','a') NOT IN ('a','d')
           OR x->>'id' IS NULL THEN RAISE EXCEPTION 'Invalid expense record' USING ERRCODE='22023'; END IF;
        PERFORM (x->>'id')::uuid;
        n := (x->>'minor')::numeric;
        IF n=0 OR n<>pg_catalog.trunc(n) OR pg_catalog.abs(n)>9007199254740991
           OR ((n<0) IS DISTINCT FROM (x->>'refundOf' IS NOT NULL))
           OR (x->>'recurringKey' IS NOT NULL AND n<0)
        THEN RAISE EXCEPTION 'Invalid expense amount' USING ERRCODE='22023'; END IF;
        IF x->>'refundOf' IS NOT NULL THEN PERFORM (x->>'refundOf')::uuid; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)
               GROUP BY (v->>'id')::uuid HAVING count(*)>1)
       OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)
                  WHERE v->>'recurringKey' IS NOT NULL GROUP BY v->>'recurringKey' HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate expense or occurrence' USING ERRCODE='22023'; END IF;
    FOR x IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'rules') LOOP
        IF pg_catalog.jsonb_typeof(x) IS DISTINCT FROM 'object'
           OR NOT (x ?& ARRAY['id','title','start','cadence','interval','minor','currency','category','owner','booking'])
           OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_object_keys(x) AS t(key)
                      WHERE key NOT IN ('id','title','start','end','cadence','interval','minor','currency','category','owner','payer','booking'))
           OR x->>'id' IS NULL OR pg_catalog.jsonb_typeof(x->'title') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(pg_catalog.btrim(x->>'title')) NOT BETWEEN 1 AND 180
           OR NOT public.nest_expense_test_date_v1(x->>'start')
           OR (x->>'end' IS NOT NULL AND (NOT public.nest_expense_test_date_v1(x->>'end') OR x->>'end'<x->>'start'))
           OR COALESCE(x->>'cadence','') NOT IN ('days','months')
           OR COALESCE(x->>'booking','') NOT IN ('automatic','confirmation')
           OR pg_catalog.jsonb_typeof(x->'minor') IS DISTINCT FROM 'number'
           OR pg_catalog.jsonb_typeof(x->'interval') IS DISTINCT FROM 'number'
           OR (x->>'minor')::numeric NOT BETWEEN 1 AND 9007199254740991
           OR (x->>'minor')::numeric <> pg_catalog.trunc((x->>'minor')::numeric)
           OR (x->>'interval')::numeric NOT BETWEEN 1 AND CASE WHEN x->>'cadence'='days' THEN 366 ELSE 120 END
           OR (x->>'interval')::numeric <> pg_catalog.trunc((x->>'interval')::numeric)
           OR COALESCE(x->>'currency','') !~ '^[A-Z]{3}(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;

           OR COALESCE(x->>'owner','') NOT IN ('a','d','g')
           OR COALESCE(x->>'payer','a') NOT IN ('a','d')
           OR pg_catalog.jsonb_typeof(x->'category') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(pg_catalog.btrim(x->>'category')) NOT BETWEEN 1 AND 180
        THEN RAISE EXCEPTION 'Invalid recurrence rule' USING ERRCODE='22023'; END IF;
        PERFORM (x->>'id')::uuid;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'rules') t(v)
               GROUP BY (v->>'id')::uuid HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate rule' USING ERRCODE='22023'; END IF;
    -- Validate references without rewriting IDs or amounts.
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements_text(j->'deleted') t(v) GROUP BY v::uuid HAVING count(*)>1)
       OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements_text(j->'skipped') t(v) GROUP BY v HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate state reference' USING ERRCODE='22023'; END IF;
    SELECT COALESCE(array_agg((v->>'id')::uuid),ARRAY[]::uuid[]) INTO ids FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v);
    SELECT COALESCE(array_agg((v->>'id')::uuid),ARRAY[]::uuid[]) INTO refs FROM pg_catalog.jsonb_array_elements(j->'rules') t(v);
    FOR v IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'deleted') LOOP
        IF v IS NULL OR NOT (v::uuid=ANY(ids)) THEN RAISE EXCEPTION 'Unknown deleted ID' USING ERRCODE='22023'; END IF;
    END LOOP;
    FOR v IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'skipped') UNION ALL
             SELECT value->>'recurringKey' FROM pg_catalog.jsonb_array_elements(j->'expenses') WHERE value->>'recurringKey' IS NOT NULL LOOP
        IF v IS NULL OR v !~ '^[0-9a-f-]{36}:[0-9]{4}-[0-9]{2}-[0-9]{2}(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;

           OR NOT public.nest_expense_test_date_v1(pg_catalog.split_part(v,':',2))
           OR NOT (pg_catalog.split_part(v,':',1)::uuid=ANY(refs))
        THEN RAISE EXCEPTION 'Invalid occurrence reference' USING ERRCODE='22023'; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)
               WHERE (j->'skipped') ? (v->>'recurringKey'))
    THEN RAISE EXCEPTION 'Booked and skipped occurrence' USING ERRCODE='22023'; END IF;
    -- Active refund checks: source must be active, same currency/category/owner,
    -- date not earlier than purchase, cumulative refund not above purchase.
    IF EXISTS (
      WITH e AS (SELECT v, (v->>'id')::uuid id, (v->>'minor')::numeric amount
                 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)),
           d AS (SELECT value::uuid id FROM pg_catalog.jsonb_array_elements_text(j->'deleted')),
           active AS (SELECT e.* FROM e WHERE NOT EXISTS (SELECT 1 FROM d WHERE d.id=e.id))
      SELECT 1 FROM active r LEFT JOIN active p ON p.id=(r.v->>'refundOf')::uuid
      WHERE r.amount<0 AND (p.id IS NULL OR p.amount<=0 OR r.v->>'day'<p.v->>'day'
          OR r.v->>'currency' IS DISTINCT FROM p.v->>'currency'
          OR r.v->>'category' IS DISTINCT FROM p.v->>'category'
          OR r.v->>'owner' IS DISTINCT FROM p.v->>'owner'
          OR r.v->'exceptional' IS DISTINCT FROM p.v->'exceptional')
    ) OR EXISTS (
      WITH e AS (SELECT v,(v->>'id')::uuid id,(v->>'minor')::numeric amount FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)),
           d AS (SELECT value::uuid id FROM pg_catalog.jsonb_array_elements_text(j->'deleted')),
           active AS (SELECT e.* FROM e WHERE NOT EXISTS (SELECT 1 FROM d WHERE d.id=e.id))
      SELECT 1 FROM active r JOIN active p ON p.id=(r.v->>'refundOf')::uuid
      WHERE r.amount<0 GROUP BY p.id,p.amount HAVING sum(-r.amount)>p.amount
    ) THEN RAISE EXCEPTION 'Invalid refund linkage or total' USING ERRCODE='22023'; END IF;
    FOR x IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'budgets') LOOP
        IF pg_catalog.jsonb_typeof(x) IS DISTINCT FROM 'object'
           OR COALESCE(x->>'currency','') !~ '^[A-Z]{3}(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;

           OR (x->>'month' IS NOT NULL AND NOT public.nest_expense_test_date_v1((x->>'month')||'-01'))
           OR (x->>'effectiveFrom' IS NOT NULL AND (x->>'month' IS NOT NULL OR NOT public.nest_expense_test_date_v1((x->>'effectiveFrom')||'-01')))
           OR (x->>'limit' IS NOT NULL AND (pg_catalog.jsonb_typeof(x->'limit') IS DISTINCT FROM 'number'
                  OR (x->>'limit')::numeric NOT BETWEEN 1 AND 9007199254740991
                  OR (x->>'limit')::numeric <> pg_catalog.trunc((x->>'limit')::numeric)))
        THEN RAISE EXCEPTION 'Invalid budget' USING ERRCODE='22023'; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'budgets') t(v)
               GROUP BY v->>'currency',v->>'month',v->>'effectiveFrom' HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate budget' USING ERRCODE='22023'; END IF;
    IF j ? 'favoriteIDs' AND j->'favoriteIDs' <> 'null'::jsonb THEN
        IF pg_catalog.jsonb_typeof(j->'favoriteIDs') IS DISTINCT FROM 'array' OR pg_catalog.jsonb_array_length(j->'favoriteIDs')>100
        THEN RAISE EXCEPTION 'Invalid favorites' USING ERRCODE='22023'; END IF;
        FOR v IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'favoriteIDs') LOOP
            IF v IS NULL OR NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(x)
                 WHERE (x->>'id')::uuid=v::uuid AND (x->>'minor')::numeric>0)
            THEN RAISE EXCEPTION 'Invalid favorite reference' USING ERRCODE='22023'; END IF;
        END LOOP;
    END IF;
    IF j ? 'categoryOverrides' AND j->'categoryOverrides' <> 'null'::jsonb THEN
        IF pg_catalog.jsonb_typeof(j->'categoryOverrides') IS DISTINCT FROM 'array' OR pg_catalog.jsonb_array_length(j->'categoryOverrides')>250
        THEN RAISE EXCEPTION 'Invalid categories' USING ERRCODE='22023'; END IF;
        FOR x IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'categoryOverrides') LOOP
            IF pg_catalog.jsonb_typeof(x->'id') IS DISTINCT FROM 'string'
               OR pg_catalog.char_length(x->>'id') NOT BETWEEN 1 AND 180
               OR pg_catalog.jsonb_typeof(x->'name') IS DISTINCT FROM 'string'
               OR pg_catalog.char_length(x->>'name') NOT BETWEEN 1 AND 60
               OR x->>'name'<>pg_catalog.btrim(x->>'name') OR x->>'name' ~ '[[:cntrl:]]'
               OR pg_catalog.jsonb_typeof(x->'archived') IS DISTINCT FROM 'boolean'
            THEN RAISE EXCEPTION 'Invalid category' USING ERRCODE='22023'; END IF;
        END LOOP;
        IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'categoryOverrides') t(v)
                   GROUP BY v->>'id' HAVING count(*)>1)
        THEN RAISE EXCEPTION 'Duplicate category' USING ERRCODE='22023'; END IF;
    END IF;
END;
$;
REVOKE ALL ON FUNCTION public.nest_expense_test_date_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.nest_expense_test_validate_v1(jsonb) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.nest_expense_write_v1(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_expense_test_members_v1 m WHERE m.user_id=u FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    IF p_base IS NULL OR p_base < 0 OR p_base >= 9007199254740990 OR p_nonce IS NULL OR p_ledger IS NULL
       OR pg_catalog.octet_length(p_ledger::text) > 32000000
       OR pg_catalog.jsonb_typeof(p_ledger) IS DISTINCT FROM 'object'
       OR p_ledger->'version' IS DISTINCT FROM '1'::jsonb THEN
        RAISE EXCEPTION 'Invalid expense envelope' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_typeof(p_ledger->'expenses') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'rules') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'skipped') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'deleted') IS DISTINCT FROM 'array'
       OR pg_catalog.jsonb_typeof(p_ledger->'budgets') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid expense ledger' USING ERRCODE='22023';
    END IF;
    IF pg_catalog.jsonb_array_length(p_ledger->'expenses')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'rules')>500
       OR pg_catalog.jsonb_array_length(p_ledger->'skipped')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'deleted')>100000
       OR pg_catalog.jsonb_array_length(p_ledger->'budgets')>2000 THEN
        RAISE EXCEPTION 'Expense ledger limit' USING ERRCODE='22023';
    END IF;
    -- Serialize first creation and every write for this family, including
    -- two simultaneous writers at revision zero. Hash collisions serialize
    -- unrelated families but cannot grant access to another family.
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(f::text, 74192));
    h := pg_catalog.sha256(pg_catalog.convert_to(p_ledger::text,'UTF8'));
    SELECT * INTO prior FROM public.nest_expense_receipt_v1 WHERE family_id=f AND user_id=u AND nonce=p_nonce;
    IF FOUND THEN
        IF prior.base IS DISTINCT FROM p_base OR prior.payload_hash IS DISTINCT FROM h THEN
            RAISE EXCEPTION 'Nonce payload mismatch' USING ERRCODE='22023';
        END IF;
        RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',prior.revision);
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    v := COALESCE(s.revision,0);
    IF v <> p_base THEN
        RETURN pg_catalog.jsonb_build_object('conflict',true,'snapshot',
            pg_catalog.jsonb_build_object('family',f,'revision',v,'ledger',
                COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb)));
    END IF;
    INSERT INTO public.nest_expense_state_v1(family_id,revision,ledger)
        VALUES(f,v+1,p_ledger)
        ON CONFLICT(family_id) DO UPDATE SET revision=EXCLUDED.revision,ledger=EXCLUDED.ledger,updated_at=pg_catalog.now();
    INSERT INTO public.nest_expense_receipt_v1(family_id,user_id,nonce,base,payload_hash,revision)
        VALUES(f,u,p_nonce,p_base,h,v+1);
    RETURN pg_catalog.jsonb_build_object('conflict',false,'revision',v+1);
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_read_v1(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_read_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_expense_write_v1(uuid,bigint,uuid,jsonb) TO authenticated;
COMMIT;
