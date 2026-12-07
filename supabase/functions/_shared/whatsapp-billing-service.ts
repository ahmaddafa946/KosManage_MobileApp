/**
 * Core Domain & Orchestration Service for WhatsApp Billing, Consent, Reminders, and Webhook Processing.
 * Used by both Edge Functions (via Supabase Admin Adapter) and Deno Unit Tests (via In-Memory Store).
 */
import {
  buildBillingInvoiceTemplate,
  buildPaymentReminderTemplate,
  normalizeWhatsAppPhone,
  shouldAdvanceDeliveryStatus,
  type BillingReminderType,
  type WhatsAppDeliveryStatus,
} from "./whatsapp-template.ts";
import type {
  ParsedMetaStatusEvent,
  WhatsAppCloudProvider,
} from "./whatsapp-provider.ts";
import { constantTimeEqual } from "./security-utils.ts";

export const VALID_CONSENT_SOURCES = new Set([
  "signed_lease_agreement",
  "whatsapp_inbound_keyword",
  "written_onboarding_form",
]);

export const TENANT_SELF_CONSENT_SOURCE = "tenant_app_opt_in";

export const MIN_CONSENT_EVIDENCE_NOTES_LENGTH = 10;

export interface WhatsAppBillingDataStore {
  properties: Array<Record<string, unknown>>;
  tenants: Array<Record<string, unknown>>;
  rooms: Array<Record<string, unknown>>;
  payments: Array<Record<string, unknown>>;
  whatsapp_consents: Array<Record<string, unknown>>;
  billing_notifications: Array<Record<string, unknown>>;
  whatsapp_message_logs: Array<Record<string, unknown>>;
}

export interface ConsentRequest {
  actorUserId: string;
  action: "opt_in" | "opt_out" | "get_status";
  tenantId: string;
  phoneNumber?: string;
  consentSource?: string;
  optOutReason?: string;
  notes?: string;
}

export interface ServiceResult {
  ok: boolean;
  status: number;
  code?: string;
  message?: string;
  data?: Record<string, unknown>;
  sentCount?: number;
}

