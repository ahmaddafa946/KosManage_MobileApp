-- ============================================================================
-- Migration: Supabase Before User Created Auth Hook for Google Login Guard
-- ============================================================================
-- Prevents unregistered Google accounts from auto-creating new auth.users
-- rows when attempting "Login dengan Google", while keeping email/password
-- registration and existing registered Google users working normally.
--
-- IMPORTANT MANUAL ACTIVATION REQUIRED ON SUPABASE STAGING (dwtczpljhjdqtpfhdmte):
--   Supabase Dashboard -> Authentication -> Hooks -> Before User Created
--   Select Postgres Function: public.hook_block_unregistered_google_signup
-- ============================================================================

CREATE OR REPLACE FUNCTION public.hook_block_unregistered_google_signup(event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_provider text;
  v_email text;
  v_existing_user_id uuid;
BEGIN
  v_provider := lower(coalesce(event->'user'->'app_metadata'->>'provider', ''));
  v_email := lower(trim(coalesce(event->'user'->>'email', '')));

  -- Allow email/password sign-up and all non-Google providers normally.
  IF v_provider <> 'google' THEN
    RETURN '{}'::jsonb;
  END IF;

  -- If an existing auth.users account already owns this email, allow linking/login.
  IF v_email <> '' THEN
    SELECT u.id
    INTO v_existing_user_id
    FROM auth.users AS u
    WHERE lower(u.email) = v_email
    LIMIT 1;

    IF v_existing_user_id IS NOT NULL THEN
      RETURN '{}'::jsonb;
    END IF;
  END IF;

  -- Reject auto-creation of brand-new accounts via Google Login.
  RETURN jsonb_build_object(
    'error',
    jsonb_build_object(
      'http_code', 403,
      'message', 'GOOGLE_ACCOUNT_NOT_REGISTERED: Akun Google ini belum terdaftar di KosManage. Silakan buat akun terlebih dahulu melalui menu Daftar, lalu masuk kembali menggunakan Google.'
    )
  );
END;
$$;

-- Restrict execution strictly to Supabase Auth internal role (`supabase_auth_admin`).
REVOKE ALL ON FUNCTION public.hook_block_unregistered_google_signup(jsonb) FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA public TO supabase_auth_admin;
GRANT EXECUTE ON FUNCTION public.hook_block_unregistered_google_signup(jsonb) TO supabase_auth_admin;
