-- ============================================================================
-- MIGRATION: Atomic Payment Settlement, Rental Renewal Idempotency & Consent Hardening
-- Version: 1.0.0
-- Date: 2026-12-03
-- Description:
--   1. Adds UNIQUE(payment_id) on public.rental_renewals AFTER checking that
--      no duplicate payment_id rows exist (aborts safely if duplicates exist;
--      never auto-deletes historical rows).
--   2. Adds atomic PostgreSQL settlement RPC public.settle_payment_transaction()
--      that locks payment_transactions and payments with FOR UPDATE, validates
--      verified gateway gross_amount (NUMERIC(12,2)), updates transaction +
--      invoice + apply_rental_renewal() in a single transaction, and revokes
--      EXECUTE from PUBLIC, anon, and authenticated.
--   3. Extends public.whatsapp_consents consent_source check to allow
--      'tenant_app_opt_in' so tenant self-service consent is strictly separated
--      from owner-verified contract sources.
-- ============================================================================

-- ============================================================================
-- 1. RENTAL RENEWAL IDEMPOTENCY: UNIQUE (payment_id) ON public.rental_renewals
-- ============================================================================
DO $$
DECLARE
  v_dup_count INTEGER;
BEGIN
  SELECT COUNT(*) INTO v_dup_count
  FROM (
    SELECT payment_id
    FROM public.rental_renewals
    GROUP BY payment_id
    HAVING COUNT(*) > 1
  ) dup_groups;

  IF v_dup_count > 0 THEN
    RAISE EXCEPTION
      'Cannot add uq_rental_renewals_payment_id: found % duplicate payment_id group(s) in public.rental_renewals. Inspect and resolve manually before re-running migration.',
      v_dup_count;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'uq_rental_renewals_payment_id'
      AND conrelid = 'public.rental_renewals'::regclass
  ) THEN
    ALTER TABLE public.rental_renewals
      ADD CONSTRAINT uq_rental_renewals_payment_id UNIQUE (payment_id);
  END IF;
END $$;

-- ============================================================================
-- 2. SEPARATE TENANT SELF-SERVICE CONSENT SOURCE FROM OWNER-VERIFIED SOURCES
-- ============================================================================
ALTER TABLE public.whatsapp_consents
  DROP CONSTRAINT IF EXISTS chk_whatsapp_consents_source,
  ADD CONSTRAINT chk_whatsapp_consents_source
    CHECK (
      consent_source IS NULL OR consent_source IN (
        'signed_lease_agreement',
        'whatsapp_inbound_keyword',
        'written_onboarding_form',
        'tenant_app_opt_in'
      )
    );