export async function handleConsentOperation(
  store: WhatsAppBillingDataStore,
  req: ConsentRequest,
): Promise<ServiceResult> {
  const tenant = store.tenants.find((t) => t.id === req.tenantId);
  if (!tenant) {
    return {
      ok: false,
      status: 404,
      code: "TENANT_NOT_FOUND",
      message: "Data penghuni tidak ditemukan.",
    };
  }

  const property = store.properties.find((p) => p.id === tenant.property_id);
  const isOwner = Boolean(property && property.owner_id === req.actorUserId);
  const isSelfTenant = Boolean(
    tenant.profile_id && tenant.profile_id === req.actorUserId,
  );

  if (!isOwner && !isSelfTenant) {
    return {
      ok: false,
      status: 403,
      code: "FORBIDDEN",
      message: "Anda tidak memiliki akses ke data persetujuan penghuni ini.",
    };
  }

  const existing = store.whatsapp_consents.find(
    (c) => c.tenant_id === req.tenantId,
  );

  if (req.action === "get_status") {
    return {
      ok: true,
      status: 200,
      data: {
        consent: existing ?? {
          tenant_id: req.tenantId,
          property_id: tenant.property_id,
          phone_number: tenant.phone ?? "",
          consent_status: "pending",
        },
      },
    };
  }

  const now = new Date().toISOString();

  if (req.action === "opt_in") {
    const source = (req.consentSource ?? "").trim();

    if (isOwner) {
      if (!VALID_CONSENT_SOURCES.has(source)) {
        return {
          ok: false,
          status: 400,
          code: "INVALID_CONSENT_SOURCE",
          message:
            "Owner wajib mencantumkan sumber bukti persetujuan penghuni yang sah (signed_lease_agreement, written_onboarding_form, atau whatsapp_inbound_keyword).",
        };
      }

      const evidenceNotes = (req.notes ?? "").trim();
      if (evidenceNotes.length < MIN_CONSENT_EVIDENCE_NOTES_LENGTH) {
        return {
          ok: false,
          status: 400,
          code: "CONSENT_EVIDENCE_REQUIRED",
          message:
            "Owner wajib mencatat referensi bukti persetujuan penghuni (minimal 10 karakter, misalnya nomor/tanggal kontrak sewa atau waktu pesan masuk penghuni).",
        };
      }
    } else {
      // Self-service tenant opt-in MUST NOT claim owner-verified contract sources
      if (source !== TENANT_SELF_CONSENT_SOURCE) {
        return {
          ok: false,
          status: 403,
          code: "OWNER_ONLY_CONSENT_SOURCE",
          message:
            "Penghuni hanya dapat memberikan persetujuan mandiri melalui sumber 'tenant_app_opt_in', bukan dokumen kontrak yang diverifikasi pemilik.",
        };
      }
    }

    const rawPhone = req.phoneNumber?.trim() || String(tenant.phone ?? "");
    const normalizedPhone = normalizeWhatsAppPhone(rawPhone);
    if (!normalizedPhone) {
      return {
        ok: false,
        status: 400,
        code: "INVALID_PHONE_NUMBER",
        message:
          "Nomor WhatsApp penghuni tidak valid. Gunakan format nomor aktif (contoh: 0812xxxx atau 62812xxxx).",
      };
    }

    // Only Owner may mutate tenants.phone via consent flow; self-tenant opt-in
    // must match their registered phone (or wait for owner update).
    if (isOwner) {
      tenant.phone = normalizedPhone;
    } else {
      const existingTenantPhone = normalizeWhatsAppPhone(String(tenant.phone ?? ""));
      if (existingTenantPhone && existingTenantPhone !== normalizedPhone) {
        return {
          ok: false,
          status: 403,
          code: "PHONE_CHANGE_NOT_ALLOWED",
          message:
            "Perubahan nomor telepon penghuni harus dilakukan melalui profil resmi atau diverifikasi oleh pemilik kos.",
        };
      }
    }

    const effectiveNotes = isOwner
      ? (req.notes?.trim() || null)
      : (req.notes?.trim() || "Persetujuan eksplisit penghuni melalui aplikasi KosManage");

    if (existing) {
      Object.assign(existing, {
        phone_number: normalizedPhone,
        consent_status: "opted_in",
        consent_source: source,
        consented_at: now,
        opted_out_at: null,
        opt_out_reason: null,
        recorded_by: req.actorUserId,
        notes: effectiveNotes,
        updated_at: now,
      });
    } else {
      store.whatsapp_consents.push({
        id: `consent-${store.whatsapp_consents.length + 1}`,
        property_id: tenant.property_id,
        tenant_id: req.tenantId,
        phone_number: normalizedPhone,
        consent_status: "opted_in",
        consent_source: source,
        consented_at: now,
        opted_out_at: null,
        opt_out_reason: null,
        recorded_by: req.actorUserId,
        notes: effectiveNotes,
        created_at: now,
        updated_at: now,
      });
    }

    return {
      ok: true,
      status: 200,
      data: {
        consent_status: "opted_in",
        phone_number: normalizedPhone,
        consent_source: source,
        consented_at: now,
      },
    };
  }

  if (req.action === "opt_out") {
    const rawPhone =
      normalizeWhatsAppPhone(String(tenant.phone ?? "")) ||
      String(existing?.phone_number ?? tenant.phone ?? "-");

    if (existing) {
      Object.assign(existing, {
        consent_status: "opted_out",
        opted_out_at: now,
        opt_out_reason:
          req.optOutReason?.trim() || "Penghuni memilih berhenti menerima pesan",
        recorded_by: req.actorUserId,
        updated_at: now,
      });
    } else {
      store.whatsapp_consents.push({
        id: `consent-${store.whatsapp_consents.length + 1}`,
        property_id: tenant.property_id,
        tenant_id: req.tenantId,
        phone_number: rawPhone,
        consent_status: "opted_out",
        consent_source: null,
        consented_at: null,
        opted_out_at: now,
        opt_out_reason:
          req.optOutReason?.trim() || "Penghuni memilih berhenti menerima pesan",
        recorded_by: req.actorUserId,
        created_at: now,
        updated_at: now,
      });
    }

    return {
      ok: true,
      status: 200,
      data: {
        consent_status: "opted_out",
        opted_out_at: now,
      },
    };
  }

  return {
    ok: false,
    status: 400,
    code: "INVALID_ACTION",
    message: "Action consent tidak dikenali.",
  };
}

