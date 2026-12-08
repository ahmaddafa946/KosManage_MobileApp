-- =============================================================================
-- Notification Center foundation: maintenance event persistence + Realtime
-- Additive migration. Existing notifications rows, policies and payment flows
-- are preserved. No client-side INSERT permission is introduced.
-- =============================================================================

CREATE OR REPLACE FUNCTION private.handle_maintenance_notification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_owner_id UUID;
  v_tenant_profile_id UUID;
  v_tenant_name TEXT;
  v_room_number TEXT;
  v_title TEXT;
  v_message TEXT;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT
      p.owner_id,
      t.name,
      r.room_number,
      t.profile_id
    INTO
      v_owner_id,
      v_tenant_name,
      v_room_number,
      v_tenant_profile_id
    FROM public.properties AS p
    LEFT JOIN public.tenants AS t
      ON t.id = NEW.tenant_id
    LEFT JOIN public.rooms AS r
      ON r.id = NEW.room_id
    WHERE p.id = NEW.property_id;

    -- A property owner creating a report on behalf of a tenant should not
    -- receive a redundant notification about their own action.
    IF v_owner_id IS NOT NULL
       AND v_owner_id IS DISTINCT FROM (SELECT auth.uid()) THEN
      INSERT INTO public.notifications (
        profile_id,
        title,
        message,
        type,
        data
      )
      VALUES (
        v_owner_id,
        'Laporan maintenance baru',
        pg_catalog.format(
          'Laporan "%s" dari penghuni %s%s telah diajukan.',
          NEW.title,
          COALESCE(v_tenant_name, 'penghuni'),
          CASE
            WHEN v_room_number IS NOT NULL
              THEN ' (kamar ' || v_room_number || ')'
            ELSE ''
          END
        ),
        'maintenance_created',
        pg_catalog.jsonb_build_object(
          'entity_type', 'maintenance_report',
          'entity_id', NEW.id,
          'maintenance_report_id', NEW.id,
          'property_id', NEW.property_id,
          'room_id', NEW.room_id,
          'tenant_id', NEW.tenant_id,
          'status', NEW.status
        )
      );
    END IF;

    -- Confirm receipt to the linked Tenant account that submitted this report.
    IF v_tenant_profile_id IS NOT NULL
       AND v_tenant_profile_id = (SELECT auth.uid()) THEN
      INSERT INTO public.notifications (
        profile_id,
        title,
        message,
        type,
        data
      )
      VALUES (
        v_tenant_profile_id,
        'Laporan maintenance diterima',
        pg_catalog.format(
          'Laporan "%s" telah diterima dan menunggu penanganan pemilik kos.',
          NEW.title
        ),
        'maintenance_received',
        pg_catalog.jsonb_build_object(
          'entity_type', 'maintenance_report',
          'entity_id', NEW.id,
          'maintenance_report_id', NEW.id,
          'property_id', NEW.property_id,
          'room_id', NEW.room_id,
          'tenant_id', NEW.tenant_id,
          'status', NEW.status
        )
      );
    END IF;

  ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
    SELECT t.profile_id
    INTO v_tenant_profile_id
    FROM public.tenants AS t
    WHERE t.id = NEW.tenant_id;

    -- Tenants without a linked KosManage account can still use the app;
    -- they simply cannot receive account-level in-app notifications yet.
    IF v_tenant_profile_id IS NOT NULL THEN
      CASE NEW.status
        WHEN 'in_progress' THEN
          v_title := 'Laporan maintenance mulai diproses';
          v_message := pg_catalog.format(
            'Laporan "%s" telah diterima dan mulai diproses oleh pemilik kos.',
            NEW.title
          );
        WHEN 'resolved' THEN
          v_title := 'Laporan maintenance selesai';
          v_message := pg_catalog.format(
            'Laporan "%s" telah diselesaikan.',
            NEW.title
          );
        WHEN 'closed' THEN
          v_title := 'Laporan maintenance ditutup';
          v_message := pg_catalog.format(
            'Laporan "%s" telah ditutup oleh pemilik kos.',
            NEW.title
          );
        ELSE
          v_title := 'Status laporan maintenance diperbarui';
          v_message := pg_catalog.format(
            'Status laporan "%s" telah diperbarui menjadi %s.',
            NEW.title,
            NEW.status
          );
      END CASE;

      INSERT INTO public.notifications (
        profile_id,
        title,
        message,
        type,
        data
      )
      VALUES (
        v_tenant_profile_id,
        v_title,
        v_message,
        'maintenance_status_changed',
        pg_catalog.jsonb_build_object(
          'entity_type', 'maintenance_report',
          'entity_id', NEW.id,
          'maintenance_report_id', NEW.id,
          'property_id', NEW.property_id,
          'room_id', NEW.room_id,
          'tenant_id', NEW.tenant_id,
          'previous_status', OLD.status,
          'status', NEW.status
        )
      );
    END IF;
  END IF;

  -- This is an AFTER trigger; the row return value is ignored.
  RETURN NULL;
END;
$function$;

-- Trigger functions are callable only through their attached database trigger.
REVOKE ALL ON FUNCTION private.handle_maintenance_notification()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS maintenance_reports_notify_after_write
  ON public.maintenance_reports;

CREATE TRIGGER maintenance_reports_notify_after_write
AFTER INSERT OR UPDATE OF status
ON public.maintenance_reports
FOR EACH ROW
EXECUTE FUNCTION private.handle_maintenance_notification();

-- The existing Flutter stream provider subscribes to public.notifications.
-- Publish the existing table so Web and Mobile can receive realtime updates.
DO $publication$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication
    WHERE pubname = 'supabase_realtime'
  ) AND NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'notifications'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
END;
$publication$;

COMMENT ON FUNCTION private.handle_maintenance_notification() IS
  'Persists owner notifications for new tenant maintenance reports and tenant notifications for owner status transitions. Runs only from the maintenance_reports AFTER trigger.';
