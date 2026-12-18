-- NEST existing-project expense migration. Run once. No existing rows deleted.
BEGIN;
DO $$
BEGIN
    IF pg_catalog.to_regclass('public.nest_members') IS NULL THEN
        RAISE EXCEPTION 'NEST membership table missing';
    END IF;
END;
$$;
CREATE FUNCTION public.nest_expense_test_marker_v1()
RETURNS text LANGUAGE sql STABLE SET search_path TO ''
AS $$ SELECT 'nest-expense-existing-v1'::text $$;
REVOKE ALL ON FUNCTION public.nest_expense_test_marker_v1() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.nest_expense_test_marker_v1() TO anon, authenticated;
CREATE FUNCTION public.nest_expense_test_scope_v1()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid;
BEGIN
    SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=auth.uid() FOR SHARE;
    IF f IS NULL THEN RAISE EXCEPTION 'Family membership required' USING ERRCODE='42501'; END IF;
    RETURN f;
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_test_scope_v1() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_expense_test_scope_v1() TO authenticated;

CREATE FUNCTION public.nest_expense_date_v1(v text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path TO ''
AS $$
BEGIN
    IF v IS NULL OR v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR left(v,4)='0000' THEN RETURN false; END IF;
    RETURN pg_catalog.to_char(v::date,'YYYY-MM-DD')=v;
EXCEPTION WHEN others THEN RETURN false;
END;
$$;
CREATE FUNCTION public.nest_expense_validate_v1(j jsonb)
RETURNS void LANGUAGE plpgsql SET search_path TO ''
AS $$
DECLARE item jsonb; amount numeric; ref text;
BEGIN
    IF j->>'coverageStart' IS NOT NULL AND NOT public.nest_expense_date_v1(j->>'coverageStart') THEN
        RAISE EXCEPTION 'Invalid coverage' USING ERRCODE='22023';
    END IF;
    FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'expenses') LOOP
        IF pg_catalog.jsonb_typeof(item) IS DISTINCT FROM 'object'
           OR NOT (item ?& ARRAY['id','day','minor','currency','category','owner','note','exceptional'])
           OR item->>'id' IS NULL OR NOT public.nest_expense_date_v1(item->>'day')
           OR pg_catalog.jsonb_typeof(item->'minor') IS DISTINCT FROM 'number'
           OR pg_catalog.jsonb_typeof(item->'category') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(item->>'category') NOT BETWEEN 1 AND 180
           OR pg_catalog.btrim(item->>'category')=''
           OR COALESCE(item->>'currency','') !~ '^[A-Z]{3}$'
           OR COALESCE(item->>'owner','') NOT IN ('a','d','g')
           OR COALESCE(item->>'payer','a') NOT IN ('a','d')
           OR pg_catalog.jsonb_typeof(item->'note') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(item->>'note')>3000
           OR pg_catalog.jsonb_typeof(item->'exceptional') IS DISTINCT FROM 'boolean'
        THEN RAISE EXCEPTION 'Invalid expense record' USING ERRCODE='22023'; END IF;
        PERFORM (item->>'id')::uuid;
        amount := (item->>'minor')::numeric;
        IF amount=0 OR amount<>pg_catalog.trunc(amount) OR pg_catalog.abs(amount)>9007199254740991
           OR ((amount<0) IS DISTINCT FROM (item->>'refundOf' IS NOT NULL))
           OR (item->>'recurringKey' IS NOT NULL AND amount<0)
        THEN RAISE EXCEPTION 'Invalid expense amount' USING ERRCODE='22023'; END IF;
        IF item->>'refundOf' IS NOT NULL THEN PERFORM (item->>'refundOf')::uuid; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v) GROUP BY (v->>'id')::uuid HAVING count(*)>1)
       OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v) WHERE v->>'recurringKey' IS NOT NULL GROUP BY v->>'recurringKey' HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate operation' USING ERRCODE='22023'; END IF;
    FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'rules') LOOP
        IF pg_catalog.jsonb_typeof(item) IS DISTINCT FROM 'object'
           OR item->>'id' IS NULL OR NOT public.nest_expense_date_v1(item->>'start')
           OR (item->>'end' IS NOT NULL AND (NOT public.nest_expense_date_v1(item->>'end') OR item->>'end'<item->>'start'))
           OR pg_catalog.jsonb_typeof(item->'title') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(pg_catalog.btrim(item->>'title')) NOT BETWEEN 1 AND 180
           OR COALESCE(item->>'cadence','') NOT IN ('days','months')
           OR COALESCE(item->>'booking','') NOT IN ('automatic','confirmation')
           OR pg_catalog.jsonb_typeof(item->'minor') IS DISTINCT FROM 'number'
           OR (item->>'minor')::numeric NOT BETWEEN 1 AND 9007199254740991
           OR (item->>'minor')::numeric<>pg_catalog.trunc((item->>'minor')::numeric)
           OR pg_catalog.jsonb_typeof(item->'interval') IS DISTINCT FROM 'number'
           OR (item->>'interval')::numeric NOT BETWEEN 1 AND (CASE WHEN item->>'cadence'='days' THEN 366 ELSE 120 END)
           OR (item->>'interval')::numeric<>pg_catalog.trunc((item->>'interval')::numeric)
           OR COALESCE(item->>'currency','') !~ '^[A-Z]{3}$'
           OR COALESCE(item->>'owner','') NOT IN ('a','d','g')
           OR COALESCE(item->>'payer','a') NOT IN ('a','d')
           OR pg_catalog.jsonb_typeof(item->'category') IS DISTINCT FROM 'string'
           OR pg_catalog.char_length(pg_catalog.btrim(item->>'category')) NOT BETWEEN 1 AND 180
        THEN RAISE EXCEPTION 'Invalid recurrence' USING ERRCODE='22023'; END IF;
        PERFORM (item->>'id')::uuid;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'rules') t(v) GROUP BY (v->>'id')::uuid HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate rule' USING ERRCODE='22023'; END IF;
    FOR ref IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'deleted') LOOP
        IF ref IS NULL OR NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v) WHERE (v->>'id')::uuid=ref::uuid)
        THEN RAISE EXCEPTION 'Unknown deleted record' USING ERRCODE='22023'; END IF;
    END LOOP;
    FOR ref IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'skipped') UNION ALL
               SELECT value->>'recurringKey' FROM pg_catalog.jsonb_array_elements(j->'expenses') WHERE value->>'recurringKey' IS NOT NULL LOOP
        IF ref IS NULL OR ref !~ '^[0-9a-f-]{36}:[0-9]{4}-[0-9]{2}-[0-9]{2}$'
           OR NOT public.nest_expense_date_v1(pg_catalog.split_part(ref,':',2))
           OR NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'rules') t(v) WHERE (v->>'id')::uuid=pg_catalog.split_part(ref,':',1)::uuid)
        THEN RAISE EXCEPTION 'Invalid occurrence reference' USING ERRCODE='22023'; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v) WHERE (j->'skipped') ? (v->>'recurringKey'))
    THEN RAISE EXCEPTION 'Booked and skipped occurrence' USING ERRCODE='22023'; END IF;
    IF EXISTS (
       WITH e AS (SELECT v,(v->>'id')::uuid id,(v->>'minor')::numeric n FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)),
            d AS (SELECT value::uuid id FROM pg_catalog.jsonb_array_elements_text(j->'deleted')),
            live AS (SELECT e.* FROM e WHERE NOT EXISTS (SELECT 1 FROM d WHERE d.id=e.id))
       SELECT 1 FROM live r LEFT JOIN live p ON p.id=(r.v->>'refundOf')::uuid
       WHERE r.n<0 AND (p.id IS NULL OR p.n<=0 OR r.v->>'day'<p.v->>'day'
          OR r.v->>'currency' IS DISTINCT FROM p.v->>'currency'
          OR r.v->>'category' IS DISTINCT FROM p.v->>'category'
          OR r.v->>'owner' IS DISTINCT FROM p.v->>'owner'
          OR r.v->'exceptional' IS DISTINCT FROM p.v->'exceptional')
    ) OR EXISTS (
       WITH e AS (SELECT v,(v->>'id')::uuid id,(v->>'minor')::numeric n FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v)),
            d AS (SELECT value::uuid id FROM pg_catalog.jsonb_array_elements_text(j->'deleted')),
            live AS (SELECT e.* FROM e WHERE NOT EXISTS (SELECT 1 FROM d WHERE d.id=e.id))
       SELECT 1 FROM live r JOIN live p ON p.id=(r.v->>'refundOf')::uuid WHERE r.n<0
       GROUP BY p.id,p.n HAVING sum(-r.n)>p.n
    ) THEN RAISE EXCEPTION 'Invalid refund' USING ERRCODE='22023'; END IF;
    FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'budgets') LOOP
        IF pg_catalog.jsonb_typeof(item) IS DISTINCT FROM 'object'
           OR COALESCE(item->>'currency','') !~ '^[A-Z]{3}$'
           OR (item->>'month' IS NOT NULL AND NOT public.nest_expense_date_v1((item->>'month')||'-01'))
           OR (item->>'effectiveFrom' IS NOT NULL AND (item->>'month' IS NOT NULL OR NOT public.nest_expense_date_v1((item->>'effectiveFrom')||'-01')))
           OR (item->>'limit' IS NOT NULL AND (pg_catalog.jsonb_typeof(item->'limit') IS DISTINCT FROM 'number'
              OR (item->>'limit')::numeric NOT BETWEEN 1 AND 9007199254740991
              OR (item->>'limit')::numeric<>pg_catalog.trunc((item->>'limit')::numeric)))
        THEN RAISE EXCEPTION 'Invalid budget' USING ERRCODE='22023'; END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'budgets') t(v) GROUP BY v->>'currency',v->>'month',v->>'effectiveFrom' HAVING count(*)>1)
    THEN RAISE EXCEPTION 'Duplicate budget' USING ERRCODE='22023'; END IF;
    IF j->>'favoriteIDs' IS NOT NULL THEN
        IF pg_catalog.jsonb_typeof(j->'favoriteIDs') IS DISTINCT FROM 'array' OR pg_catalog.jsonb_array_length(j->'favoriteIDs')>100
        THEN RAISE EXCEPTION 'Invalid favorites' USING ERRCODE='22023'; END IF;
        FOR ref IN SELECT value FROM pg_catalog.jsonb_array_elements_text(j->'favoriteIDs') LOOP
            IF ref IS NULL OR NOT EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'expenses') t(v) WHERE (v->>'id')::uuid=ref::uuid AND (v->>'minor')::numeric>0)
            THEN RAISE EXCEPTION 'Invalid favorite ID' USING ERRCODE='22023'; END IF;
        END LOOP;
    END IF;
    IF j->>'categoryOverrides' IS NOT NULL THEN
        IF pg_catalog.jsonb_typeof(j->'categoryOverrides') IS DISTINCT FROM 'array' OR pg_catalog.jsonb_array_length(j->'categoryOverrides')>250
        THEN RAISE EXCEPTION 'Invalid categories' USING ERRCODE='22023'; END IF;
        FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(j->'categoryOverrides') LOOP
            IF pg_catalog.jsonb_typeof(item->'id') IS DISTINCT FROM 'string'
               OR pg_catalog.char_length(item->>'id') NOT BETWEEN 1 AND 180
               OR pg_catalog.jsonb_typeof(item->'name') IS DISTINCT FROM 'string'
               OR pg_catalog.char_length(item->>'name') NOT BETWEEN 1 AND 60
               OR item->>'name'<>pg_catalog.btrim(item->>'name') OR item->>'name' ~ '[[:cntrl:]]'
               OR pg_catalog.jsonb_typeof(item->'archived') IS DISTINCT FROM 'boolean'
            THEN RAISE EXCEPTION 'Invalid category' USING ERRCODE='22023'; END IF;
        END LOOP;
        IF EXISTS (SELECT 1 FROM pg_catalog.jsonb_array_elements(j->'categoryOverrides') t(v) GROUP BY v->>'id' HAVING count(*)>1)
        THEN RAISE EXCEPTION 'Duplicate category' USING ERRCODE='22023'; END IF;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.nest_expense_date_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.nest_expense_validate_v1(jsonb) FROM PUBLIC, anon, authenticated;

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
    SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=auth.uid() FOR SHARE;
    IF f IS NULL OR f IS DISTINCT FROM p_family THEN
        RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO s FROM public.nest_expense_state_v1 WHERE family_id=f;
    RETURN pg_catalog.jsonb_build_object('family',f,'revision',COALESCE(s.revision,0),
        'ledger',COALESCE(s.ledger,'{"version":1,"expenses":[],"rules":[],"skipped":[],"deleted":[],"budgets":[]}'::jsonb));
END;
$$;

CREATE FUNCTION public.nest_expense_write_v1(p_family uuid,p_base bigint,p_nonce uuid,p_ledger jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid; u uuid; s public.nest_expense_state_v1%ROWTYPE;
    prior public.nest_expense_receipt_v1%ROWTYPE; h bytea; v bigint;
BEGIN
    u := auth.uid();
    SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=u FOR SHARE;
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
    PERFORM public.nest_expense_validate_v1(p_ledger);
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