export interface BillingOperationRequest {
  actorUserId: string;
  action:
    | "approve_bill"
    | "cancel_bill"
    | "send_bill"
    | "retry_bill"
    | "send_reminders"
    | "config_status";
  paymentId?: string;
  propertyId?: string;
  asOfDate?: string;
}

export async function handleBillingOperation(
  store: WhatsAppBillingDataStore,
  provider: WhatsAppCloudProvider,
  req: BillingOperationRequest,
): Promise<ServiceResult> {
  if (req.action === "config_status") {
    const isOwner = req.propertyId
      ? store.properties.some(
        (p) => p.id === req.propertyId && p.owner_id === req.actorUserId,
      )
      : store.properties.some((p) => p.owner_id === req.actorUserId);
    if (!isOwner) {
      return {
        ok: false,
        status: 403,
        code: "FORBIDDEN",
        message:
          "Hanya pemilik properti yang berwenang mengakses status konfigurasi WhatsApp.",
      };
    }
    return {
      ok: true,
      status: 200,
      data: { config: provider.getConfigStatus() },
    };
  }

  if (req.action === "send_reminders") {
    return await processReminders(store, provider, req);
  }

  const payment = store.payments.find((p) => p.id === req.paymentId);
  if (!payment) {
    return {
      ok: false,
      status: 404,
      code: "PAYMENT_NOT_FOUND",
      message: "Data tagihan tidak ditemukan.",
    };
  }

  const property = store.properties.find((p) => p.id === payment.property_id);
  if (!property || property.owner_id !== req.actorUserId) {
    return {
      ok: false,
      status: 403,
      code: "FORBIDDEN",
      message: "Hanya pemilik properti yang berwenang mengelola tagihan ini.",
    };
  }

  const now = new Date().toISOString();

  if (req.action === "approve_bill") {
    if (payment.status === "paid") {
      return {
        ok: false,
        status: 409,
        code: "ALREADY_PAID",
        message: "Tagihan sudah lunas dan tidak perlu disetujui untuk penagihan.",
      };
    }
    payment.billing_approval_status = "approved";
    payment.approved_at = now;
    payment.approved_by = req.actorUserId;
    payment.updated_at = now;
    return {
      ok: true,
      status: 200,
      data: {
        payment_id: payment.id,
        billing_approval_status: "approved",
        approved_at: now,
      },
    };
  }

  if (req.action === "cancel_bill") {
    if (payment.status === "paid") {
      return {
        ok: false,
        status: 409,
        code: "ALREADY_PAID",
        message: "Tagihan yang sudah lunas tidak dapat dibatalkan.",
      };
    }
    payment.billing_approval_status = "cancelled";
    payment.updated_at = now;
    return {
      ok: true,
      status: 200,
      data: {
        payment_id: payment.id,
        billing_approval_status: "cancelled",
      },
    };
  }

  if (req.action === "send_bill" || req.action === "retry_bill") {
    if (payment.status === "paid") {
      return {
        ok: false,
        status: 409,
        code: "ALREADY_PAID",
        message: "Tagihan sudah lunas. Pesan penagihan tidak dikirimkan.",
      };
    }

    if (payment.billing_approval_status !== "approved") {
      return {
        ok: false,
        status: 409,
        code: "BILL_NOT_APPROVED",
        message:
          "Tagihan belum disetujui oleh Owner. Setujui draft tagihan terlebih dahulu sebelum mengirim WhatsApp.",
      };
    }

    if (
      req.action === "retry_bill" &&
      payment.whatsapp_delivery_status !== "failed" &&
      payment.whatsapp_delivery_status !== "not_sent"
    ) {
      return {
        ok: false,
        status: 409,
        code: "RETRY_NOT_ALLOWED",
        message:
          "Kirim ulang hanya diizinkan apabila pengiriman sebelumnya gagal atau belum pernah terkirim.",
      };
    }

    const tenant = store.tenants.find((t) => t.id === payment.tenant_id);
    if (!tenant) {
      return {
        ok: false,
        status: 404,
        code: "TENANT_NOT_FOUND",
        message: "Data penghuni untuk tagihan ini tidak ditemukan.",
      };
    }

    const normalizedTenantPhone = normalizeWhatsAppPhone(
      String(tenant.phone ?? ""),
    );
    if (!normalizedTenantPhone) {
      return {
        ok: false,
        status: 400,
        code: "INVALID_PHONE_NUMBER",
        message:
          "Nomor WhatsApp penghuni belum diisi atau tidak valid.",
      };
    }

    const consent = store.whatsapp_consents.find(
      (c) => c.tenant_id === tenant.id,
    );
    if (!consent || consent.consent_status !== "opted_in") {
      return {
        ok: false,
        status: 409,
        code: "CONSENT_REQUIRED",
        message:
          "Penghuni belum memberikan persetujuan (opt-in) untuk menerima pesan WhatsApp.",
      };
    }

    const consentedPhone = normalizeWhatsAppPhone(
      String(consent.phone_number ?? ""),
    );
    if (!consentedPhone || consentedPhone !== normalizedTenantPhone) {
      consent.consent_status = "pending";
      return {
        ok: false,
        status: 409,
        code: "PHONE_RECONSENT_REQUIRED",
        message:
          "Nomor WhatsApp penghuni telah berubah sejak persetujuan terakhir. Validasi dan lakukan persetujuan ulang untuk nomor baru.",
      };
    }

    const room = store.rooms.find((r) => r.id === (payment.room_id ?? tenant.room_id));
    const roomNumber = String(room?.room_number ?? "-");
    const amountRemaining = Math.max(
      0,
      Number(payment.amount_due ?? 0) - Number(payment.amount_paid ?? 0),
    );

    const template = buildBillingInvoiceTemplate({
      tenantName: String(tenant.name ?? "Penghuni"),
      roomNumber,
      billingPeriod: String(payment.billing_period ?? "-"),
      amountDue: amountRemaining,
      dueDate: String(payment.due_date ?? ""),
    });

    const previousFailures = store.billing_notifications.filter(
      (bn) =>
        bn.payment_id === payment.id &&
        bn.notification_type === "initial_invoice" &&
        bn.status === "failed",
    ).length;

    const sendRes = await provider.sendTemplateMessage({
      recipientPhone: normalizedTenantPhone,
      template,
    });

    const deliveryStatus: WhatsAppDeliveryStatus = sendRes.success
      ? "sent"
      : "failed";
    const notifId = `bnotif-${store.billing_notifications.length + 1}`;

    store.billing_notifications.push({
      id: notifId,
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
      retry_count: previousFailures,
      sent_by: req.actorUserId,
      sent_at: sendRes.success ? now : null,
      failed_at: sendRes.success ? null : now,
      created_at: now,
      updated_at: now,
    });

    if (sendRes.wamid) {
      store.whatsapp_message_logs.push({
        id: `walog-${store.whatsapp_message_logs.length + 1}`,
        billing_notification_id: notifId,
        wamid: sendRes.wamid,
        direction: "outbound_api",
        delivery_status: deliveryStatus,
        recipient_phone: normalizedTenantPhone,
        error_code: sendRes.errorCode ?? null,
        error_message: sendRes.errorMessage ?? null,
        signature_verified: true,
        raw_payload: sendRes.rawResponse,
        processed_at: now,
        created_at: now,
      });
    }

    payment.whatsapp_delivery_status = deliveryStatus;
    if (sendRes.success) {
      payment.whatsapp_last_sent_at = now;
    }
    payment.updated_at = now;

    if (!sendRes.success) {
      return {
        ok: false,
        status: 502,
        code: "WHATSAPP_API_FAILED",
        message: sendRes.errorMessage ?? "Gagal mengirim pesan WhatsApp.",
        data: {
          notification_id: notifId,
          delivery_status: "failed",
          error_code: sendRes.errorCode,
        },
      };
    }

    return {
      ok: true,
      status: 200,
      data: {
        notification_id: notifId,
        wamid: sendRes.wamid,
        delivery_status: "sent",
        provider: sendRes.provider,
        message_preview: template.bodyText,
      },
    };
  }

  return {
    ok: false,
    status: 400,
    code: "INVALID_ACTION",
    message: "Action billing tidak dikenali.",
  };
}

