-- ============================================================================
-- KosManage Local PostgreSQL Security, RLS, Atomic Settlement & Rollback Tests
-- Executed ONLY against an isolated local PostgreSQL instance (never remote).
-- ============================================================================

\set ON_ERROR_STOP on

DO $$
DECLARE
  v_owner_a UUID := '11111111-1111-4111-8111-111111111111';
  v_owner_b UUID := '22222222-2222-4222-8222-222222222222';
  v_tenant_user_a UUID := '33333333-3333-4333-8333-333333333333';
  v_tenant_user_b UUID := '44444444-4444-4444-8444-444444444444';

  v_prop_a UUID;
  v_prop_b UUID;
  v_room_a UUID;
  v_room_b UUID;
  v_tenant_a UUID;
  v_tenant_b UUID;
  v_pay_a UUID;
  v_pay_b UUID;
  v_pay_rb UUID;
  v_pay_uq1 UUID;
  v_pay_uq2 UUID;

  v_count INTEGER;
  v_res JSONB;
  v_status TEXT;
  v_tx_status TEXT;
  v_amount_paid NUMERIC;
  v_end_date_before DATE;
  v_end_date_after DATE;
  v_end_date_replay DATE;
  v_denied BOOLEAN;
  v_err_state TEXT;
BEGIN
  RAISE NOTICE '=== SETUP: Creating synthetic auth.users and public.profiles ===';

  -- Create synthetic users in auth.users (triggers handle_new_auth_user)
  INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
  VALUES
    (v_owner_a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'owner.a@test.local', 'hash', NOW(), NOW(), NOW()),
    (v_owner_b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'owner.b@test.local', 'hash', NOW(), NOW(), NOW()),
    (v_tenant_user_a, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'tenant.a@test.local', 'hash', NOW(), NOW(), NOW()),
    (v_tenant_user_b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'tenant.b@test.local', 'hash', NOW(), NOW(), NOW())
  ON CONFLICT (id) DO NOTHING;

  -- Note: 20261005_handle_new_auth_user inserts default role='owner' and
  -- 20261007_tenant_isolation_hardening's prevent_role_escalation blocks role UPDATE.
  -- Delete and re-insert tenant profiles cleanly as superuser for synthetic fixture setup.
  DELETE FROM public.profiles WHERE id IN (v_tenant_user_a, v_tenant_user_b);
  INSERT INTO public.profiles (id, full_name, role, email)
  VALUES
    (v_owner_a, 'Owner A', 'owner', 'owner.a@test.local'),
    (v_owner_b, 'Owner B', 'owner', 'owner.b@test.local'),
    (v_tenant_user_a, 'Tenant A', 'tenant', 'tenant.a@test.local'),
    (v_tenant_user_b, 'Tenant B', 'tenant', 'tenant.b@test.local')
  ON CONFLICT (id) DO NOTHING;

  -- ==========================================================================
  -- A. OWNER AND TENANT ISOLATION TESTS
  -- ==========================================================================
  RAISE NOTICE '=== TEST A: Owner & Tenant RLS Isolation ===';

  -- A1. Owner A creates Property A -> MUST SUCCEED
  PERFORM set_config('request.jwt.claim.sub', v_owner_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  INSERT INTO public.properties (owner_id, name, address)
  VALUES (v_owner_a, 'Kos Owner A', 'Jl. A No. 1')
  RETURNING id INTO v_prop_a;
  IF v_prop_a IS NULL THEN
    RAISE EXCEPTION 'FAIL A1: Owner A could not create own property';
  END IF;
  RESET ROLE;

  -- A2. Owner B creates Property B -> MUST SUCCEED
  PERFORM set_config('request.jwt.claim.sub', v_owner_b::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;

  INSERT INTO public.properties (owner_id, name, address)
  VALUES (v_owner_b, 'Kos Owner B', 'Jl. B No. 2')
  RETURNING id INTO v_prop_b;
  IF v_prop_b IS NULL THEN
    RAISE EXCEPTION 'FAIL A2: Owner B could not create own property';
  END IF;
  RESET ROLE;

  -- A3. Tenant A tries to create a property -> MUST BE DENIED (RLS 42501)
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.properties (owner_id, name) VALUES (v_tenant_user_a, 'Fake Tenant A Kos');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL A3: Tenant A was allowed to INSERT into public.properties!';
  END IF;

  -- A4. Tenant B tries to create a property -> MUST BE DENIED (RLS 42501)
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_b::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO public.properties (owner_id, name) VALUES (v_tenant_user_b, 'Fake Tenant B Kos');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL A4: Tenant B was allowed to INSERT into public.properties!';
  END IF;

  -- A5. Owner A cannot read Owner B's property
  PERFORM set_config('request.jwt.claim.sub', v_owner_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  SELECT COUNT(*) INTO v_count FROM public.properties WHERE id = v_prop_b;
  RESET ROLE;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'FAIL A5: Owner A could see Owner B property (count=%)', v_count;
  END IF;

  -- Seed rooms, tenants, payments, and transactions for isolation & settlement tests
  INSERT INTO public.rooms (property_id, room_number, price, status)
  VALUES (v_prop_a, 'A-101', 1500000, 'available') RETURNING id INTO v_room_a;

  INSERT INTO public.rooms (property_id, room_number, price, status)
  VALUES (v_prop_b, 'B-201', 2000000, 'available') RETURNING id INTO v_room_b;

  INSERT INTO public.tenants (property_id, room_id, name, phone, email, start_date, end_date, rent_price, status, profile_id)
  VALUES (v_prop_a, v_room_a, 'Tenant A', '6281111111111', 'tenant.a@test.local', DATE '2026-11-01', DATE '2026-12-01', 1500000, 'active', v_tenant_user_a)
  RETURNING id INTO v_tenant_a;

  INSERT INTO public.tenants (property_id, room_id, name, phone, email, start_date, end_date, rent_price, status, profile_id)
  VALUES (v_prop_b, v_room_b, 'Tenant B', '6282222222222', 'tenant.b@test.local', DATE '2026-11-01', DATE '2026-12-01', 2000000, 'active', v_tenant_user_b)
  RETURNING id INTO v_tenant_b;

  INSERT INTO public.payments (property_id, tenant_id, room_id, billing_period, due_date, amount_due, amount_paid, status, is_renewal)
  VALUES (v_prop_a, v_tenant_a, v_room_a, '2026-12', DATE '2026-12-05', 1500000, 0, 'unpaid', true)
  RETURNING id INTO v_pay_a;

  INSERT INTO public.payments (property_id, tenant_id, room_id, billing_period, due_date, amount_due, amount_paid, status, is_renewal)
  VALUES (v_prop_b, v_tenant_b, v_room_b, '2026-12', DATE '2026-12-05', 2000000, 0, 'unpaid', true)
  RETURNING id INTO v_pay_b;

  INSERT INTO public.payment_transactions (payment_id, tenant_id, order_id, payment_method, payment_provider, gross_amount, status)
  VALUES
    (v_pay_a, v_tenant_a, 'KM-TEST-A-001', 'qris', 'midtrans', 1500000.00, 'pending'),
    (v_pay_b, v_tenant_b, 'KM-TEST-B-001', 'qris', 'midtrans', 2000000.00, 'pending');

  -- A6. Tenant A cannot read Tenant B's transactions
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  SELECT COUNT(*) INTO v_count FROM public.payment_transactions WHERE tenant_id = v_tenant_b;
  RESET ROLE;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'FAIL A6: Tenant A could see Tenant B transactions (count=%)', v_count;
  END IF;

  RAISE NOTICE 'PASS A1-A6: Owner & Tenant RLS isolation verified';

  -- ==========================================================================
  -- B. SIMULATED PAYMENT & CLIENT SETTLEMENT RESTRICTION TESTS
  -- ==========================================================================
  RAISE NOTICE '=== TEST B: Simulated Payment & Client Settlement Restrictions ===';

  -- B1. Tenant A cannot execute start_simulated_payment
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.start_simulated_payment(v_pay_a, 'qris');
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL B1: authenticated role could execute start_simulated_payment!';
  END IF;

  -- B2. authenticated role cannot execute settle_payment_transaction
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.settle_payment_transaction('KM-TEST-A-001', 'FORGED', 'success', 1500000.00, true);
  EXCEPTION WHEN insufficient_privilege THEN
    v_denied := true;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL B2: authenticated role could execute settle_payment_transaction!';
  END IF;

  -- Verify pay_a untouched
  SELECT status, amount_paid INTO v_status, v_amount_paid FROM public.payments WHERE id = v_pay_a;
  IF v_status <> 'unpaid' OR v_amount_paid <> 0 THEN
    RAISE EXCEPTION 'FAIL B3: payment was mutated after denied RPC (status=%, paid=%)', v_status, v_amount_paid;
  END IF;

  RAISE NOTICE 'PASS B1-B3: Simulated payment & client settlement revoked';

  -- ==========================================================================
  -- C. ATOMIC SETTLEMENT, GROSS AMOUNT CHECK, IDEMPOTENCY & ROLLBACK TESTS
  -- ==========================================================================
  RAISE NOTICE '=== TEST C: Atomic Settlement, Gross Amount & Rollback ===';

  -- C1. Wrong gross_amount MUST fail and leave DB untouched
  v_denied := false;
  SET LOCAL ROLE service_role;
  BEGIN
    PERFORM public.settle_payment_transaction('KM-TEST-A-001', 'GW-BAD-AMT', 'success', 1499999.99, true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%AMOUNT_MISMATCH%' THEN
      v_denied := true;
    ELSE
      RAISE;
    END IF;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL C1: settle_payment_transaction did not reject mismatched gross_amount!';
  END IF;

  SELECT status INTO v_status FROM public.payments WHERE id = v_pay_a;
  SELECT status INTO v_tx_status FROM public.payment_transactions WHERE order_id = 'KM-TEST-A-001';
  IF v_status <> 'unpaid' OR v_tx_status <> 'pending' THEN
    RAISE EXCEPTION 'FAIL C1b: State mutated on AMOUNT_MISMATCH!';
  END IF;

  -- C2. Valid atomic settlement (service_role)
  SELECT end_date INTO v_end_date_before FROM public.tenants WHERE id = v_tenant_a;
  SET LOCAL ROLE service_role;
  v_res := public.settle_payment_transaction('KM-TEST-A-001', 'GW-OK-001', 'success', 1500000.00, true);
  RESET ROLE;

  IF NOT (v_res->>'applied')::boolean OR NOT (v_res->>'renewal_applied')::boolean THEN
    RAISE EXCEPTION 'FAIL C2: Expected applied=true & renewal_applied=true, got %', v_res;
  END IF;

  SELECT status, amount_paid INTO v_status, v_amount_paid FROM public.payments WHERE id = v_pay_a;
  SELECT status INTO v_tx_status FROM public.payment_transactions WHERE order_id = 'KM-TEST-A-001';
  SELECT end_date INTO v_end_date_after FROM public.tenants WHERE id = v_tenant_a;
  SELECT COUNT(*) INTO v_count FROM public.rental_renewals WHERE payment_id = v_pay_a;

  IF v_status <> 'paid' OR v_amount_paid <> 1500000 OR v_tx_status <> 'success' OR v_count <> 1 OR v_end_date_after <> (v_end_date_before + INTERVAL '1 month')::date THEN
    RAISE EXCEPTION 'FAIL C2b: Atomic settlement state mismatch (pay=%, paid=%, tx=%, renewals=%, end=%)', v_status, v_amount_paid, v_tx_status, v_count, v_end_date_after;
  END IF;

  -- C3. Duplicate settlement replay -> idempotent, no second renewal
  SET LOCAL ROLE service_role;
  v_res := public.settle_payment_transaction('KM-TEST-A-001', 'GW-OK-001', 'success', 1500000.00, true);
  RESET ROLE;
  SELECT end_date INTO v_end_date_replay FROM public.tenants WHERE id = v_tenant_a;
  SELECT COUNT(*) INTO v_count FROM public.rental_renewals WHERE payment_id = v_pay_a;

  IF (v_res->>'applied')::boolean OR NOT (v_res->>'already_paid')::boolean OR (v_res->>'renewal_applied')::boolean OR v_count <> 1 OR v_end_date_replay <> v_end_date_after THEN
    RAISE EXCEPTION 'FAIL C3: Replay settlement was not idempotent! res=% count=%', v_res, v_count;
  END IF;

  -- C4. Status downgrade from success -> expired MUST be ignored
  SET LOCAL ROLE service_role;
  v_res := public.settle_payment_transaction('KM-TEST-A-001', 'GW-LATE-EXP', 'expired', NULL, false);
  RESET ROLE;
  SELECT status INTO v_tx_status FROM public.payment_transactions WHERE order_id = 'KM-TEST-A-001';
  IF (v_res->>'applied')::boolean OR v_tx_status <> 'success' THEN
    RAISE EXCEPTION 'FAIL C4: Success transaction was downgraded!';
  END IF;

  -- C5. TRUE ATOMIC ROLLBACK TEST:
  -- Force apply_rental_renewal() to fail on unique constraint uq_rental_renewals_payment_id
  -- and prove BOTH payment_transactions AND payments roll back to pending/unpaid!
  INSERT INTO public.payments (property_id, tenant_id, room_id, billing_period, due_date, amount_due, amount_paid, status, is_renewal)
  VALUES (v_prop_a, v_tenant_a, v_room_a, '2027-01', DATE '2027-01-05', 1500000, 0, 'unpaid', true)
  RETURNING id INTO v_pay_rb;

  INSERT INTO public.payment_transactions (payment_id, tenant_id, order_id, payment_method, payment_provider, gross_amount, status)
  VALUES (v_pay_rb, v_tenant_a, 'KM-TEST-ROLLBACK-001', 'qris', 'midtrans', 1500000.00, 'pending');

  -- Pre-seed conflicting renewal row for v_pay_rb (leaving renewal_applied_at NULL)
  INSERT INTO public.rental_renewals (payment_id, tenant_id, previous_end_date, new_end_date)
  VALUES (v_pay_rb, v_tenant_a, DATE '2027-01-01', DATE '2027-02-01');

  v_denied := false;
  SET LOCAL ROLE service_role;
  BEGIN
    PERFORM public.settle_payment_transaction('KM-TEST-ROLLBACK-001', 'GW-RB-001', 'success', 1500000.00, true);
  EXCEPTION WHEN unique_violation THEN
    v_denied := true;
    v_err_state := SQLSTATE;
  END;
  RESET ROLE;

  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL C5: Expected unique_violation inside settle_payment_transaction!';
  END IF;

  SELECT status INTO v_tx_status FROM public.payment_transactions WHERE order_id = 'KM-TEST-ROLLBACK-001';
  SELECT status, amount_paid INTO v_status, v_amount_paid FROM public.payments WHERE id = v_pay_rb;
  IF v_tx_status <> 'pending' OR v_status <> 'unpaid' OR v_amount_paid <> 0 THEN
    RAISE EXCEPTION 'FAIL C5b: Atomic rollback FAILED! tx=%, pay=%, paid=%', v_tx_status, v_status, v_amount_paid;
  END IF;

  RAISE NOTICE 'PASS C1-C5: Atomic settlement, amount check, idempotency & true PostgreSQL rollback verified';

  -- ==========================================================================
  -- D. RENTAL RENEWAL UNIQUENESS CONSTRAINT TESTS
  -- ==========================================================================
  RAISE NOTICE '=== TEST D: Rental Renewal UNIQUE(payment_id) ===';

  INSERT INTO public.payments (property_id, tenant_id, room_id, billing_period, due_date, amount_due, amount_paid, status, is_renewal)
  VALUES (v_prop_b, v_tenant_b, v_room_b, '2027-01', DATE '2027-01-05', 2000000, 2000000, 'paid', true)
  RETURNING id INTO v_pay_uq1;

  INSERT INTO public.payments (property_id, tenant_id, room_id, billing_period, due_date, amount_due, amount_paid, status, is_renewal)
  VALUES (v_prop_b, v_tenant_b, v_room_b, '2027-02', DATE '2027-02-05', 2000000, 2000000, 'paid', true)
  RETURNING id INTO v_pay_uq2;

  -- D1. First insert succeeds
  INSERT INTO public.rental_renewals (payment_id, tenant_id, previous_end_date, new_end_date)
  VALUES (v_pay_uq1, v_tenant_b, DATE '2026-12-01', DATE '2027-01-01');

  -- D2. Duplicate payment_id rejected with 23505
  v_denied := false;
  BEGIN
    INSERT INTO public.rental_renewals (payment_id, tenant_id, previous_end_date, new_end_date)
    VALUES (v_pay_uq1, v_tenant_b, DATE '2027-01-01', DATE '2027-02-01');
  EXCEPTION WHEN unique_violation THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL D2: Duplicate payment_id in rental_renewals was NOT rejected!';
  END IF;

  -- D3. Different payment_id succeeds
  INSERT INTO public.rental_renewals (payment_id, tenant_id, previous_end_date, new_end_date)
  VALUES (v_pay_uq2, v_tenant_b, DATE '2027-01-01', DATE '2027-02-01');

  RAISE NOTICE 'PASS D1-D3: uq_rental_renewals_payment_id verified';

  -- ==========================================================================
  -- E. PROFILE ROLE GUARD RECONCILIATION TESTS
  -- ==========================================================================
  RAISE NOTICE '=== TEST E: Profile Role Guard (authenticated blocked, service_role allowed) ===';

  -- E1. Tenant A CANNOT escalate own role to owner
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_tenant_user_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.profiles SET role = 'owner' WHERE id = v_tenant_user_a;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Role change not allowed%' THEN
      v_denied := true;
    ELSE
      RAISE;
    END IF;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL E1: Tenant A was allowed to escalate own role!';
  END IF;

  -- E2. Owner A CANNOT self-change own role via authenticated JWT
  v_denied := false;
  PERFORM set_config('request.jwt.claim.sub', v_owner_a::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SET LOCAL ROLE authenticated;
  BEGIN
    UPDATE public.profiles SET role = 'tenant' WHERE id = v_owner_a;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Role change not allowed%' THEN
      v_denied := true;
    ELSE
      RAISE;
    END IF;
  END;
  RESET ROLE;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'FAIL E2: Owner A was allowed to mutate own role via authenticated JWT!';
  END IF;

  -- E3. service_role CAN perform controlled admin role provisioning
  PERFORM set_config('request.jwt.claim.role', 'service_role', true);
  SET LOCAL ROLE service_role;
  UPDATE public.profiles SET role = 'tenant' WHERE id = v_tenant_user_a;
  UPDATE public.profiles SET role = 'owner' WHERE id = v_tenant_user_a;
  UPDATE public.profiles SET role = 'tenant' WHERE id = v_tenant_user_a;
  RESET ROLE;

  RAISE NOTICE 'PASS E1-E3: Profile role guard blocks authenticated/anon and permits service_role';
  RAISE NOTICE '=== ALL POSTGRESQL SECURITY & ATOMIC SETTLEMENT TESTS PASSED ===';
END $$;
