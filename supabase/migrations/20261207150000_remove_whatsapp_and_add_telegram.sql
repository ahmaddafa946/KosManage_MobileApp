-- ============================================================================
-- Migration: Remove legacy WhatsApp database objects & add Telegram Bot tables
-- ============================================================================
-- 1. Preserves historical WhatsApp migration files while safely dropping
--    unused WhatsApp-only triggers, functions, tables, and payment columns.
-- 2. Preserves all core KosManage tables and user/payment data intact.
-- 3. Creates Telegram integration tables with strict RLS:
--      - public.user_telegram_connections
--      - public.telegram_link_tokens
--      - public.user_notification_preferences
--      - public.telegram_notification_outbox
-- ============================================================================

-- ----------------------------------------------------------------------------
-- PART 1: CLEAN UP LEGACY WHATSAPP-ONLY DATABASE OBJECTS
-- ----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_tenants_phone_change_consent ON public.tenants;

DROP FUNCTION IF EXISTS public.invalidate_whatsapp_consent_on_phone_change();

DO $$
DECLARE
  fn_record RECORD;
BEGIN
  FOR fn_record IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'generate_whatsapp_billing_drafts',
        'get_due_whatsapp_payment_reminders'
      )
  LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS %s CASCADE', fn_record.sig);
  END LOOP;
END $$;

DROP TABLE IF EXISTS public.whatsapp_message_logs CASCADE;
DROP TABLE IF EXISTS public.billing_notifications CASCADE;
DROP TABLE IF EXISTS public.whatsapp_consents CASCADE;

ALTER TABLE public.payments
  DROP COLUMN IF EXISTS whatsapp_delivery_status,
  DROP COLUMN IF EXISTS whatsapp_last_sent_at;

-- ----------------------------------------------------------------------------
-- PART 2: TELEGRAM CONNECTIONS TABLE
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_telegram_connections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
  telegram_chat_id TEXT NOT NULL UNIQUE,
  telegram_username TEXT,
  telegram_first_name TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  is_blocked BOOLEAN NOT NULL DEFAULT false,
  linked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_telegram_connections_user_id
  ON public.user_telegram_connections(user_id);

CREATE INDEX IF NOT EXISTS idx_user_telegram_connections_chat_id
  ON public.user_telegram_connections(telegram_chat_id);

ALTER TABLE public.user_telegram_connections ENABLE ROW LEVEL SECURITY;

-- Users can only READ their own Telegram connection.
-- INSERT / UPDATE / DELETE are strictly performed by Edge Functions (service_role)
-- so no user can spoof or hijack another user's telegram_chat_id.
DROP POLICY IF EXISTS "users_read_own_telegram_connection" ON public.user_telegram_connections;
CREATE POLICY "users_read_own_telegram_connection"
  ON public.user_telegram_connections
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- PART 3: TELEGRAM ONE-TIME LINK TOKENS (HASHED, SHORT-LIVED, SERVICE-ROLE ONLY)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.telegram_link_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE,
  expires_at TIMESTAMPTZ NOT NULL,
  used_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_telegram_link_tokens_user_id
  ON public.telegram_link_tokens(user_id);

CREATE INDEX IF NOT EXISTS idx_telegram_link_tokens_expires_at
  ON public.telegram_link_tokens(expires_at);

ALTER TABLE public.telegram_link_tokens ENABLE ROW LEVEL SECURITY;

-- No policies for anon/authenticated: strictly service_role via Edge Functions.

-- ----------------------------------------------------------------------------
-- PART 4: UNIFIED NOTIFICATION PREFERENCES (SHARED ACROSS WEB & MOBILE)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_notification_preferences (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  telegram_enabled BOOLEAN NOT NULL DEFAULT true,
  notify_payments BOOLEAN NOT NULL DEFAULT true,
  notify_billing BOOLEAN NOT NULL DEFAULT true,
  notify_maintenance BOOLEAN NOT NULL DEFAULT true,
  notify_lease BOOLEAN NOT NULL DEFAULT true,
  notify_finance_summary BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.user_notification_preferences ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_select_own_notification_preferences" ON public.user_notification_preferences;
CREATE POLICY "users_select_own_notification_preferences"
  ON public.user_notification_preferences
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "users_insert_own_notification_preferences" ON public.user_notification_preferences;
CREATE POLICY "users_insert_own_notification_preferences"
  ON public.user_notification_preferences
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "users_update_own_notification_preferences" ON public.user_notification_preferences;
CREATE POLICY "users_update_own_notification_preferences"
  ON public.user_notification_preferences
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- PART 5: TELEGRAM NOTIFICATION OUTBOX (DEDUPLICATION & RETRY TRACKING)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.telegram_notification_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  event_type VARCHAR(60) NOT NULL,
  dedupe_key TEXT NOT NULL UNIQUE,
  payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  status VARCHAR(20) NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sent', 'failed', 'skipped')),
  telegram_message_id BIGINT,
  retry_count INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  sent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_telegram_outbox_user_created
  ON public.telegram_notification_outbox(user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_telegram_outbox_status_retry
  ON public.telegram_notification_outbox(status, retry_count)
  WHERE status IN ('pending', 'failed');

ALTER TABLE public.telegram_notification_outbox ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_read_own_telegram_outbox" ON public.telegram_notification_outbox;
CREATE POLICY "users_read_own_telegram_outbox"
  ON public.telegram_notification_outbox
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- PART 6: EXPLICIT ROLE PRIVILEGES
-- ----------------------------------------------------------------------------
REVOKE ALL ON public.user_telegram_connections FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.user_telegram_connections TO authenticated;
GRANT ALL ON public.user_telegram_connections TO service_role;

REVOKE ALL ON public.telegram_link_tokens FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.telegram_link_tokens TO service_role;

REVOKE ALL ON public.user_notification_preferences FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.user_notification_preferences TO authenticated;
GRANT ALL ON public.user_notification_preferences TO service_role;

REVOKE ALL ON public.telegram_notification_outbox FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.telegram_notification_outbox TO authenticated;
GRANT ALL ON public.telegram_notification_outbox TO service_role;
