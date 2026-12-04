-- ============================================================================
-- MIGRATION: WhatsApp Billing Bot Foundation, Consent, Logs & Reminders
-- Version: 1.0.0
-- Date: 2026-11-29
-- Description:
--   1. Additively extends public.payments (canonical invoice table) with
--      billing_approval_status, whatsapp_delivery_status, and timestamps
--      WITHOUT breaking existing payment flows or retrofitting legacy rows
--      as drafts (existing rows remain 'not_required').
--   2. Creates public.whatsapp_consents with phone re-consent trigger guard.
--   3. Creates public.billing_notifications with anti-duplicate reminder index.
--   4. Creates public.whatsapp_message_logs with webhook idempotency index.
--   5. Enforces strict Row Level Security (RLS) for Owner & Service Role.
--   6. Adds idempotent draft billing generator & Asia/Jakarta reminder finder.
-- ============================================================================

-- ============================================================================
-- 1. ADDITIVE EXTENSION ON public.payments (Canonical Invoice Table)
-- ============================================================================
-- NOTE: Default is 'not_required' so existing/legacy payment records are NOT
-- automatically treated as WhatsApp Billing drafts. New invoices created via
-- WhatsApp Billing explicitly set billing_approval_status = 'draft'.

ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS billing_approval_status VARCHAR(30) NOT NULL DEFAULT 'not_required',
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS whatsapp_delivery_status VARCHAR(30) NOT NULL DEFAULT 'not_sent',
  ADD COLUMN IF NOT EXISTS whatsapp_last_sent_at TIMESTAMPTZ;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'chk_payments_billing_approval_status'
  ) THEN
    ALTER TABLE public.payments
      ADD CONSTRAINT chk_payments_billing_approval_status
      CHECK (billing_approval_status IN ('not_required', 'draft', 'approved', 'cancelled'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'chk_payments_whatsapp_delivery_status'
  ) THEN
    ALTER TABLE public.payments
      ADD CONSTRAINT chk_payments_whatsapp_delivery_status
      CHECK (whatsapp_delivery_status IN ('not_sent', 'queued', 'sent', 'delivered', 'read', 'failed'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_payments_property_approval
  ON public.payments (property_id, billing_approval_status, status);

CREATE INDEX IF NOT EXISTS idx_payments_property_wa_delivery
  ON public.payments (property_id, whatsapp_delivery_status);

-- ============================================================================
-- 2. CREATE public.whatsapp_consents TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.whatsapp_consents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  property_id UUID NOT NULL REFERENCES public.properties(id) ON DELETE CASCADE,
  tenant_id UUID NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  phone_number VARCHAR(30) NOT NULL,
  consent_status VARCHAR(20) NOT NULL DEFAULT 'pending',
  consent_source VARCHAR(50),
  consented_at TIMESTAMPTZ,
  opted_out_at TIMESTAMPTZ,
  opt_out_reason TEXT,
  recorded_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT uq_whatsapp_consents_tenant UNIQUE (tenant_id),
  CONSTRAINT chk_whatsapp_consents_status
    CHECK (consent_status IN ('pending', 'opted_in', 'opted_out')),
  CONSTRAINT chk_whatsapp_consents_source
    CHECK (
      consent_source IS NULL OR consent_source IN (
        'signed_lease_agreement',
        'whatsapp_inbound_keyword',
        'written_onboarding_form'
      )
    ),
  CONSTRAINT chk_whatsapp_consents_opted_in_requires_meta
    CHECK (
      consent_status <> 'opted_in'
      OR (
        consented_at IS NOT NULL
        AND consent_source IS NOT NULL
        AND length(trim(phone_number)) >= 10
        AND length(trim(COALESCE(notes, ''))) >= 10
      )
    )
);

CREATE INDEX IF NOT EXISTS idx_whatsapp_consents_property
  ON public.whatsapp_consents (property_id, consent_status);

-- Ensure constraints are up-to-date even on re-runs
ALTER TABLE public.whatsapp_consents
  DROP CONSTRAINT IF EXISTS chk_whatsapp_consents_source,
  ADD CONSTRAINT chk_whatsapp_consents_source
    CHECK (
      consent_source IS NULL OR consent_source IN (
        'signed_lease_agreement',
        'whatsapp_inbound_keyword',
        'written_onboarding_form'
      )
    ),
  DROP CONSTRAINT IF EXISTS chk_whatsapp_consents_opted_in_requires_meta,
  ADD CONSTRAINT chk_whatsapp_consents_opted_in_requires_meta
    CHECK (
      consent_status <> 'opted_in'
      OR (
        consented_at IS NOT NULL
        AND consent_source IS NOT NULL
        AND length(trim(phone_number)) >= 10
        AND length(trim(COALESCE(notes, ''))) >= 10
      )
    );

CREATE INDEX IF NOT EXISTS idx_whatsapp_consents_phone
  ON public.whatsapp_consents (phone_number);

-- Trigger: If tenant's phone number changes in public.tenants, invalidate active
-- WhatsApp consent back to 'pending' so the new number must be re-validated and
-- re-consented before receiving messages.
CREATE OR REPLACE FUNCTION public.invalidate_whatsapp_consent_on_phone_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.phone IS DISTINCT FROM OLD.phone THEN
    UPDATE public.whatsapp_consents
    SET consent_status = 'pending',
        consented_at = NULL,
        consent_source = NULL,
        phone_number = COALESCE(NEW.phone, ''),
        notes = 'Nomor WhatsApp berubah; memerlukan validasi dan persetujuan ulang.',
        updated_at = NOW()
    WHERE tenant_id = NEW.id
      AND consent_status = 'opted_in';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_tenants_phone_change_consent ON public.tenants;
CREATE TRIGGER trg_tenants_phone_change_consent
  AFTER UPDATE OF phone ON public.tenants
  FOR EACH ROW
  EXECUTE FUNCTION public.invalidate_whatsapp_consent_on_phone_change();

-- ============================================================================
-- 3. CREATE public.billing_notifications TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.billing_notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  property_id UUID NOT NULL REFERENCES public.properties(id) ON DELETE CASCADE,
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE CASCADE,
  tenant_id UUID NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  notification_type VARCHAR(40) NOT NULL,
  billing_period VARCHAR(20) NOT NULL,
  recipient_phone VARCHAR(30) NOT NULL,
  template_name VARCHAR(100) NOT NULL,
  message_body TEXT NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'queued',
  wamid VARCHAR(150),
  error_code VARCHAR(50),
  error_message TEXT,
  retry_count INTEGER NOT NULL DEFAULT 0,
  sent_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  sent_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  read_at TIMESTAMPTZ,
  failed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT chk_billing_notifications_type
    CHECK (notification_type IN (
      'initial_invoice',
      'reminder_before_due',
      'reminder_on_due',
      'reminder_overdue'
    )),
  CONSTRAINT chk_billing_notifications_status
    CHECK (status IN ('queued', 'sent', 'delivered', 'read', 'failed'))
);

CREATE INDEX IF NOT EXISTS idx_billing_notif_payment
  ON public.billing_notifications (payment_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_billing_notif_property_status
  ON public.billing_notifications (property_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_billing_notif_wamid
  ON public.billing_notifications (wamid)
  WHERE wamid IS NOT NULL;

-- Anti-duplicate reminder guard: a specific reminder type (D-3, D-0, D+3) can
-- only be active/succeeded ONCE per invoice (payment_id). Failed reminders do
-- not block retry.
CREATE UNIQUE INDEX IF NOT EXISTS uq_billing_notif_reminder_once
  ON public.billing_notifications (payment_id, notification_type)
  WHERE notification_type IN ('reminder_before_due', 'reminder_on_due', 'reminder_overdue')
    AND status IN ('queued', 'sent', 'delivered', 'read');

-- ============================================================================
-- 4. CREATE public.whatsapp_message_logs TABLE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.whatsapp_message_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  billing_notification_id UUID REFERENCES public.billing_notifications(id) ON DELETE SET NULL,
  wamid VARCHAR(150) NOT NULL,
  webhook_event_id VARCHAR(150),
  direction VARCHAR(20) NOT NULL DEFAULT 'inbound_webhook',
  delivery_status VARCHAR(30) NOT NULL,
  recipient_phone VARCHAR(30),
  error_code VARCHAR(50),
  error_message TEXT,
  signature_verified BOOLEAN NOT NULL DEFAULT false,
  raw_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  processed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT chk_whatsapp_message_logs_direction
    CHECK (direction IN ('outbound_api', 'inbound_webhook')),
  CONSTRAINT chk_whatsapp_message_logs_status
    CHECK (delivery_status IN ('queued', 'sent', 'delivered', 'read', 'failed', 'opt_out_inbound')),
  CONSTRAINT uq_whatsapp_message_logs_wamid_status
    UNIQUE (wamid, delivery_status)
);

CREATE INDEX IF NOT EXISTS idx_wa_msg_logs_notification
  ON public.whatsapp_message_logs (billing_notification_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_wa_msg_logs_wamid
  ON public.whatsapp_message_logs (wamid);

-- ============================================================================
-- 5. ENABLE ROW LEVEL SECURITY & POLICIES
-- ============================================================================
ALTER TABLE public.whatsapp_consents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.billing_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whatsapp_message_logs ENABLE ROW LEVEL SECURITY;

-- whatsapp_consents: Owner can read consents for their properties; Tenant can read own consent
DROP POLICY IF EXISTS wa_consents_owner_select ON public.whatsapp_consents;
CREATE POLICY wa_consents_owner_select ON public.whatsapp_consents
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.properties prop
    WHERE prop.id = whatsapp_consents.property_id
      AND prop.owner_id = (SELECT auth.uid())
  )
);

DROP POLICY IF EXISTS wa_consents_tenant_select ON public.whatsapp_consents;
CREATE POLICY wa_consents_tenant_select ON public.whatsapp_consents
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.tenants t
    WHERE t.id = whatsapp_consents.tenant_id
      AND t.profile_id = (SELECT auth.uid())
  )
);

