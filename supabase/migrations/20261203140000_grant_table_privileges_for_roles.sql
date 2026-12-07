-- ============================================================================
-- MIGRATION: Explicit Table & Sequence Privileges for Supabase Roles
-- Version: 20261203140000
-- Date: 2026-12-03
-- Description:
--   On fresh Supabase PostgreSQL 17 projects, tables created via CLI `db push`
--   may lack explicit SELECT/INSERT/UPDATE/DELETE privileges for `service_role`
--   and `authenticated`. Without these grants, Edge Functions (`service_role`)
--   and PostgREST clients (`authenticated`) fail with SQLSTATE 42501
--   ("permission denied for table ...").
--
--   Security:
--   - RLS remains ENABLED on every table (policies remain the row-level gate).
--   - `anon` receives NO table privileges on application tables.
--   - `payment_webhook_events` remains `service_role`-only (no `authenticated` grants).
--   - Server-owned ledgers (`payment_transactions`, `rental_renewals`,
--     `whatsapp_consents`, `billing_notifications`, `whatsapp_message_logs`)
--     grant SELECT-only to `authenticated` (all mutations via Edge Functions).
-- ============================================================================

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Full server-side privileges for Edge Functions (service_role)
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO service_role;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO service_role;

-- Core application tables (row-level access enforced by RLS policies)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.profiles,
  public.properties,
  public.rooms,
  public.tenants,
  public.payments,
  public.facilities,
  public.room_facilities,
  public.device_tokens
  TO authenticated;

GRANT SELECT, INSERT, UPDATE ON TABLE
  public.maintenance_reports
  TO authenticated;

GRANT SELECT, UPDATE ON TABLE
  public.notifications
  TO authenticated;

-- Server-owned ledger & WhatsApp audit tables: read-only for authenticated
GRANT SELECT ON TABLE
  public.payment_transactions,
  public.rental_renewals,
  public.whatsapp_consents,
  public.billing_notifications,
  public.whatsapp_message_logs
  TO authenticated;

-- payment_webhook_events: strictly service_role only
REVOKE ALL ON TABLE public.payment_webhook_events FROM PUBLIC, anon, authenticated;

GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