-- ============================================================================
-- 3. ATOMIC SETTLEMENT STORED PROCEDURE: public.settle_payment_transaction
-- ============================================================================
CREATE OR REPLACE FUNCTION public.settle_payment_transaction(
  p_order_id VARCHAR(100),
  p_gateway_reference VARCHAR(100),
  p_status VARCHAR(30),
  p_verified_gross_amount NUMERIC(12,2) DEFAULT NULL,
  p_require_amount_match BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tx RECORD;
  v_invoice RECORD;
  v_current_priority INTEGER;
  v_new_priority INTEGER;
  v_was_already_paid BOOLEAN := false;
  v_renewal_applied BOOLEAN := false;
  v_now TIMESTAMPTZ := NOW();
BEGIN
  IF p_order_id IS NULL OR pg_catalog.btrim(p_order_id) = '' THEN
    RAISE EXCEPTION 'INVALID_ORDER_ID: order_id is required';
  END IF;

  IF p_status NOT IN (
    'created', 'pending', 'waiting_confirmation',
    'success', 'failed', 'expired', 'cancelled', 'rejected'
  ) THEN
    RAISE EXCEPTION 'INVALID_STATUS: unsupported settlement status %', p_status;
  END IF;

  -- 1. Row-level lock on payment_transactions
  SELECT id, payment_id, tenant_id, order_id, gross_amount, status
    INTO v_tx
    FROM public.payment_transactions
   WHERE order_id = p_order_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'TRANSACTION_NOT_FOUND: Transaction not found for order %', p_order_id;
  END IF;

  -- 2. Verify gateway gross_amount (exact NUMERIC(12,2), no floating-point drift)
  IF p_require_amount_match THEN
    IF p_verified_gross_amount IS NULL OR p_verified_gross_amount <= 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: verified gross_amount must be positive';
    END IF;
    IF v_tx.gross_amount IS DISTINCT FROM p_verified_gross_amount THEN
      RAISE EXCEPTION 'AMOUNT_MISMATCH: expected %, received %', v_tx.gross_amount, p_verified_gross_amount;
    END IF;
  END IF;

  -- 3. Status priority & double-settlement idempotency guard
  v_current_priority := CASE v_tx.status
    WHEN 'created' THEN 0
    WHEN 'pending' THEN 1
    WHEN 'waiting_confirmation' THEN 1
    WHEN 'failed' THEN 2
    WHEN 'expired' THEN 2
    WHEN 'cancelled' THEN 2
    WHEN 'rejected' THEN 2
    WHEN 'success' THEN 3
    ELSE 0
  END;

  v_new_priority := CASE p_status
    WHEN 'created' THEN 0
    WHEN 'pending' THEN 1
    WHEN 'waiting_confirmation' THEN 1
    WHEN 'failed' THEN 2
    WHEN 'expired' THEN 2
    WHEN 'cancelled' THEN 2
    WHEN 'rejected' THEN 2
    WHEN 'success' THEN 3
    ELSE 0
  END;

  -- Never downgrade a succeeded transaction
  IF v_tx.status = 'success' AND p_status <> 'success' THEN
    RETURN pg_catalog.jsonb_build_object(
      'applied', false,
      'already_paid', true,
      'renewal_applied', false,
      'payment_id', v_tx.payment_id,
      'tenant_id', v_tx.tenant_id,
      'status', v_tx.status
    );
  END IF;

  -- Never regress status priority
  IF p_status <> 'success' AND v_new_priority < v_current_priority THEN
    RETURN pg_catalog.jsonb_build_object(
      'applied', false,
      'already_paid', false,
      'renewal_applied', false,
      'payment_id', v_tx.payment_id,
      'tenant_id', v_tx.tenant_id,
      'status', v_tx.status
    );
  END IF;

  -- 4. Row-level lock on parent invoice (public.payments)
  SELECT id, tenant_id, property_id, amount_due, status, billing_period, is_renewal
    INTO v_invoice
    FROM public.payments
   WHERE id = v_tx.payment_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: Invoice not found for payment_id %', v_tx.payment_id;
  END IF;

  -- 5. Apply atomic state transition
  IF p_status = 'success' THEN
    v_was_already_paid := (v_invoice.status = 'paid');

    -- Prevent conflicting duplicate success if transaction was already finalized
    IF v_tx.status = 'success' AND v_was_already_paid THEN
      IF v_invoice.is_renewal THEN
        v_renewal_applied := public.apply_rental_renewal(v_tx.payment_id);
      END IF;
      RETURN pg_catalog.jsonb_build_object(
        'applied', false,
        'already_paid', true,
        'renewal_applied', v_renewal_applied,
        'payment_id', v_tx.payment_id,
        'tenant_id', v_tx.tenant_id,
        'property_id', v_invoice.property_id,
        'billing_period', v_invoice.billing_period,
        'amount_due', v_invoice.amount_due,
        'status', 'success'
      );
    END IF;

    UPDATE public.payment_transactions
       SET status = 'success',
           paid_at = COALESCE(paid_at, v_now),
           gateway_reference = COALESCE(NULLIF(pg_catalog.btrim(p_gateway_reference), ''), gateway_reference, p_order_id),
           updated_at = v_now
     WHERE id = v_tx.id;

    IF NOT v_was_already_paid THEN
      UPDATE public.payments
         SET status = 'paid',
             amount_paid = v_invoice.amount_due,
             paid_at = COALESCE(paid_at, v_now),
             payment_date = COALESCE(payment_date, (v_now AT TIME ZONE 'UTC')::date),
             payment_reference = p_order_id,
             updated_at = v_now
       WHERE id = v_tx.payment_id
         AND status <> 'paid';
    END IF;

    IF v_invoice.is_renewal THEN
      v_renewal_applied := public.apply_rental_renewal(v_tx.payment_id);
    END IF;

    RETURN pg_catalog.jsonb_build_object(
      'applied', true,
      'already_paid', v_was_already_paid,
      'renewal_applied', v_renewal_applied,
      'payment_id', v_tx.payment_id,
      'tenant_id', v_tx.tenant_id,
      'property_id', v_invoice.property_id,
      'billing_period', v_invoice.billing_period,
      'amount_due', v_invoice.amount_due,
      'status', 'success'
    );
  END IF;

  -- Non-success terminal/intermediate transition
  UPDATE public.payment_transactions
     SET status = p_status,
         gateway_reference = COALESCE(NULLIF(pg_catalog.btrim(p_gateway_reference), ''), gateway_reference),
         updated_at = v_now
   WHERE id = v_tx.id;

  RETURN pg_catalog.jsonb_build_object(
    'applied', true,
    'already_paid', false,
    'renewal_applied', false,
    'payment_id', v_tx.payment_id,
    'tenant_id', v_tx.tenant_id,
    'property_id', v_invoice.property_id,
    'billing_period', v_invoice.billing_period,
    'amount_due', v_invoice.amount_due,
    'status', p_status
  );
END;
$$;

REVOKE ALL ON FUNCTION public.settle_payment_transaction(VARCHAR, VARCHAR, VARCHAR, NUMERIC, BOOLEAN)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.settle_payment_transaction(VARCHAR, VARCHAR, VARCHAR, NUMERIC, BOOLEAN)
  TO service_role;
