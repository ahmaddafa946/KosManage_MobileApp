-- ============================================================================
-- KosManage Phase 1 Audit: Tenant Room/Property Read RLS, Role Guard & Hardening
-- Migration: 20261201000000_tenant_room_property_rls_and_hardening.sql
--
-- STATUS: RECOMMENDED ADDITIVE MIGRATION (Review before applying to production).
-- ZERO destructive statements: no DROP TABLE, DROP COLUMN, TRUNCATE, or RLS disable.
--
-- Fixes identified during Phase 1 Security & RLS Audit:
--   1. public.rooms lacked a tenant SELECT policy, causing tenant room joins,
--      room_facilities/facilities tenant policies, and maintenance_reports
--      integrity trigger (SECURITY INVOKER) to fail or return NULL for tenants.
--   2. public.properties lacked a narrow tenant SELECT policy for the property
--      actively occupied by the tenant (needed for Kos name & address display).
--   3. public.guard_profile_role_change previously permitted authenticated
--      self-updates from 'owner' -> 'tenant' via PostgREST; hardened so JWT
--      application sessions ('authenticated' / 'anon') cannot alter role or id.
--   4. public.rooms lacked a BEFORE UPDATE status guard when an active tenant
--      occupies the room (FR-023 / Business Rule 11).
--   5. Pins search_path = '' on legacy v1 functions flagged by Security Advisor.
-- ============================================================================

create schema if not exists private;

