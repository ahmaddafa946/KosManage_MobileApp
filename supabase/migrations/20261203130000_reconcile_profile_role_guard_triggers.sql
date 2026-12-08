-- ============================================================================
-- MIGRATION: Reconcile Duplicate Profile Role Guard Triggers
-- Version: 20261203130000
-- Date: 2026-12-03
-- Description:
--   Resolves trigger overlap on public.profiles between:
--     1. Legacy `prevent_role_escalation` (from 20261007_tenant_isolation_hardening.sql)
--        which fired first alphabetically and unconditionally blocked ALL role
--        updates, including legitimate admin/service_role provisioning.
--     2. Hardened `profiles_guard_role_change` (from 20261201000000_tenant_room_property_rls_and_hardening.sql)
--        which blocks client JWT roles (`authenticated`, `anon`) from changing
--        role or id while permitting controlled `service_role` administration.
--
--   Additive & safe: removes only the redundant legacy trigger while keeping
--   and reinforcing `profiles_guard_role_change` as the single authoritative
--   BEFORE UPDATE guard on public.profiles.
-- ============================================================================

DROP TRIGGER IF EXISTS prevent_role_escalation ON public.profiles;

CREATE OR REPLACE FUNCTION public.guard_profile_role_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_jwt_role TEXT := NULLIF(pg_catalog.current_setting('request.jwt.claim.role', true), '');
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'Profile id change not allowed';
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    -- Block any role mutation from client JWT sessions (authenticated / anon).
    -- Controlled administrative/service_role provisioning remains permitted.
    IF current_user IN ('authenticated', 'anon')
       OR v_jwt_role IN ('authenticated', 'anon') THEN
      RAISE EXCEPTION 'Role change not allowed';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_profile_role_change()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS profiles_guard_role_change ON public.profiles;
CREATE TRIGGER profiles_guard_role_change
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_profile_role_change();
