-- Additive native RPCs for the inspected schema; deploy once in SQL Editor.
-- CREATE (not OR REPLACE) fails atomically if these names/signatures already exist.
-- Existing nest_read/nest_write, tables, PWA, jobs and records are unchanged.
-- Pin family on each RPC, including concurrent membership changes.
BEGIN;

CREATE FUNCTION public.nest_native_scope()
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid;
BEGIN
  SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=auth.uid();
  IF f IS NULL THEN RAISE EXCEPTION 'Family membership required' USING ERRCODE='42501'; END IF;
  RETURN f;
END;
$$;

CREATE FUNCTION public.nest_native_read(p_family uuid)
RETURNS TABLE(id uuid, rev bigint, data jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid;
BEGIN
  SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=auth.uid() FOR SHARE;
  IF f IS NULL OR f IS DISTINCT FROM p_family THEN
    RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT r.id,r.rev,r.data FROM public.nest_read() r;
END;
$$;

CREATE FUNCTION public.nest_native_write(p_family uuid, p_id uuid, p_base bigint, p_data jsonb, p_nonce uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE f uuid;
BEGIN
  SELECT m.family_id INTO f FROM public.nest_members m WHERE m.user_id=auth.uid() FOR SHARE;
  IF f IS NULL OR f IS DISTINCT FROM p_family THEN
    RAISE EXCEPTION 'Family scope mismatch' USING ERRCODE='42501';
  END IF;
  RETURN public.nest_write(p_id,p_base,p_data,p_nonce);
END;
$$;

REVOKE ALL ON FUNCTION public.nest_native_scope() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_native_read(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.nest_native_write(uuid,uuid,bigint,jsonb,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.nest_native_scope() TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_native_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nest_native_write(uuid,uuid,bigint,jsonb,uuid) TO authenticated;

COMMIT;