-- ---------------------------------------------------------------------------
-- 1. Hardened private helpers for active tenant room & property read scope
-- ---------------------------------------------------------------------------
create or replace function private.is_tenant_of_room(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and p_room_id is not null
    and exists (
      select 1
        from public.tenants t
       where t.room_id = p_room_id
         and t.status = 'active'
         and t.profile_id = auth.uid()
    );
$$;

revoke all on function private.is_tenant_of_room(uuid) from public, anon, authenticated, service_role;
grant execute on function private.is_tenant_of_room(uuid) to authenticated, service_role;

create or replace function private.is_tenant_of_property(p_property_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and p_property_id is not null
    and exists (
      select 1
        from public.tenants t
       where t.property_id = p_property_id
         and t.status = 'active'
         and t.profile_id = auth.uid()
    );
$$;

revoke all on function private.is_tenant_of_property(uuid) from public, anon, authenticated, service_role;
grant execute on function private.is_tenant_of_property(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Tenant SELECT policies on rooms & properties (active occupancy only)
-- ---------------------------------------------------------------------------
drop policy if exists rooms_select_own_tenant on public.rooms;
drop policy if exists rooms_select_tenant on public.rooms;
create policy rooms_select_tenant on public.rooms
  for select to authenticated
  using ((select private.is_tenant_of_room(id)));

drop policy if exists properties_select_tenant on public.properties;
create policy properties_select_tenant on public.properties
  for select to authenticated
  using ((select private.is_tenant_of_property(id)));

-- ---------------------------------------------------------------------------
-- 3. Harden profiles role & id immutability against client Data API updates
-- ---------------------------------------------------------------------------
create or replace function public.guard_profile_role_change()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.id is distinct from old.id then
    raise exception 'Profile id change not allowed';
  end if;

  if new.role is distinct from old.role then
    -- Block any role mutation from client JWT roles (authenticated / anon).
    -- Controlled administrative/service_role provisioning remains permitted.
    if current_user in ('authenticated', 'anon') then
      raise exception 'Role change not allowed';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.guard_profile_role_change() from public, anon, authenticated, service_role;

drop trigger if exists profiles_guard_role_change on public.profiles;
create trigger profiles_guard_role_change
  before update on public.profiles
  for each row execute function public.guard_profile_role_change();

-- ---------------------------------------------------------------------------
-- 4. Guard rooms.status so occupied rooms with active tenants stay 'occupied'
-- ---------------------------------------------------------------------------
create or replace function public.guard_room_status_with_active_tenant()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.status <> 'occupied' and exists (
    select 1
      from public.tenants t
     where t.room_id = new.id
       and t.status = 'active'
  ) then
    raise exception 'Cannot change status of a room with an active tenant';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_room_status_with_active_tenant() from public, anon, authenticated, service_role;

drop trigger if exists rooms_guard_occupied_status on public.rooms;
create trigger rooms_guard_occupied_status
  before update of status on public.rooms
  for each row execute function public.guard_room_status_with_active_tenant();

-- ---------------------------------------------------------------------------
-- 5. Pin search_path = '' on v1 trigger/helper functions (Security Advisor)
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.compute_payment_status(
  p_amount_due numeric,
  p_amount_paid numeric,
  p_due_date date,
  p_as_of date default current_date
)
returns text
language plpgsql
immutable
security invoker
set search_path = ''
as $$
begin
  if p_amount_paid >= p_amount_due then
    return 'paid';
  elsif p_as_of > p_due_date then
    return 'overdue';
  elsif p_amount_paid > 0 then
    return 'partial';
  else
    return 'unpaid';
  end if;
end;
$$;

create or replace function public.payments_set_status()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.status := public.compute_payment_status(
    new.amount_due,
    new.amount_paid,
    new.due_date,
    current_date
  );
  return new;
end;
$$;

create or replace function public.prevent_delete_occupied_room()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.tenants t
    where t.room_id = old.id and t.status = 'active'
  ) then
    raise exception 'Cannot delete a room with an active tenant';
  end if;
  return old;
end;
$$;

create or replace function public.validate_payment_relations()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_tenant public.tenants%rowtype;
begin
  select * into v_tenant from public.tenants where id = new.tenant_id;
  if not found then
    raise exception 'Tenant not found';
  end if;
  if v_tenant.property_id <> new.property_id then
    raise exception 'Payment property_id must match tenant.property_id';
  end if;
  if new.room_id is null then
    new.room_id := v_tenant.room_id;
  end if;
  return new;
end;
$$;

create or replace function public.sync_room_occupancy_from_tenant()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_old_room_id uuid;
begin
  if tg_op = 'DELETE' then
    v_old_room_id := old.room_id;
    if v_old_room_id is not null then
      if not exists (
        select 1 from public.tenants t
        where t.room_id = v_old_room_id and t.status = 'active'
      ) then
        update public.rooms r
        set status = 'available', updated_at = now()
        where r.id = v_old_room_id
          and r.status = 'occupied';
      end if;
    end if;
    return old;
  end if;

  v_old_room_id := case when tg_op = 'UPDATE' then old.room_id else null end;

  if new.status = 'active' then
    if new.room_id is null then
      raise exception 'Active tenant must have a room';
    end if;

    select * into v_room from public.rooms where id = new.room_id for update;
    if not found then
      raise exception 'Room not found';
    end if;

    if v_room.property_id <> new.property_id then
      raise exception 'Tenant property_id must match room.property_id';
    end if;

    if v_room.status = 'maintenance' then
      raise exception 'Cannot assign tenant to a room in maintenance';
    end if;

    update public.rooms
    set status = 'occupied', updated_at = now()
    where id = new.room_id;
  end if;

  if tg_op = 'UPDATE'
     and v_old_room_id is not null
     and (
       v_old_room_id is distinct from new.room_id
       or new.status = 'inactive'
       or (old.status = 'active' and new.status <> 'active')
     )
  then
    if not exists (
      select 1 from public.tenants t
      where t.room_id = v_old_room_id
        and t.status = 'active'
        and t.id <> new.id
    ) then
      update public.rooms r
      set status = 'available', updated_at = now()
      where r.id = v_old_room_id
        and r.status = 'occupied';
    end if;
  end if;

  return new;
end;
$$;

notify pgrst, 'reload schema';