-- billing_notifications: Owner can read notifications for their properties; Tenant can read own
DROP POLICY IF EXISTS billing_notif_owner_select ON public.billing_notifications;
CREATE POLICY billing_notif_owner_select ON public.billing_notifications
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.properties prop
    WHERE prop.id = billing_notifications.property_id
      AND prop.owner_id = (SELECT auth.uid())
  )
);

DROP POLICY IF EXISTS billing_notif_tenant_select ON public.billing_notifications;
CREATE POLICY billing_notif_tenant_select ON public.billing_notifications
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.tenants t
    WHERE t.id = billing_notifications.tenant_id
      AND t.profile_id = (SELECT auth.uid())
  )
);

-- whatsapp_message_logs: Owner can read logs linked to their property's notifications
DROP POLICY IF EXISTS wa_msg_logs_owner_select ON public.whatsapp_message_logs;
CREATE POLICY wa_msg_logs_owner_select ON public.whatsapp_message_logs
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.billing_notifications bn
    JOIN public.properties prop ON prop.id = bn.property_id
    WHERE bn.id = whatsapp_message_logs.billing_notification_id
      AND prop.owner_id = (SELECT auth.uid())
  )
);

-- Service role full access for Edge Functions
DROP POLICY IF EXISTS wa_consents_service_role ON public.whatsapp_consents;
CREATE POLICY wa_consents_service_role ON public.whatsapp_consents
FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS billing_notif_service_role ON public.billing_notifications;
CREATE POLICY billing_notif_service_role ON public.billing_notifications
FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS wa_msg_logs_service_role ON public.whatsapp_message_logs;
CREATE POLICY wa_msg_logs_service_role ON public.whatsapp_message_logs
FOR ALL TO service_role USING (true) WITH CHECK (true);

