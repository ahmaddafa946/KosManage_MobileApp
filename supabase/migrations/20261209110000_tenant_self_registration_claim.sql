-- Tenant self-registration and secure account-to-tenant linking.
-- Web registration may create a restrictive Tenant profile, but a login cannot
-- access tenant records until the verified email is matched to exactly one
-- active tenant record and linked by the server-only Edge Function.

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text;
BEGIN
  -- User metadata may select only the restrictive Tenant experience.
  -- Owner remains the default; client input never supplies public.profiles.role.
  v_role := CASE
    WHEN lower(coalesce(new.raw_user_meta_data ->> 'account_type', '')) = 'tenant'
      THEN 'tenant'
    ELSE 'owner'
  END;

  INSERT INTO public.profiles (id, full_name, role, email)
  VALUES (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.email, 'Pengguna'),
    v_role,
    new.email
  )
  ON CONFLICT (id) DO UPDATE
    SET email = EXCLUDED.email;

  RETURN new;
END;
$$;

-- Atomically link a verified Tenant account to the existing active tenant row.
-- This function is called only from tenant-account-claim using service_role.
-- It deliberately does not accept an email or tenant_id from the browser.
CREATE OR REPLACE FUNCTION public.claim_tenant_record_for_user(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_email text;
  v_email_confirmed_at timestamptz;
  v_account_type text;
  v_profile_role text;
  v_existing_tenant_id uuid;
  v_tenant_id uuid;
  v_match_count integer;
BEGIN
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_USER_REQUIRED';
  END IF;

  SELECT
    lower(btrim(u.email)),
    u.email_confirmed_at,
    lower(coalesce(u.raw_user_meta_data ->> 'account_type', ''))
  INTO v_user_email, v_email_confirmed_at, v_account_type
  FROM auth.users AS u
  WHERE u.id = p_user_id;

  IF NOT FOUND OR v_user_email IS NULL OR v_user_email = '' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_AUTH_USER_NOT_FOUND';
  END IF;

  IF v_email_confirmed_at IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_EMAIL_NOT_VERIFIED';
  END IF;

  IF v_account_type <> 'tenant' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_REGISTRATION_INTENT_REQUIRED';
  END IF;

  SELECT p.role
  INTO v_profile_role
  FROM public.profiles AS p
  WHERE p.id = p_user_id;

  IF v_profile_role IS DISTINCT FROM 'tenant' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_PROFILE_ROLE_REQUIRED';
  END IF;

  -- Idempotent retry for a Tenant already linked to an active record.
  SELECT t.id
  INTO v_existing_tenant_id
  FROM public.tenants AS t
  WHERE t.profile_id = p_user_id
    AND t.status = 'active'
  LIMIT 1;

  IF v_existing_tenant_id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'ok', true,
      'tenant_id', v_existing_tenant_id,
      'already_linked', true
    );
  END IF;

  -- Do not guess if a tenant email is reused across multiple active records.
  SELECT count(*)
  INTO v_match_count
  FROM public.tenants AS t
  WHERE t.status = 'active'
    AND t.email IS NOT NULL
    AND lower(btrim(t.email)) = v_user_email;

  IF v_match_count = 0 THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_RECORD_NOT_FOUND';
  ELSIF v_match_count > 1 THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_EMAIL_AMBIGUOUS';
  END IF;

  SELECT t.id, t.profile_id
  INTO v_tenant_id, v_existing_tenant_id
  FROM public.tenants AS t
  WHERE t.status = 'active'
    AND t.email IS NOT NULL
    AND lower(btrim(t.email)) = v_user_email
  LIMIT 1;

  IF v_existing_tenant_id IS NOT NULL
     AND v_existing_tenant_id <> p_user_id THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_RECORD_ALREADY_LINKED';
  END IF;

  UPDATE public.tenants AS t
  SET profile_id = p_user_id
  WHERE t.id = v_tenant_id
    AND t.status = 'active'
    AND t.profile_id IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TENANT_RECORD_ALREADY_LINKED';
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'tenant_id', v_tenant_id,
    'already_linked', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_tenant_record_for_user(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_tenant_record_for_user(uuid)
  TO service_role;

NOTIFY pgrst, 'reload schema';
