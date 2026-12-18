-- REVIEW ONLY. Do not run on production until isolated database acceptance.
-- Independent family expense snapshot contract; no existing task/PWA writes.
-- Server enforces scope, CAS, payload shape/size and nonce identity.
-- Full domain validation (refunds, recurrence, etc.) remains client-side;
-- must be hardened/tested against untrusted clients before production use.
BEGIN;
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