-- ============================================================================
-- 6. STORED PROCEDURE: generate_whatsapp_billing_drafts(p_property_id, p_billing_period)
-- ============================================================================
-- Generates draft invoices explicitly with billing_approval_status = 'draft'
-- for active tenants in the property who do not yet have an invoice for p_billing_period.
CREATE OR REPLACE FUNCTION public.generate_whatsapp_billing_drafts(
  p_property_id UUID,
  p_billing_period VARCHAR(20) DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_tenant RECORD;
  v_now_jkt DATE := (NOW() AT TIME ZONE 'Asia/Jakarta')::date;
  v_period VARCHAR(20);
  v_period_start DATE;
  v_period_end DATE;
  v_due_date DATE;
  v_count INTEGER := 0;
BEGIN
  v_period := COALESCE(NULLIF(trim(p_billing_period), ''), pg_catalog.to_char(v_now_jkt, 'YYYY-MM'));
  v_period_start := pg_catalog.to_date(v_period || '-01', 'YYYY-MM-DD');
  v_period_end := (v_period_start + INTERVAL '1 month' - INTERVAL '1 day')::date;

  FOR v_tenant IN
    SELECT t.id AS tenant_id, t.property_id, t.room_id, t.rent_price, t.start_date, t.end_date,
           r.price AS room_price
    FROM public.tenants t
    LEFT JOIN public.rooms r ON r.id = t.room_id
    WHERE t.property_id = p_property_id
      AND t.status = 'active'
  LOOP
    v_due_date := COALESCE(v_tenant.end_date, v_period_start);

    INSERT INTO public.payments (
      property_id,
      tenant_id,
      room_id,
      invoice_number,
      billing_period,
      period_start,
      period_end,
      due_date,
      amount_due,
      amount_paid,
      status,
      billing_approval_status,
      whatsapp_delivery_status,
      is_renewal
    )
    VALUES (
      v_tenant.property_id,
      v_tenant.tenant_id,
      v_tenant.room_id,
      'INV/' || pg_catalog.replace(v_period, '-', '') || '/' ||
        pg_catalog.upper(pg_catalog.substr(v_tenant.tenant_id::text, 1, 6)),
      v_period,
      v_period_start,
      v_period_end,
      v_due_date,
      COALESCE(NULLIF(v_tenant.rent_price, 0), v_tenant.room_price, 0),
      0,
      'unpaid',
      'draft',
      'not_sent',
      true
    )
    ON CONFLICT (tenant_id, billing_period) DO UPDATE
      SET billing_approval_status = 'draft',
          invoice_number = COALESCE(
            public.payments.invoice_number,
            EXCLUDED.invoice_number
          ),
          period_start = COALESCE(public.payments.period_start, EXCLUDED.period_start),
          period_end = COALESCE(public.payments.period_end, EXCLUDED.period_end),
          updated_at = NOW()
      WHERE public.payments.billing_approval_status = 'not_required'
        AND public.payments.status <> 'paid'
        AND public.payments.whatsapp_delivery_status = 'not_sent';

    IF FOUND THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;

  RETURN v_count;
END;
$$;

-- ============================================================================
-- 7. STORED PROCEDURE: get_due_whatsapp_payment_reminders(p_property_id, p_as_of)
-- ============================================================================
-- Evaluates unpaid/overdue/partial invoices that are approved, belong to an
-- opted-in tenant, and match D-3 (before due), D-0 (on due), or D+3 (overdue)
-- in Asia/Jakarta timezone without having already received that reminder type.
CREATE OR REPLACE FUNCTION public.get_due_whatsapp_payment_reminders(
  p_property_id UUID DEFAULT NULL,
  p_as_of DATE DEFAULT NULL
)
RETURNS TABLE (
  payment_id UUID,
  property_id UUID,
  tenant_id UUID,
  tenant_name TEXT,
  room_number TEXT,
  phone_number VARCHAR(30),
  billing_period VARCHAR(20),
  amount_due NUMERIC,
  amount_paid NUMERIC,
  remaining_amount NUMERIC,
  due_date DATE,
  reminder_type VARCHAR(40)
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_today DATE := COALESCE(p_as_of, (NOW() AT TIME ZONE 'Asia/Jakarta')::date);
BEGIN
  RETURN QUERY
  SELECT
    p.id AS payment_id,
    p.property_id,
    p.tenant_id,
    t.name::text AS tenant_name,
    COALESCE(r.room_number::text, '-') AS room_number,
    wc.phone_number,
    p.billing_period::varchar(20),
    p.amount_due,
    p.amount_paid,
    (p.amount_due - p.amount_paid) AS remaining_amount,
    p.due_date,
    CASE
      WHEN p.due_date = (v_today + INTERVAL '3 days')::date THEN 'reminder_before_due'::varchar(40)
      WHEN p.due_date = v_today THEN 'reminder_on_due'::varchar(40)
      WHEN p.due_date = (v_today - INTERVAL '3 days')::date THEN 'reminder_overdue'::varchar(40)
    END AS reminder_type
  FROM public.payments p
  JOIN public.tenants t ON t.id = p.tenant_id
  LEFT JOIN public.rooms r ON r.id = p.room_id
  JOIN public.whatsapp_consents wc ON wc.tenant_id = p.tenant_id
  WHERE (p_property_id IS NULL OR p.property_id = p_property_id)
    AND p.status IN ('unpaid', 'partial', 'overdue')
    AND (p.amount_due - p.amount_paid) > 0
    AND p.billing_approval_status = 'approved'
    AND t.status = 'active'
    AND wc.consent_status = 'opted_in'
    AND p.due_date IN (
      (v_today + INTERVAL '3 days')::date,
      v_today,
      (v_today - INTERVAL '3 days')::date
    )
    AND NOT EXISTS (
      SELECT 1
      FROM public.billing_notifications bn
      WHERE bn.payment_id = p.id
        AND bn.notification_type = (
          CASE
            WHEN p.due_date = (v_today + INTERVAL '3 days')::date THEN 'reminder_before_due'
            WHEN p.due_date = v_today THEN 'reminder_on_due'
            WHEN p.due_date = (v_today - INTERVAL '3 days')::date THEN 'reminder_overdue'
          END
        )
        AND bn.status IN ('queued', 'sent', 'delivered', 'read')
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.generate_whatsapp_billing_drafts(UUID, VARCHAR) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.get_due_whatsapp_payment_reminders(UUID, DATE) FROM PUBLIC, anon, authenticated;

-- Add new tables to supabase_realtime publication so Owner UI refreshes on insert
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.whatsapp_consents;
    EXCEPTION WHEN duplicate_object THEN NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.billing_notifications;
    EXCEPTION WHEN duplicate_object THEN NULL;
    END;
  END IF;
END $$;

-- ============================================================================
-- 8. pg_cron SCHEDULE FOR AUTOMATIC REMINDERS (Asia/Jakarta Timezone)
-- ============================================================================
-- Automatically registers the daily 09:00 WIB (02:00 UTC) payment reminder cron job
-- if pg_cron and pg_net extensions are available in the database.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron')
     AND EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    PERFORM cron.schedule(
      'whatsapp-daily-payment-reminders-wib',
      '0 2 * * *', -- 09:00 Asia/Jakarta (UTC+7)
      $cron$
      SELECT net.http_post(
        url := COALESCE(current_setting('app.settings.supabase_url', true), 'http://kong:8000') || '/functions/v1/whatsapp-billing',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer ' || COALESCE(current_setting('app.settings.service_role_key', true), ''),
          'X-Cron-Secret', COALESCE(current_setting('app.settings.whatsapp_cron_secret', true), '')
        ),
        body := '{"action": "run_scheduled_reminders"}'::jsonb
      );
      $cron$
    );
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'pg_cron / pg_net schedule registration skipped: %', SQLERRM;
END $$;
