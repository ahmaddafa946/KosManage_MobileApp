/**
 * Edge Function: /whatsapp-billing
 * Handles WhatsApp Billing lifecycle for property owners:
 * - generate_drafts: Generates draft invoices for active tenants via stored procedure
 * - approve_bill: Owner approves a draft invoice for WhatsApp delivery
 * - cancel_bill: Owner cancels a draft/approved invoice
 * - send_bill: Sends approved invoice via official Meta WhatsApp Cloud API (or Mock fallback)
 * - retry_bill: Retries a previously failed WhatsApp delivery
 * - send_reminders / run_scheduled_reminders: Dispatches D-3, D-0, D+3 reminders in Asia/Jakarta
 * - verify_manual_payment: Verifies manual bank transfer or cash payment using processPaymentSettlement()
 * - config_status: Returns non-sensitive WhatsApp integration configuration status
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createAdminClient,
  getAuthenticatedUser,
} from "../_shared/supabase-admin.ts";
import {
  corsPreflightResponse,
  errorResponse,
  jsonResponse,
} from "../_shared/response-helper.ts";
import { getWhatsAppProvider } from "../_shared/whatsapp-provider.ts";
import {
  buildBillingInvoiceTemplate,
  buildPaymentReminderTemplate,
  normalizeWhatsAppPhone,
  type BillingReminderType,
  type WhatsAppDeliveryStatus,
} from "../_shared/whatsapp-template.ts";
import { processPaymentSettlement } from "../_shared/payment-settlement.ts";
import { constantTimeEqual } from "../_shared/security-utils.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);

  try {
    const admin = createAdminClient();
    const provider = getWhatsAppProvider();
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "");

    // Dedicated authentication for scheduled cron reminders:
    // Accepts either service_role Bearer token OR dedicated X-Cron-Secret header matching WHATSAPP_CRON_SECRET
    const authHeader = req.headers.get("Authorization") ?? "";
    const cronSecretHeader = req.headers.get("X-Cron-Secret") ?? "";
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim() ?? "";
    const configuredCronSecret = Deno.env.get("WHATSAPP_CRON_SECRET")?.trim() ?? "";
    const isServiceRoleCall =
      (serviceRoleKey.length > 0 &&
        constantTimeEqual(authHeader, `Bearer ${serviceRoleKey}`)) ||
      (configuredCronSecret.length > 0 &&
        constantTimeEqual(cronSecretHeader, configuredCronSecret));

    if (action === "run_scheduled_reminders" && !isServiceRoleCall) {
      return errorResponse(
        "Forbidden: Endpoint run_scheduled_reminders khusus untuk scheduler internal (memerlukan autentikasi service_role atau X-Cron-Secret).",
        403,
        "CRON_AUTH_REQUIRED",
        req,
      );
    }

    const user = isServiceRoleCall ? null : await getAuthenticatedUser(req);
    if (!user && !isServiceRoleCall) {
      return errorResponse("Unauthorized", 401, "UNAUTHORIZED", req);
    }

    // 1. config_status — Owner-only (or service_role); Tenants receive HTTP 403
    if (action === "config_status") {
      if (!isServiceRoleCall) {
        const { data: profile } = await admin
          .from("profiles")
          .select("role")
          .eq("id", user!.id)
          .single();

        if (!profile || profile.role !== "owner") {
          return errorResponse(
            "Forbidden: Hanya pemilik properti yang berwenang melihat konfigurasi WhatsApp.",
            403,
            "FORBIDDEN",
            req,
          );
        }

        const requestedPropertyId = body.property_id
          ? String(body.property_id).trim()
          : "";
        if (requestedPropertyId) {
          const { data: prop } = await admin
            .from("properties")
            .select("id, owner_id")
            .eq("id", requestedPropertyId)
            .single();
          if (!prop || prop.owner_id !== user!.id) {
            return errorResponse("Forbidden", 403, "FORBIDDEN", req);
          }
        }
      }
      return jsonResponse({ config: provider.getConfigStatus() }, 200, req);
    }

    // 2. generate_drafts
    if (action === "generate_drafts") {
      const propertyId = String(body.property_id ?? "").trim();
      const billingPeriod = body.billing_period
        ? String(body.billing_period).trim()
        : null;
      if (!propertyId) {
        return errorResponse("property_id is required.", 400, "MISSING_PROPERTY_ID");
      }

      const { data: prop } = await admin
        .from("properties")
        .select("id, owner_id")
        .eq("id", propertyId)
        .single();
      if (!prop || (!isServiceRoleCall && prop.owner_id !== user?.id)) {
        return errorResponse("Forbidden", 403, "FORBIDDEN");
      }

      const { data: createdCount, error: rpcError } = await admin.rpc(
        "generate_whatsapp_billing_drafts",
        {
          p_property_id: propertyId,
          p_billing_period: billingPeriod,
        },
      );
      if (rpcError) throw rpcError;

      return jsonResponse({
        status: "ok",
        generated_count: createdCount ?? 0,
      });
    }

    // 3. send_reminders / run_scheduled_reminders
    if (action === "send_reminders" || action === "run_scheduled_reminders") {
      const propertyId = body.property_id
        ? String(body.property_id).trim()
        : null;
      const asOfDate = body.as_of_date ? String(body.as_of_date).trim() : null;

      if (!isServiceRoleCall) {
        if (!propertyId) {
          return errorResponse(
            "property_id is required for owner reminder dispatch.",
            400,
            "MISSING_PROPERTY_ID",
          );
        }
        const { data: prop } = await admin
          .from("properties")
          .select("id, owner_id")
          .eq("id", propertyId)
          .single();
        if (!prop || prop.owner_id !== user?.id) {
          return errorResponse("Forbidden", 403, "FORBIDDEN");
        }
      }

      const { data: dueReminders, error: remError } = await admin.rpc(
        "get_due_whatsapp_payment_reminders",
        {
          p_property_id: propertyId,
          p_as_of: asOfDate,
        },
      );
      if (remError) throw remError;

      let sentCount = 0;
      let failedCount = 0;
      const now = new Date().toISOString();

      for (const item of (dueReminders ?? []) as Array<Record<string, unknown>>) {
        const normalizedPhone = normalizeWhatsAppPhone(
          String(item.phone_number ?? ""),
        );
        if (!normalizedPhone) continue;

        const reminderType = String(item.reminder_type) as BillingReminderType;
        const template = buildPaymentReminderTemplate(
          {
            tenantName: String(item.tenant_name ?? "Penghuni"),
            roomNumber: String(item.room_number ?? "-"),
            billingPeriod: String(item.billing_period ?? "-"),
            amountRemaining: Number(item.remaining_amount ?? 0),
            dueDate: String(item.due_date ?? ""),
            reminderType,
          },
          provider.getConfigStatus().reminderTemplateName,
        );

        const sendRes = await provider.sendTemplateMessage({
          recipientPhone: normalizedPhone,
          template,
        });

        const deliveryStatus: WhatsAppDeliveryStatus = sendRes.success
          ? "sent"
          : "failed";

        const { data: insertedNotif, error: notifErr } = await admin
          .from("billing_notifications")
          .insert({
            property_id: item.property_id,
            payment_id: item.payment_id,
            tenant_id: item.tenant_id,
            notification_type: reminderType,
            billing_period: item.billing_period,
            recipient_phone: normalizedPhone,
            template_name: template.templateName,
            message_body: template.bodyText,
            status: deliveryStatus,
            wamid: sendRes.wamid ?? null,
            error_code: sendRes.errorCode ?? null,
            error_message: sendRes.errorMessage ?? null,
            sent_by: user?.id ?? null,
            sent_at: sendRes.success ? now : null,
            failed_at: sendRes.success ? null : now,
          })
          .select("id")
          .maybeSingle();

        // Unique index uq_billing_notif_reminder_once prevents concurrent duplicates (code 23505)
        if (notifErr && notifErr.code === "23505") {
          continue;
        }

        if (sendRes.wamid && insertedNotif?.id) {
          await admin.from("whatsapp_message_logs").insert({
            billing_notification_id: insertedNotif.id,
            wamid: sendRes.wamid,
            direction: "outbound_api",
            delivery_status: deliveryStatus,
            recipient_phone: normalizedPhone,
            error_code: sendRes.errorCode ?? null,
            error_message: sendRes.errorMessage ?? null,
            signature_verified: true,
            raw_payload: sendRes.rawResponse,
          });
        }

        await admin
          .from("payments")
          .update({
            whatsapp_delivery_status: deliveryStatus,
            ...(sendRes.success ? { whatsapp_last_sent_at: now } : {}),
            updated_at: now,
          })
          .eq("id", item.payment_id);

        if (sendRes.success) sentCount++;
        else failedCount++;
      }

      return jsonResponse({
        status: "ok",
        sent_count: sentCount,
        failed_count: failedCount,
      });
    }

    // All remaining actions require an authenticated Owner user and payment_id
    if (!user) {
      return errorResponse("Unauthorized", 401, "UNAUTHORIZED");
    }

    const paymentId = String(body.payment_id ?? "").trim();
    if (!paymentId) {
      return errorResponse("payment_id is required.", 400, "MISSING_PAYMENT_ID");
    }

    const { data: payment, error: paymentErr } = await admin
      .from("payments")
      .select(
        "id, property_id, tenant_id, room_id, invoice_number, billing_period, due_date, amount_due, amount_paid, status, billing_approval_status, whatsapp_delivery_status",
      )
      .eq("id", paymentId)
      .single();

    if (paymentErr || !payment) {
      return errorResponse("Tagihan tidak ditemukan.", 404, "PAYMENT_NOT_FOUND");
    }

    const { data: prop } = await admin
      .from("properties")
      .select("id, owner_id")
      .eq("id", payment.property_id)
      .single();

    if (!prop || prop.owner_id !== user.id) {
      return errorResponse("Forbidden", 403, "FORBIDDEN");
    }

    const now = new Date().toISOString();

    // 4. approve_bill
    if (action === "approve_bill") {
      if (payment.status === "paid") {
        return errorResponse(
          "Tagihan sudah lunas dan tidak perlu disetujui untuk penagihan.",
          409,
          "ALREADY_PAID",
        );
      }

      const { error: updErr } = await admin
        .from("payments")
        .update({
          billing_approval_status: "approved",
          approved_at: now,
          approved_by: user.id,
          updated_at: now,
        })
        .eq("id", payment.id);

      if (updErr) throw updErr;

      return jsonResponse({
        payment_id: payment.id,
        billing_approval_status: "approved",
        approved_at: now,
      });
    }

    // 5. cancel_bill
    if (action === "cancel_bill") {
      if (payment.status === "paid") {
        return errorResponse(
          "Tagihan yang sudah lunas tidak dapat dibatalkan.",
          409,
          "ALREADY_PAID",
        );
      }

      const { error: updErr } = await admin
        .from("payments")
        .update({
          billing_approval_status: "cancelled",
          updated_at: now,
        })
        .eq("id", payment.id);

      if (updErr) throw updErr;

      return jsonResponse({
        payment_id: payment.id,
        billing_approval_status: "cancelled",
      });
    }

    // 6. verify_manual_payment (Uses processPaymentSettlement from payment-settlement.ts!)
    if (action === "verify_manual_payment") {
      if (payment.status === "paid") {
        return errorResponse("Tagihan sudah lunas.", 409, "ALREADY_PAID");
      }

      const method = String(body.payment_method ?? "transfer").trim();
      if (method !== "transfer" && method !== "cash") {
        return errorResponse(
          "Metode verifikasi manual harus 'transfer' atau 'cash'.",
          400,
          "INVALID_PAYMENT_METHOD",
        );
      }

      // Check if there is an active waiting_confirmation / pending transaction for this payment
      const { data: activeTx } = await admin
        .from("payment_transactions")
        .select("id, order_id, status")
        .eq("payment_id", payment.id)
        .in("status", ["created", "pending", "waiting_confirmation"])
        .limit(1)
        .maybeSingle();

      let orderId = activeTx?.order_id as string | undefined;

      if (!orderId) {
        const netDue = Math.max(
          0,
          Number(payment.amount_due ?? 0) - Number(payment.amount_paid ?? 0),
        );
        orderId = `KMM-${payment.id.substring(0, 8).toUpperCase()}-${Date.now().toString(36).toUpperCase()}`;

        const { error: txInsErr } = await admin
          .from("payment_transactions")
          .insert({
            payment_id: payment.id,
            tenant_id: payment.tenant_id,
            order_id: orderId,
            payment_method: method === "cash" ? "cash" : "bank_transfer",
            payment_provider: "manual_owner_verified",
            gross_amount: netDue,
            status: "waiting_confirmation",
          });
        if (txInsErr) throw txInsErr;
      }

      await admin
        .from("payments")
        .update({ payment_method: method, updated_at: now })
        .eq("id", payment.id);

      // Delegate settlement to the single authoritative settlement engine
      await processPaymentSettlement(
        admin,
        orderId,
        `OWNER-VERIFIED-${method.toUpperCase()}`,
        "success",
      );

      return jsonResponse({
        payment_id: payment.id,
        order_id: orderId,
        payment_method: method,
        status: "paid",
      });
    }

    // 7. send_bill / retry_bill
    if (action === "send_bill" || action === "retry_bill") {
      if (payment.status === "paid") {
        return errorResponse(
          "Tagihan sudah lunas. Pesan penagihan tidak dikirimkan.",
          409,
          "ALREADY_PAID",
        );
      }

      if (payment.billing_approval_status !== "approved") {
        return errorResponse(
          "Tagihan belum disetujui oleh Owner. Setujui tagihan terlebih dahulu sebelum mengirim WhatsApp.",
          409,
          "BILL_NOT_APPROVED",
        );
      }

      if (
        action === "retry_bill" &&
        payment.whatsapp_delivery_status !== "failed" &&
        payment.whatsapp_delivery_status !== "not_sent"
      ) {
        return errorResponse(
          "Kirim ulang hanya diizinkan apabila pengiriman sebelumnya gagal atau belum pernah terkirim.",
          409,
          "RETRY_NOT_ALLOWED",
        );
      }

      const { data: tenant } = await admin
        .from("tenants")
        .select("id, name, phone, room_id, status")
        .eq("id", payment.tenant_id)
        .single();

      if (!tenant) {
        return errorResponse(
          "Data penghuni tidak ditemukan.",
          404,
          "TENANT_NOT_FOUND",
        );
      }

      const normalizedTenantPhone = normalizeWhatsAppPhone(tenant.phone);
      if (!normalizedTenantPhone) {
        return errorResponse(
          "Nomor WhatsApp penghuni belum diisi atau tidak valid.",
          400,
          "INVALID_PHONE_NUMBER",
        );
      }

      const { data: consent } = await admin
        .from("whatsapp_consents")
        .select("id, phone_number, consent_status")
        .eq("tenant_id", tenant.id)
        .maybeSingle();

      if (!consent || consent.consent_status !== "opted_in") {
        return errorResponse(
          "Penghuni belum memberikan persetujuan (opt-in) untuk menerima pesan WhatsApp.",
          409,
          "CONSENT_REQUIRED",
        );
      }

      const consentedPhone = normalizeWhatsAppPhone(consent.phone_number);
      if (!consentedPhone || consentedPhone !== normalizedTenantPhone) {
        await admin
          .from("whatsapp_consents")
          .update({
            consent_status: "pending",
            consented_at: null,
            consent_source: null,
            updated_at: now,
          })
          .eq("id", consent.id);

        return errorResponse(
          "Nomor WhatsApp penghuni telah berubah sejak persetujuan terakhir. Validasi dan lakukan persetujuan ulang.",
          409,
          "PHONE_RECONSENT_REQUIRED",
        );
      }

      let roomNumber = "-";
      const effectiveRoomId = payment.room_id ?? tenant.room_id;
      if (effectiveRoomId) {
        const { data: room } = await admin
          .from("rooms")
          .select("room_number")
          .eq("id", effectiveRoomId)
          .maybeSingle();
        if (room?.room_number) roomNumber = String(room.room_number);
      }

      const remainingAmount = Math.max(
        0,
        Number(payment.amount_due ?? 0) - Number(payment.amount_paid ?? 0),
      );

      const template = buildBillingInvoiceTemplate(
        {
          tenantName: String(tenant.name ?? "Penghuni"),
          roomNumber,
          billingPeriod: String(payment.billing_period ?? "-"),
          amountDue: remainingAmount,
          dueDate: String(payment.due_date ?? ""),
        },
        provider.getConfigStatus().invoiceTemplateName,
      );

      const { count: failedCount } = await admin
        .from("billing_notifications")
        .select("id", { count: "exact", head: true })
        .eq("payment_id", payment.id)
        .eq("notification_type", "initial_invoice")
        .eq("status", "failed");

      const sendRes = await provider.sendTemplateMessage({
        recipientPhone: normalizedTenantPhone,
        template,
      });

      const deliveryStatus: WhatsAppDeliveryStatus = sendRes.success
        ? "sent"
        : "failed";

      const { data: insertedNotif, error: notifErr } = await admin
        .from("billing_notifications")
        .insert({
          property_id: payment.property_id,
          payment_id: payment.id,
          tenant_id: tenant.id,
          notification_type: "initial_invoice",
          billing_period: payment.billing_period,
          recipient_phone: normalizedTenantPhone,
          template_name: template.templateName,
          message_body: template.bodyText,
          status: deliveryStatus,
          wamid: sendRes.wamid ?? null,
          error_code: sendRes.errorCode ?? null,
          error_message: sendRes.errorMessage ?? null,
          retry_count: failedCount ?? 0,
          sent_by: user.id,
          sent_at: sendRes.success ? now : null,
          failed_at: sendRes.success ? null : now,
        })
        .select("id")
        .single();

      if (notifErr) throw notifErr;

      if (sendRes.wamid) {
        await admin.from("whatsapp_message_logs").insert({
          billing_notification_id: insertedNotif.id,
          wamid: sendRes.wamid,
          direction: "outbound_api",
          delivery_status: deliveryStatus,
          recipient_phone: normalizedTenantPhone,
          error_code: sendRes.errorCode ?? null,
          error_message: sendRes.errorMessage ?? null,
          signature_verified: true,
          raw_payload: sendRes.rawResponse,
        });
      }

      // IMPORTANT: Only update whatsapp_delivery_status, NEVER payment.status!
      await admin
        .from("payments")
        .update({
          whatsapp_delivery_status: deliveryStatus,
          ...(sendRes.success ? { whatsapp_last_sent_at: now } : {}),
          updated_at: now,
        })
        .eq("id", payment.id);

      if (!sendRes.success) {
        return errorResponse(
          sendRes.errorMessage ?? "Gagal mengirim pesan WhatsApp ke Meta Cloud API.",
          502,
          "WHATSAPP_API_FAILED",
        );
      }

      return jsonResponse({
        notification_id: insertedNotif.id,
        wamid: sendRes.wamid,
        delivery_status: deliveryStatus,
        provider: sendRes.provider,
        message_preview: template.bodyText,
      });
    }

    return errorResponse("Invalid action", 400, "INVALID_ACTION");
  } catch (err) {
    console.error("whatsapp-billing error:", err);
    return errorResponse(
      err instanceof Error ? err.message : "Internal server error",
      500,
      "INTERNAL_ERROR",
    );
  }
});
