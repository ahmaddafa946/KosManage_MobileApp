-- ============================================================================
-- KosManage Security Hardening Migration
-- Migration: 20261203000000_harden_properties_insert_and_revoke_simulated_payment.sql
--
-- STATUS: ADDITIVE SECURITY HARDENING (Review & test on staging before production).
-- ZERO destructive statements: no DROP TABLE, DROP COLUMN, TRUNCATE, DELETE,
-- or RLS disable. All existing payment history is preserved intact.
--
-- Fixes addressed:
--   1. public.properties INSERT/UPDATE/DELETE policies previously checked only
--      `owner_id = auth.uid()` without verifying `profiles.role = 'owner'`,
--      allowing a Tenant JWT to create a property directly via PostgREST.
--   2. public.start_simulated_payment(uuid, text) was SECURITY DEFINER with
--      EXECUTE granted to `authenticated`, allowing any linked Tenant to mark
--      their own bill as `paid` without Owner verification or gateway settlement.
-- ============================================================================

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 1. Hardened private helper: verifies caller has an existing 'owner' profile
--    Uses SECURITY DEFINER + search_path = '' in private schema to avoid
--    RLS recursion on public.profiles and prevent Data API exposure.
-- ---------------------------------------------------------------------------
create or replace function private.is_owner_profile()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and exists (
      select 1
        from public.profiles p
       where p.id = auth.uid()
         and p.role = 'owner'
    );
$$;

revoke all on function private.is_owner_profile() from public, anon, authenticated, service_role;
grant execute on function private.is_owner_profile() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Harden public.properties mutation policies to require valid owner role
--    - Owner A / Owner B (role = 'owner'): allowed for own rows only
--    - Tenant A / Tenant B (role = 'tenant'): denied
--    - Missing profile or invalid role: denied
-- ---------------------------------------------------------------------------
drop policy if exists properties_insert_own on public.properties;
create policy properties_insert_own on public.properties
  for insert to authenticated
  with check (
    owner_id = auth.uid()
    and (select private.is_owner_profile())
  );

drop policy if exists properties_update_own on public.properties;
create policy properties_update_own on public.properties
  for update to authenticated
  using (
    owner_id = auth.uid()
    and (select private.is_owner_profile())
  )
  with check (
    owner_id = auth.uid()
    and (select private.is_owner_profile())
  );

drop policy if exists properties_delete_own on public.properties;
create policy properties_delete_own on public.properties
  for delete to authenticated
  using (
    owner_id = auth.uid()
    and (select private.is_owner_profile())
  );

-- ---------------------------------------------------------------------------
-- 3. Disable & revoke public.start_simulated_payment(uuid, text)
--    Tenants must never self-mark bills as paid via client simulation.
--    All settlements must flow through authoritative Owner verification or
--    server-verified payment gateway webhooks.
-- ---------------------------------------------------------------------------
create or replace function public.start_simulated_payment(
  p_payment_id uuid,
  p_payment_method text
)
returns public.payments
language plpgsql
security invoker
set search_path = ''
as $$
begin
  raise exception 'Simulated payment self-settlement is disabled. Payments must be verified by property owner or authoritative server settlement.';
end;
$$;

revoke all on function public.start_simulated_payment(uuid, text) from public, anon, authenticated, service_role;

-- Refresh PostgREST schema cache so revoked RPC is removed from Data API.
notify pgrst, 'reload schema';

-- ---------------------------------------------------------------------------
-- Staging verification queries (read-only)
-- ---------------------------------------------------------------------------
-- 1. Verify properties policies reference private.is_owner_profile():
--    select policyname, cmd, qual, with_check
--      from pg_policies
--     where schemaname = 'public' and tablename = 'properties'
--     order by policyname;
--
-- 2. Verify start_simulated_payment has NO execute grants for public/anon/authenticated:
--    select grantee, privilege_type
--      from information_schema.routine_privileges
--     where routine_schema = 'public' and routine_name = 'start_simulated_payment';
--    -- expect 0 rows for public, anon, authenticated
--
-- 3. Verify payment history count is unchanged:
--    select count(*) from public.payments;
