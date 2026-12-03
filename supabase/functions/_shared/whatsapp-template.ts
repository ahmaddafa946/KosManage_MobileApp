/**
 * WhatsApp Business Cloud API Template & Phone Formatting Utilities.
 * Produces Bahasa Indonesia billing & reminder messages and Meta template components.
 */

export type WhatsAppDeliveryStatus =
  | "not_sent"
  | "queued"
  | "sent"
  | "delivered"
  | "read"
  | "failed";

export type BillingReminderType =
  | "reminder_before_due"
  | "reminder_on_due"
  | "reminder_overdue";

export interface WhatsAppTemplatePayload {
  templateName: string;
  languageCode: string;
  parameters: string[];
  bodyText: string;
}

export interface BillingInvoiceTemplateInput {
  tenantName: string;
  roomNumber: string;
  billingPeriod: string;
  amountDue: number;
  dueDate: string;
}

export interface PaymentReminderTemplateInput {
  tenantName: string;
  roomNumber: string;
  billingPeriod: string;
  amountRemaining: number;
  dueDate: string;
  reminderType: BillingReminderType;
}

const INDONESIAN_MONTHS = [
  "Januari",
  "Februari",
  "Maret",
  "April",
  "Mei",
  "Juni",
  "Juli",
  "Agustus",
  "September",
  "Oktober",
  "November",
  "Desember",
];

/**
 * Normalizes an Indonesian or E.164 phone number into Meta Cloud API format (digits only, e.g. 6281234567890).
 * Returns null if the phone number is invalid.
 */
export function normalizeWhatsAppPhone(rawPhone?: string | null): string | null {
  if (!rawPhone) return null;
  const cleaned = rawPhone.trim().replace(/[\s\-().+]/g, "");
  if (!/^\d+$/.test(cleaned)) return null;

  let normalized = cleaned;
  if (normalized.startsWith("08")) {
    normalized = "62" + normalized.slice(1);
  } else if (normalized.startsWith("8")) {
    normalized = "62" + normalized;
  } else if (normalized.startsWith("0062")) {
    normalized = normalized.slice(2);
  }

  // E.164 length validation (10 to 15 digits, starting with country code 1-9)
  if (!/^[1-9]\d{9,14}$/.test(normalized)) {
    return null;
  }

  return normalized;
}

/**
 * Formats an integer/number into Indonesian Rupiah thousand separators (e.g. 1500000 -> "1.500.000").
 */
export function formatRupiahNumber(amount: number): string {
  const rounded = Math.max(0, Math.round(Number(amount) || 0));
  return rounded.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".");
}

/**
 * Formats an ISO date string (YYYY-MM-DD) into Indonesian readable date (e.g. "05 November 2026").
 */
export function formatIndonesianDate(isoDate?: string | null): string {
  if (!isoDate) return "-";
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(isoDate.trim());
  if (!match) return isoDate;
  const year = match[1];
  const monthIndex = parseInt(match[2], 10) - 1;
  const day = match[3];
  const monthName = INDONESIAN_MONTHS[monthIndex];
  if (!monthName) return isoDate;
  return `${day} ${monthName} ${year}`;
}

/**
 * Builds the approved Bahasa Indonesia billing invoice message and Meta template parameters.
 */
