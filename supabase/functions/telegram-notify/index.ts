import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";
import { corsPreflightResponse, errorResponse, jsonResponse } from "../_shared/response-helper.ts";
import { createTelegramTransport, getTelegramConfig } from "../_shared/telegram-client.ts";
import { dispatchTelegramNotification } from "../_shared/telegram-service.ts";
import { SupabaseTelegramStore } from "../_shared/telegram-supabase-store.ts";
import type { TelegramNotificationEventType } from "../_shared/telegram-templates.ts";

const ALLOWED_EVENTS = new Set<TelegramNotificationEventType>([
  "payment_success",
  "payment_unpaid",
  "billing_created",
  "maintenance_created",
  "maintenance_status_changed",
  "tenant_registered",
  "lease_expiring",
  "finance_summary",
  "tenant_billing_created",
  "tenant_payment_reminder",
  "tenant_payment_success",
  "tenant_payment_status_changed",
  "tenant_maintenance_status_changed",
  "tenant_lease_expiring",
]);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);
  if (req.method !== "POST") {
    return errorResponse("Method not allowed", 405, "METHOD_NOT_ALLOWED", req);
  }

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) {
      return errorResponse("Autentikasi diperlukan.", 401, "UNAUTHORIZED", req);
    }

    const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
    if (!body || typeof body !== "object") {
      return errorResponse("Payload JSON tidak valid.", 400, "INVALID_PAYLOAD", req);
    }

    const eventType = typeof body.event_type === "string"
      ? (body.event_type.trim() as TelegramNotificationEventType)
      : null;
    const propertyId = typeof body.property_id === "string" ? body.property_id.trim() : null;
    const dedupeKey = typeof body.dedupe_key === "string" ? body.dedupe_key.trim() : null;
    const data = body.data && typeof body.data === "object" && !Array.isArray(body.data)
      ? (body.data as Record<string, unknown>)
      : {};

    if (!eventType || !ALLOWED_EVENTS.has(eventType)) {
      return errorResponse("Tipe event notifikasi tidak valid.", 400, "INVALID_EVENT_TYPE", req);
    }
    if (!propertyId) {
      return errorResponse("property_id wajib diisi.", 400, "MISSING_PROPERTY_ID", req);
    }
    if (!dedupeKey || dedupeKey.length < 4 || dedupeKey.length > 200) {
      return errorResponse("dedupe_key tidak valid.", 400, "INVALID_DEDUPE_KEY", req);
    }

    const admin = createAdminClient();
    const { data: property, error: propError } = await admin
      .from("properties")
      .select("id, owner_id")
      .eq("id", propertyId)
      .maybeSingle();

    if (propError || !property) {
      return errorResponse("Properti tidak ditemukan.", 404, "PROPERTY_NOT_FOUND", req);
    }

    const isOwner = property.owner_id === user.id;

    // Verify caller authorization:
    // - Owner of property can dispatch owner-self summaries/billing or notifications to tenants of their property
    // - Tenant of property can ONLY dispatch maintenance_created to the property's owner
    let recipientUserId: string | null = null;
    if (isOwner) {
      const targetTenantId = typeof body.tenant_id === "string" ? body.tenant_id.trim() : null;
      if (eventType.startsWith("tenant_") && eventType !== "tenant_registered") {
        if (!targetTenantId) {
          return errorResponse("tenant_id wajib untuk notifikasi penghuni.", 400, "MISSING_TENANT_ID", req);
        }
        const { data: tenant } = await admin
          .from("tenants")
          .select("profile_id, property_id")
          .eq("id", targetTenantId)
          .eq("property_id", propertyId)
          .maybeSingle();
        if (!tenant || !tenant.profile_id) {
          return jsonResponse({ ok: true, status: "skipped", reason: "TENANT_NO_ACCOUNT" }, 200, req);
        }
        recipientUserId = tenant.profile_id as string;
      } else {
        recipientUserId = property.owner_id as string;
      }
    } else {
      // Caller is not owner: verify caller is an active tenant of this property
      const { data: callerTenant } = await admin
        .from("tenants")
        .select("id")
        .eq("property_id", propertyId)
        .eq("profile_id", user.id)
        .maybeSingle();

      if (!callerTenant || eventType !== "maintenance_created") {
        return errorResponse("Tidak memiliki izin untuk mengirim notifikasi ini.", 403, "FORBIDDEN", req);
      }
      recipientUserId = property.owner_id as string;
    }

    const config = getTelegramConfig();
    const transport = createTelegramTransport(config);
    const store = new SupabaseTelegramStore(admin);

    const result = await dispatchTelegramNotification(store, transport, {
      userId: recipientUserId,
      eventType,
      dedupeKey,
      data,
    });

    return jsonResponse({ ok: true, ...result }, 200, req);
  } catch (err) {
    console.error("telegram-notify error:", err instanceof Error ? err.message : "unknown");
    return errorResponse("Gagal memproses notifikasi Telegram.", 500, "INTERNAL_ERROR", req);
  }
});
