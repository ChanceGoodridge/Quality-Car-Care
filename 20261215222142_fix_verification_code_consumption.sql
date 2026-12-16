/*
# Fix: verification code consumed before name collection

1. Problem
`verify_customer_code` marked the 6-digit code as used BEFORE checking whether
the customer record exists. For a brand-new phone number the function returned
`needs_name`, the UI collected the name and called the function again — but the
code was already consumed, so the second call always failed. The new-customer
flow could never complete.

2. Fix
Reordered the logic: find the unused, unexpired code first, then check whether
a customer exists. If the caller still needs to provide a name, return
`needs_name` WITHOUT consuming the code. The code is only marked used when
verification fully succeeds.

No data changes; the function is replaced in place.
*/

CREATE OR REPLACE FUNCTION public.verify_customer_code(
  p_phone text,
  p_code text,
  p_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_norm text := public.normalize_phone(p_phone);
  v_ver public.customer_verifications;
  v_customer public.customers;
  v_vehicles jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_ver FROM public.customer_verifications
    WHERE phone_lookup = v_norm AND used_at IS NULL
    ORDER BY created_at DESC LIMIT 1;

  IF NOT FOUND OR v_ver.code <> p_code OR v_ver.expires_at < now() THEN
    RETURN json_build_object('error', 'That code is not valid. Please request a new one.');
  END IF;

  SELECT * INTO v_customer FROM public.customers WHERE phone_lookup = v_norm;
  IF NOT FOUND THEN
    -- Do NOT consume the code yet; the caller must send the name first.
    IF p_name IS NULL OR length(trim(p_name)) < 2 THEN
      RETURN json_build_object('needs_name', true);
    END IF;
    INSERT INTO public.customers (full_name, phone, phone_lookup)
    VALUES (trim(p_name), p_phone, v_norm)
    RETURNING * INTO v_customer;
  ELSIF p_name IS NOT NULL AND length(trim(p_name)) >= 2 AND trim(p_name) <> v_customer.full_name THEN
    UPDATE public.customers SET full_name = trim(p_name) WHERE id = v_customer.id
    RETURNING * INTO v_customer;
  END IF;

  UPDATE public.customer_verifications SET used_at = now() WHERE id = v_ver.id;

  SELECT COALESCE(json_agg(to_jsonb(v)), '[]') INTO v_vehicles
  FROM public.vehicles v WHERE v.customer_id = v_customer.id;

  RETURN json_build_object('token', v_ver.token, 'customer', to_jsonb(v_customer), 'vehicles', v_vehicles);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.verify_customer_code(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_customer_code(text, text, text) TO anon, authenticated;