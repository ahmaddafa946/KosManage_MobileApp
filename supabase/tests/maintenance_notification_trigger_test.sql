-- =============================================================================
-- KosManage Notification Center: maintenance notification integration test
-- Run only against an isolated local Supabase database:
--   psql "$DATABASE_URL" -f supabase/tests/maintenance_notification_trigger_test.sql
-- All fixtures are rolled back. Never run this test against a production database.
-- =============================================================================

\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  v_owner_id UUID := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
  v_tenant_profile_id UUID := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2';
  v_property_id UUID;
  v_room_id UUID;
  v_tenant_id UUID;
  v_report_id UUID;
  v_owner_notification_id UUID;
  v_submission_notification_id UUID;
  v_tenant_notification_id UUID;
  v_count INTEGER;
  v_denied BOOLEAN;
BEGIN
  -- -------------------------------------------------------------------------
  -- Setup isolated auth/profile/property/tenant fixtures.
  -- -------------------------------------------------------------------------
  INSERT INTO auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at
  )
  VALUES
    (v_owner_id, '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'notification.owner@test.local',
     'test-hash', now(), now(), now()),
    (v_tenant_profile_id, '00000000-0000-0000-0000-000000000000',
     'authenticated', 'authenticated', 'notification.tenant@test.local',
     'test-hash', now(), now(), now())
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, full_name, role, email)
  VALUES
    (v_owner_id, 'Notification Test Owner', 'owner', 'notification.owner@test.local'),
    (v_tenant_profile_id, 'Notification Test Tenant', 'tenant', 'notification.tenant@test.local')
  ON CONFLICT (id) DO UPDATE
    SET role = EXCLUDED.role,
        full_name = EXCLUDED.full_name,
        email = EXCLUDED.email;

  INSERT INTO public.properties (owner_id, name, address)
  VALUES (v_owner_id, 'Notification Test Property', 'Local test fixture')
  RETURNING id INTO v_property_id;

  INSERT INTO public.rooms (property_id, room_number, price, status)
  VALUES (v_property_id, 'NT-01', 1500000, 'occupied')
  RETURNING id INTO v_room_id;

  INSERT INTO public.tenants (
    property_id, room_id, name, email, start_date, end_date,
    rent_price, status, profile_id
  )
  VALUES (
    v_property_id, v_room_id, 'Notification Test Tenant',
    'notification.tenant@test.local', DATE '2026-01-01',
    DATE '2027-12-31', 1500000, 'active', v_tenant_profile_id
  )
  RETURNING id INTO v_tenant_id;

  -- -------------------------------------------------------------------------
  -- RED/GREEN: a tenant-submitted report creates one Owner notification.
  -- -------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claim.sub', v_tenant_profile_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  INSERT INTO public.maintenance_reports (
    property_id, room_id, tenant_id, title, description, category, priority
  )
  VALUES (
    v_property_id, v_room_id, v_tenant_id,
    'Lampu kamar mati', 'Lampu utama tidak menyala.',
    'electrical', 'high'
  )
  RETURNING id INTO v_report_id;

  RESET ROLE;

  SELECT id INTO v_owner_notification_id
  FROM public.notifications
  WHERE profile_id = v_owner_id
    AND type = 'maintenance_created'
    AND data ->> 'maintenance_report_id' = v_report_id::text;

  IF v_owner_notification_id IS NULL THEN
    RAISE EXCEPTION 'FAIL: tenant maintenance INSERT did not notify the property owner';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE profile_id = v_owner_id
    AND type = 'maintenance_created'
    AND data ->> 'maintenance_report_id' = v_report_id::text;

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: expected exactly one Owner notification, got %', v_count;
  END IF;

  -- The Tenant who submitted the report receives an acknowledgement.
  SELECT id INTO v_submission_notification_id
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_received'
    AND data ->> 'maintenance_report_id' = v_report_id::text;

  IF v_submission_notification_id IS NULL THEN
    RAISE EXCEPTION 'FAIL: submitting Tenant did not receive a maintenance acknowledgement';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_received'
    AND data ->> 'maintenance_report_id' = v_report_id::text;

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: expected exactly one Tenant maintenance acknowledgement, got %', v_count;
  END IF;

  -- Tenant must not be able to read the Owner notification.
  PERFORM set_config('request.jwt.claim.sub', v_tenant_profile_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE id = v_owner_notification_id;
  RESET ROLE;

  IF v_count <> 0 THEN
    RAISE EXCEPTION 'FAIL: tenant can read another profile notification';
  END IF;

  -- -------------------------------------------------------------------------
  -- RED/GREEN: Owner status transition creates a Tenant notification.
  -- -------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claim.sub', v_owner_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  UPDATE public.maintenance_reports
  SET status = 'in_progress'
  WHERE id = v_report_id;

  RESET ROLE;

  SELECT id INTO v_tenant_notification_id
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_status_changed'
    AND data ->> 'maintenance_report_id' = v_report_id::text
    AND data ->> 'status' = 'in_progress';

  IF v_tenant_notification_id IS NULL THEN
    RAISE EXCEPTION 'FAIL: maintenance status transition did not notify the tenant';
  END IF;

  -- Re-saving the same status must not generate duplicate notifications.
  PERFORM set_config('request.jwt.claim.sub', v_owner_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  UPDATE public.maintenance_reports
  SET status = 'in_progress'
  WHERE id = v_report_id;

  RESET ROLE;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_status_changed'
    AND data ->> 'maintenance_report_id' = v_report_id::text;

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: no-op status update created a duplicate notification (count=%)', v_count;
  END IF;

  -- Tenant can mark their own notification as read.
  PERFORM set_config('request.jwt.claim.sub', v_tenant_profile_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  UPDATE public.notifications
  SET is_read = true
  WHERE id = v_tenant_notification_id;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE id = v_tenant_notification_id
    AND is_read = true;

  RESET ROLE;

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: tenant could not mark their own notification as read';
  END IF;

  -- Resolved means maintenance is completed for the Tenant.
  PERFORM set_config('request.jwt.claim.sub', v_owner_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  UPDATE public.maintenance_reports
  SET status = 'resolved'
  WHERE id = v_report_id;

  RESET ROLE;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_status_changed'
    AND data ->> 'maintenance_report_id' = v_report_id::text
    AND data ->> 'status' = 'resolved';

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: resolved transition did not create one completed notification';
  END IF;

  -- Closed is a separate lifecycle event and must also be persisted.
  PERFORM set_config('request.jwt.claim.sub', v_owner_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  UPDATE public.maintenance_reports
  SET status = 'closed'
  WHERE id = v_report_id;

  RESET ROLE;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE profile_id = v_tenant_profile_id
    AND type = 'maintenance_status_changed'
    AND data ->> 'maintenance_report_id' = v_report_id::text
    AND data ->> 'status' = 'closed';

  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: closed transition did not create one notification';
  END IF;

  -- Authenticated clients must not be able to forge notification rows.
  PERFORM set_config('request.jwt.claim.sub', v_tenant_profile_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  v_denied := false;

  BEGIN
    INSERT INTO public.notifications (profile_id, title, message, type)
    VALUES (v_owner_id, 'Forged', 'Forged notification', 'maintenance_created');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;

  RESET ROLE;

  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL: authenticated client was able to insert a forged notification';
  END IF;

  RAISE NOTICE 'PASS: maintenance creation, status transition, de-duplication, read state and RLS';
END;
$$;

ROLLBACK;