function addDaysIso(isoDate: string, offsetDays: number): string {
  const [y, m, d] = isoDate.split("-").map((n) => parseInt(n, 10));
  const dt = new Date(Date.UTC(y, m - 1, d + offsetDays));
  return dt.toISOString().slice(0, 10);
}

function currentJakartaIsoDate(): string {
  // UTC+7 (Asia/Jakarta)
  const jakartaMs = Date.now() + 7 * 60 * 60 * 1000;
  return new Date(jakartaMs).toISOString().slice(0, 10);
}

async function processReminders(
  store: WhatsAppBillingDataStore,
  provider: WhatsAppCloudProvider,
  req: BillingOperationRequest,
): Promise<ServiceResult> {
  const todayJkt = req.asOfDate?.trim() || currentJakartaIsoDate();
  const targetBeforeDue = addDaysIso(todayJkt, 3); // D-3
  const targetOnDue = todayJkt; // D-0
  const targetOverdue = addDaysIso(todayJkt, -3); // D+3

  let sentCount = 0;
  let failedCount = 0;
  let skippedCount = 0;
  const now = new Date().toISOString();

  for (const payment of store.payments) {
    if (req.propertyId && payment.property_id !== req.propertyId) continue;

    // Verify property ownership if called by an owner
    if (req.actorUserId !== "service_role_cron") {
      const prop = store.properties.find((p) => p.id === payment.property_id);
      if (!prop || prop.owner_id !== req.actorUserId) continue;
    }

    // Never send reminders to paid invoices or unapproved invoices
    const remaining =
      Number(payment.amount_due ?? 0) - Number(payment.amount_paid ?? 0);
    if (
      payment.status === "paid" ||
      remaining <= 0 ||
      payment.billing_approval_status !== "approved"
    ) {
      continue;
    }

    const dueDate = String(payment.due_date ?? "");
    let reminderType: BillingReminderType | null = null;
    if (dueDate === targetBeforeDue) {
      reminderType = "reminder_before_due";
    } else if (dueDate === targetOnDue) {
      reminderType = "reminder_on_due";
    } else if (dueDate === targetOverdue) {
      reminderType = "reminder_overdue";
    }
    if (!reminderType) continue;

    // Respect consent & phone number validation
    const tenant = store.tenants.find((t) => t.id === payment.tenant_id);
    if (!tenant || tenant.status !== "active") continue;

    const normalizedPhone = normalizeWhatsAppPhone(String(tenant.phone ?? ""));
    const consent = store.whatsapp_consents.find(
      (c) => c.tenant_id === tenant.id,
    );
    if (
      !normalizedPhone ||
      !consent ||
      consent.consent_status !== "opted_in" ||
      normalizeWhatsAppPhone(String(consent.phone_number ?? "")) !==
        normalizedPhone
    ) {
      skippedCount++;
      continue;
    }

    // Anti-duplicate guard: check if this reminderType was already queued/sent/delivered/read
    const alreadySent = store.billing_notifications.some(
      (bn) =>
        bn.payment_id === payment.id &&
        bn.notification_type === reminderType &&
        ["queued", "sent", "delivered", "read"].includes(String(bn.status)),
    );
    if (alreadySent) {
      skippedCount++;
      continue;
    }

    const room = store.rooms.find(
      (r) => r.id === (payment.room_id ?? tenant.room_id),
    );
    const template = buildPaymentReminderTemplate({
      tenantName: String(tenant.name ?? "Penghuni"),
      roomNumber: String(room?.room_number ?? "-"),
      billingPeriod: String(payment.billing_period ?? "-"),
      amountRemaining: remaining,
      dueDate,
      reminderType,
    });

    const sendRes = await provider.sendTemplateMessage({
      recipientPhone: normalizedPhone,
      template,
    });

    const deliveryStatus: WhatsAppDeliveryStatus = sendRes.success
      ? "sent"
      : "failed";
    const notifId = `bnotif-${store.billing_notifications.length + 1}`;

    store.billing_notifications.push({
      id: notifId,
      property_id: payment.property_id,
      payment_id: payment.id,
      tenant_id: tenant.id,
      notification_type: reminderType,
      billing_period: payment.billing_period,
      recipient_phone: normalizedPhone,
      template_name: template.templateName,
      message_body: template.bodyText,
      status: deliveryStatus,
      wamid: sendRes.wamid ?? null,
      error_code: sendRes.errorCode ?? null,
      error_message: sendRes.errorMessage ?? null,
      retry_count: 0,
      sent_by:
        req.actorUserId === "service_role_cron" ? null : req.actorUserId,
      sent_at: sendRes.success ? now : null,
      failed_at: sendRes.success ? null : now,
      created_at: now,
      updated_at: now,
    });

    payment.whatsapp_delivery_status = deliveryStatus;
    if (sendRes.success) {
      payment.whatsapp_last_sent_at = now;
      sentCount++;
    } else {
      failedCount++;
    }
  }

  return {
    ok: true,
    status: 200,
    sentCount,
    data: {
      as_of_date_jakarta: todayJkt,
      sent_count: sentCount,
      failed_count: failedCount,
      skipped_count: skippedCount,
    },
  };
}

