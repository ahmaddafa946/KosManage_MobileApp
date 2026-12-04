import {
  corsPreflightResponse,
  errorResponse,
  jsonResponse,
} from "../_shared/response-helper.ts";
import {
  parseMetaInboundMessages,
  parseMetaWebhookEvents,
  verifyMetaWebhookSignature,
} from "../_shared/whatsapp-provider.ts";
import { handleWebhookVerification } from "../_shared/whatsapp-billing-service.ts";
import {
  shouldAdvanceDeliveryStatus,
  type WhatsAppDeliveryStatus,
} from "../_shared/whatsapp-template.ts";

export interface WebhookHandlerDeps {
  createAdmin: () => { from: (table: string) => any };
  getEnv?: (key: string) => string | undefined;
}

export type InboundConsentAction = "opt_in" | "opt_out" | "help" | "none";

export const WHATSAPP_HELP_MESSAGE =
  "Layanan Notifikasi WhatsApp KosManage: Balas START untuk menyetujui penerimaan notifikasi tagihan kos, balas STOP atau BERHENTI untuk berhenti menerima pesan, atau hubungi pemilik kos Anda untuk bantuan pembayaran.";

export function classifyInboundConsentKeyword(
  messageBody: string | null | undefined,
): { action: InboundConsentAction; keyword: string | null } {
  if (typeof messageBody !== "string") return { action: "none", keyword: null };
  const cleaned = messageBody.trim().toUpperCase();
  if (!cleaned) return { action: "none", keyword: null };

  if (cleaned === "STOP" || cleaned === "BERHENTI") {
    return { action: "opt_out", keyword: cleaned };
  }
  if (cleaned === "START") {
    return { action: "opt_in", keyword: "START" };
  }
  if (cleaned === "HELP" || cleaned === "BANTUAN") {
    return { action: "help", keyword: cleaned };
  }
  return { action: "none", keyword: null };
}

function buildPhoneCandidates(senderPhone: string, normalizedPhone: string | null): string[] {
  const set = new Set<string>();
  if (senderPhone) set.add(senderPhone);
  if (normalizedPhone) {
    set.add(normalizedPhone);
    set.add(`+${normalizedPhone}`);
    if (normalizedPhone.startsWith("62")) {
      set.add(`0${normalizedPhone.slice(2)}`);
    }
  }
  return Array.from(set);
}

/**
 * Creates the Meta WhatsApp Cloud API webhook HTTP handler (GET verification + POST status/inbound/consent).
 */