export function buildBillingInvoiceTemplate(
  input: BillingInvoiceTemplateInput,
  templateNameOverride?: string,
): WhatsAppTemplatePayload {
  const tenantName = input.tenantName.trim() || "Penghuni";
  const roomNumber = input.roomNumber.trim() || "-";
  const billingPeriod = input.billingPeriod.trim() || "-";
  const nominalFormatted = formatRupiahNumber(input.amountDue);
  const dueDateFormatted = formatIndonesianDate(input.dueDate);

  const bodyText = [
    `Halo ${tenantName}!`,
    "",
    "Berikut informasi tagihan sewa kos Anda.",
    "",
    "Detail Tagihan:",
    `- Nama: ${tenantName}`,
    `- Kamar: ${roomNumber}`,
    `- Periode: ${billingPeriod}`,
    `- Total Tagihan: Rp${nominalFormatted}`,
    `- Jatuh Tempo: ${dueDateFormatted}`,
    "",
    "Silakan melakukan pembayaran sesuai informasi tagihan.",
    "",
    "Setelah melakukan pembayaran, silakan konfirmasi kepada pemilik kos.",
    "",
    "Terima kasih telah menjadi bagian dari KosManage.",
  ].join("\n");

  return {
    templateName: templateNameOverride || "kosmanage_billing_invoice",
    languageCode: "id",
    parameters: [
      tenantName,
      roomNumber,
      billingPeriod,
      nominalFormatted,
      dueDateFormatted,
    ],
    bodyText,
  };
}

/**
 * Builds the Bahasa Indonesia payment reminder message (D-3, D-0, D+3) and Meta template parameters.
 */
export function buildPaymentReminderTemplate(
  input: PaymentReminderTemplateInput,
  templateNameOverride?: string,
): WhatsAppTemplatePayload {
  const tenantName = input.tenantName.trim() || "Penghuni";
  const roomNumber = input.roomNumber.trim() || "-";
  const billingPeriod = input.billingPeriod.trim() || "-";
  const nominalFormatted = formatRupiahNumber(input.amountRemaining);
  const dueDateFormatted = formatIndonesianDate(input.dueDate);

  let statusIntro: string;
  switch (input.reminderType) {
    case "reminder_before_due":
      statusIntro =
        "Pengingat ramah: tagihan sewa kos Anda akan jatuh tempo dalam 3 hari.";
      break;
    case "reminder_on_due":
      statusIntro =
        "Pengingat pembayaran: tagihan sewa kos Anda jatuh tempo pada hari ini.";
      break;
    case "reminder_overdue":
      statusIntro =
        "Pemberitahuan keterlambatan: tagihan sewa kos Anda telah melewati tanggal jatuh tempo (D+3).";
      break;
  }

  const bodyText = [
    `Halo ${tenantName}!`,
    "",
    statusIntro,
    "",
    "Detail Tagihan:",
    `- Nama: ${tenantName}`,
    `- Kamar: ${roomNumber}`,
    `- Periode: ${billingPeriod}`,
    `- Total Tagihan: Rp${nominalFormatted}`,
    `- Jatuh Tempo: ${dueDateFormatted}`,
    "",
    "Silakan melakukan pembayaran sesuai informasi tagihan. Apabila Anda sudah membayar, silakan konfirmasi kepada pemilik kos.",
    "",
    "Terima kasih telah menjadi bagian dari KosManage.",
  ].join("\n");

  return {
    templateName: templateNameOverride || "kosmanage_payment_reminder",
    languageCode: "id",
    parameters: [
      tenantName,
      statusIntro,
      roomNumber,
      billingPeriod,
      nominalFormatted,
      dueDateFormatted,
    ],
    bodyText,
  };
}

const DELIVERY_RANK: Record<WhatsAppDeliveryStatus, number> = {
  not_sent: 0,
  failed: 1,
  queued: 2,
  sent: 3,
  delivered: 4,
  read: 5,
};

/**
 * Out-of-order webhook status guard:
 * Prevents older delivery statuses (e.g. 'sent') from overwriting newer ones (e.g. 'delivered' or 'read'),
 * and prevents 'failed' from overwriting a message that was already 'delivered' or 'read'.
 */
export function shouldAdvanceDeliveryStatus(
  current: WhatsAppDeliveryStatus,
  incoming: WhatsAppDeliveryStatus,
): boolean {
  if (current === incoming) return false;
  if (incoming === "failed") {
    return current === "not_sent" || current === "queued" || current === "sent";
  }
  return DELIVERY_RANK[incoming] > DELIVERY_RANK[current];
}