export function handleWebhookVerification(params: {
  mode: string | null;
  token: string | null;
  challenge: string | null;
  expectedToken: string;
}): { ok: boolean; status: number; challenge?: string } {
  if (
    params.mode === "subscribe" &&
    params.expectedToken.length > 0 &&
    params.token !== null &&
    constantTimeEqual(params.token, params.expectedToken)
  ) {
    return { ok: true, status: 200, challenge: params.challenge ?? "" };
  }
  return { ok: false, status: 403 };
}

export function handleWebhookCallback(
  store: WhatsAppBillingDataStore,
  events: ParsedMetaStatusEvent[],
  signatureVerified: boolean,
  rawPayload: Record<string, unknown>,
): Promise<{ processed: number; skippedDuplicates: number }> {
  let processed = 0;
  let skippedDuplicates = 0;
  const now = new Date().toISOString();

  for (const ev of events) {
    // Idempotency guard: check if (wamid, delivery_status) already exists in whatsapp_message_logs
    const isDuplicate = store.whatsapp_message_logs.some(
      (log) =>
        log.wamid === ev.wamid &&
        log.delivery_status === ev.status &&
        log.direction === "inbound_webhook",
    );
    if (isDuplicate) {
      skippedDuplicates++;
      continue;
    }

    const notification = store.billing_notifications.find(
      (bn) => bn.wamid === ev.wamid,
    );

    store.whatsapp_message_logs.push({
      id: `walog-${store.whatsapp_message_logs.length + 1}`,
      billing_notification_id: notification?.id ?? null,
      wamid: ev.wamid,
      direction: "inbound_webhook",
      delivery_status: ev.status,
      recipient_phone: ev.recipientPhone ?? null,
      error_code: ev.errorCode ?? null,
      error_message: ev.errorMessage ?? null,
      signature_verified: signatureVerified,
      raw_payload: rawPayload,
      processed_at: now,
      created_at: now,
    });

    if (notification) {
      const currentStatus = (notification.status as WhatsAppDeliveryStatus) ||
        "not_sent";
      // Out-of-order status protection
      if (shouldAdvanceDeliveryStatus(currentStatus, ev.status)) {
        notification.status = ev.status;
        notification.updated_at = now;
        if (ev.status === "delivered") notification.delivered_at = now;
        if (ev.status === "read") notification.read_at = now;
        if (ev.status === "failed") {
          notification.failed_at = now;
          notification.error_code = ev.errorCode ?? notification.error_code;
          notification.error_message =
            ev.errorMessage ?? notification.error_message;
        }

        // Update payment's whatsapp_delivery_status ONLY — NEVER touch payment.status!
        const payment = store.payments.find(
          (p) => p.id === notification.payment_id,
        );
        if (payment) {
          const currentPayWaStatus =
            (payment.whatsapp_delivery_status as WhatsAppDeliveryStatus) ||
            "not_sent";
          if (shouldAdvanceDeliveryStatus(currentPayWaStatus, ev.status)) {
            payment.whatsapp_delivery_status = ev.status;
            payment.updated_at = now;
          }
        }
      }
    }

    processed++;
  }

  return Promise.resolve({ processed, skippedDuplicates });
}