export function createWebhookHandler(deps: WebhookHandlerDeps) {
  const getEnv = deps.getEnv ?? ((k: string) => Deno.env.get(k));

  return async function handleWebhookRequest(req: Request): Promise<Response> {
    if (req.method === "OPTIONS") return corsPreflightResponse(req);

    if (req.method === "GET") {
      const url = new URL(req.url);
      const mode = url.searchParams.get("hub.mode");
      const token = url.searchParams.get("hub.verify_token");
      const challenge = url.searchParams.get("hub.challenge");
      const expectedToken = getEnv("WHATSAPP_WEBHOOK_VERIFY_TOKEN")?.trim() ?? "";

      const result = handleWebhookVerification({
        mode,
        token,
        challenge,
        expectedToken,
      });

      if (!result.ok) {
        return errorResponse("Webhook verification failed.", 403, "WEBHOOK_VERIFY_FAILED");
      }

      return new Response(result.challenge ?? "", {
        status: 200,
        headers: { "Content-Type": "text/plain" },
      });
    }

    if (req.method !== "POST") {
      return errorResponse("Method not allowed", 405, "METHOD_NOT_ALLOWED");
    }

    try {
      const rawBodyText = await req.text();
      const signatureHeader = req.headers.get("X-Hub-Signature-256");
      const appSecret = getEnv("WHATSAPP_APP_SECRET")?.trim() ?? "";

      if (!appSecret) {
        return errorResponse(
          "WHATSAPP_APP_SECRET is not configured.",
          503,
          "WEBHOOK_SECRET_NOT_CONFIGURED",
        );
      }

      const isSignatureValid = await verifyMetaWebhookSignature(
        rawBodyText,
        signatureHeader,
        appSecret,
      );

      if (!isSignatureValid) {
        console.error("WhatsApp webhook HMAC-SHA256 verification failed.");
        return errorResponse("Invalid X-Hub-Signature-256", 401, "INVALID_SIGNATURE");
      }

      let payload: Record<string, unknown>;
      try {
        const parsed = JSON.parse(rawBodyText);
        if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
          return errorResponse("Invalid JSON object payload.", 400, "INVALID_PAYLOAD");
        }
        payload = parsed as Record<string, unknown>;
      } catch {
        return errorResponse("Invalid JSON payload.", 400, "INVALID_JSON");
      }

      const events = parseMetaWebhookEvents(payload);
      const inboundMessages = parseMetaInboundMessages(payload);
      const admin = deps.createAdmin();
      const now = new Date().toISOString();

      let processed = 0;
      let inboundProcessed = 0;
      let skippedDuplicates = 0;

      for (const ev of events) {
        const { data: notification } = await admin
          .from("billing_notifications")
          .select("id, payment_id, status")
          .eq("wamid", ev.wamid)
          .maybeSingle();

        const { error: logErr } = await admin.from("whatsapp_message_logs").insert({
          billing_notification_id: notification?.id ?? null,
          wamid: ev.wamid,
          direction: "inbound_webhook",
          delivery_status: ev.status,
          recipient_phone: ev.recipientPhone ?? null,
          error_code: ev.errorCode ?? null,
          error_message: ev.errorMessage ?? null,
          signature_verified: true,
          raw_payload: payload,
          processed_at: now,
        });

        if (logErr) {
          if (logErr.code === "23505") {
            skippedDuplicates++;
            continue;
          }
          throw logErr;
        }

        if (notification) {
          const currentStatus =
            (notification.status as WhatsAppDeliveryStatus) || "not_sent";

          if (shouldAdvanceDeliveryStatus(currentStatus, ev.status)) {
            const updateFields: Record<string, unknown> = {
              status: ev.status,
              updated_at: now,
            };
            if (ev.status === "delivered") updateFields.delivered_at = now;
            if (ev.status === "read") updateFields.read_at = now;
            if (ev.status === "failed") {
              updateFields.failed_at = now;
              if (ev.errorCode) updateFields.error_code = ev.errorCode;
              if (ev.errorMessage) updateFields.error_message = ev.errorMessage;
            }

            await admin
              .from("billing_notifications")
              .update(updateFields)
              .eq("id", notification.id);

            const { data: payment } = await admin
              .from("payments")
              .select("id, whatsapp_delivery_status")
              .eq("id", notification.payment_id)
              .maybeSingle();

            if (payment) {
              const currentPayWaStatus =
                (payment.whatsapp_delivery_status as WhatsAppDeliveryStatus) || "not_sent";
              if (shouldAdvanceDeliveryStatus(currentPayWaStatus, ev.status)) {
                await admin
                  .from("payments")
                  .update({
                    whatsapp_delivery_status: ev.status,
                    updated_at: now,
                  })
                  .eq("id", payment.id);
              }
            }
          }
        }

        processed++;
      }

      for (const msg of inboundMessages) {
        const candidates = buildPhoneCandidates(msg.senderPhone, msg.normalizedPhone);
        const { data: matchedTenants } = await admin
          .from("tenants")
          .select("id, property_id, phone, status")
          .in("phone", candidates)
          .limit(5);

        const matchedList = Array.isArray(matchedTenants) ? matchedTenants : [];
        const matchedTenant =
          matchedList.find((t: Record<string, unknown>) => t.status === "active") ??
          matchedList[0] ??
          null;

        let billingNotificationId: string | null = null;
        if (matchedTenant?.id) {
          const { data: latestNotif } = await admin
            .from("billing_notifications")
            .select("id")
            .eq("tenant_id", matchedTenant.id)
            .order("created_at", { ascending: false })
            .limit(1)
            .maybeSingle();
          billingNotificationId = latestNotif?.id ?? null;
        }

        const classified = classifyInboundConsentKeyword(msg.messageBody);
        const validNormalizedPhone =
          msg.normalizedPhone && msg.normalizedPhone.length >= 10
            ? msg.normalizedPhone
            : null;

        let effectiveAction: string = classified.action;
        if (classified.action !== "none" && !matchedTenant) {
          effectiveAction = "unregistered_sender";
        } else if (classified.action === "opt_in" && !validNormalizedPhone) {
          effectiveAction = "invalid_phone";
        }

        const logStatus = effectiveAction === "opt_out" ? "opt_out_inbound" : "delivered";

        const rawPayload: Record<string, unknown> = {
          kind: "inbound_message",
          wamid: msg.wamid,
          sender_phone: validNormalizedPhone ?? msg.senderPhone,
          message_type: msg.messageType,
          message_body: msg.messageBody,
          message_timestamp: msg.timestampIso,
          tenant_id: matchedTenant?.id ?? null,
          property_id: matchedTenant?.property_id ?? null,
          keyword_action: effectiveAction,
          keyword: classified.keyword,
        };

        if (effectiveAction === "opt_in") {
          rawPayload.consent_status = "opted_in";
          rawPayload.consent_source = "whatsapp_inbound_keyword";
          rawPayload.consented_at = msg.timestampIso;
        } else if (effectiveAction === "opt_out") {
          rawPayload.consent_status = "opted_out";
          rawPayload.consent_source = "whatsapp_inbound_keyword";
          rawPayload.opted_out_at = msg.timestampIso;
        } else if (effectiveAction === "help") {
          rawPayload.help_response = WHATSAPP_HELP_MESSAGE;
        }

        const { error: logErr } = await admin.from("whatsapp_message_logs").insert({
          billing_notification_id: billingNotificationId,
          wamid: msg.wamid,
          direction: "inbound_webhook",
          delivery_status: logStatus,
          recipient_phone: validNormalizedPhone ?? msg.senderPhone,
          signature_verified: true,
          raw_payload: rawPayload,
          processed_at: msg.timestampIso,
        });

        if (logErr) {
          if (logErr.code === "23505") {
            skippedDuplicates++;
            continue;
          }
          throw logErr;
        }

        if (matchedTenant && effectiveAction === "opt_in" && validNormalizedPhone) {
          const { error: consentErr } = await admin
            .from("whatsapp_consents")
            .upsert(
              {
                property_id: matchedTenant.property_id,
                tenant_id: matchedTenant.id,
                phone_number: validNormalizedPhone,
                consent_status: "opted_in",
                consent_source: "whatsapp_inbound_keyword",
                consented_at: msg.timestampIso,
                opted_out_at: null,
                opt_out_reason: null,
                notes: `Persetujuan eksplisit penghuni via WhatsApp keyword START (wamid: ${msg.wamid})`,
                updated_at: now,
              },
              { onConflict: "tenant_id" },
            )
            .select("*")
            .single();
          if (consentErr) throw consentErr;
        } else if (matchedTenant && effectiveAction === "opt_out") {
          const { data: existingConsent } = await admin
            .from("whatsapp_consents")
            .select("phone_number, consent_source, consented_at")
            .eq("tenant_id", matchedTenant.id)
            .maybeSingle();

          const phoneForOptOut =
            validNormalizedPhone ??
            existingConsent?.phone_number ??
            msg.senderPhone;

          const { error: optOutErr } = await admin
            .from("whatsapp_consents")
            .upsert(
              {
                property_id: matchedTenant.property_id,
                tenant_id: matchedTenant.id,
                phone_number: phoneForOptOut,
                consent_status: "opted_out",
                consent_source: existingConsent?.consent_source ?? "whatsapp_inbound_keyword",
                consented_at: existingConsent?.consented_at ?? null,
                opted_out_at: msg.timestampIso,
                opt_out_reason: `Pembatalan persetujuan via WhatsApp keyword ${classified.keyword} (wamid: ${msg.wamid})`,
                updated_at: now,
              },
              { onConflict: "tenant_id" },
            )
            .select("*")
            .single();
          if (optOutErr) throw optOutErr;
        }

        inboundProcessed++;
      }

      return jsonResponse({
        status: "ok",
        processed,
        inbound_processed: inboundProcessed,
        skipped_duplicates: skippedDuplicates,
      });
    } catch (err) {
      console.error("whatsapp webhook error:", err instanceof Error ? err.message : "unknown");
      return errorResponse(
        err instanceof Error ? err.message : "Internal server error",
        500,
        "INTERNAL_ERROR",
      );
    }
  };
}
