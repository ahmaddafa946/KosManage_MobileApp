/**
 * Telegram notification message templates in Bahasa Indonesia.
 * Strictly avoids passwords, tokens, full bank account numbers, or excessive PII.
 */

export type TelegramNotificationEventType =
  // Owner events
  | "payment_success"
  | "payment_unpaid"
  | "billing_created"
  | "maintenance_created"
  | "maintenance_status_changed"
  | "tenant_registered"
  | "lease_expiring"
  | "finance_summary"
  // Tenant events
  | "tenant_billing_created"
  | "tenant_payment_reminder"
  | "tenant_payment_success"
  | "tenant_payment_status_changed"
  | "tenant_maintenance_status_changed"
  | "tenant_lease_expiring"
  // System events
  | "telegram_linked"
  | "telegram_test";

export type NotificationPreferenceKey =
  | "notify_payments"
  | "notify_billing"
  | "notify_maintenance"
  | "notify_lease"
  | "notify_finance_summary";

export function mapEventToPreferenceKey(
  eventType: TelegramNotificationEventType,
): NotificationPreferenceKey | null {
  switch (eventType) {
    case "payment_success":
    case "payment_unpaid":
    case "tenant_payment_success":
    case "tenant_payment_status_changed":
      return "notify_payments";
    case "billing_created":
    case "tenant_billing_created":
    case "tenant_payment_reminder":
      return "notify_billing";
    case "maintenance_created":
    case "maintenance_status_changed":
    case "tenant_maintenance_status_changed":
      return "notify_maintenance";
    case "tenant_registered":
    case "lease_expiring":
    case "tenant_lease_expiring":
      return "notify_lease";
    case "finance_summary":
      return "notify_finance_summary";
    case "telegram_linked":
    case "telegram_test":
      return null;
  }
}

export function formatRupiah(amount: unknown): string {
  const num = typeof amount === "number" ? amount : Number(amount ?? 0);
  if (!Number.isFinite(num)) return "Rp0";
  const rounded = Math.round(num);
  return `Rp${rounded.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ".")}`;
}

function safeText(value: unknown, fallback = "-"): string {
  if (typeof value !== "string") return fallback;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed.slice(0, 140) : fallback;
}

export function buildTelegramMessage(
  eventType: TelegramNotificationEventType,
  data: Record<string, unknown>,
): string {
  switch (eventType) {
    case "telegram_linked":
      return [
        "🏠 KOSMANAGE - TELEGRAM TERHUBUNG",
        "",
        "Akun Telegram Anda berhasil terhubung dengan KosManage.",
        "Anda akan menerima notifikasi sesuai preferensi yang aktif di Pengaturan Notifikasi.",
      ].join("\n");

    case "telegram_test":
      return [
        "🏠 KOSMANAGE - NOTIFIKASI PERCOBAAN",
        "",
        "Koneksi Telegram KosManage Anda aktif dan berjalan dengan baik.",
        `Waktu: ${safeText(data.sent_at, new Date().toISOString())}`,
      ].join("\n");

    case "payment_success":
      return [
        "🏠 KOSMANAGE - PEMBAYARAN BERHASIL",
        "",
        "Pembayaran dari penghuni berhasil diterima.",
        "",
        `Nama penghuni: ${safeText(data.tenant_name)}`,
        `Nomor kamar: ${safeText(data.room_number)}`,
        `Jumlah pembayaran: ${formatRupiah(data.amount)}`,
        `Status: ${safeText(data.status, "Berhasil")}`,
        "",
        "Silakan buka dashboard KosManage untuk melihat detail transaksi.",
      ].join("\n");

    case "payment_unpaid":
      return [
        "🏠 KOSMANAGE - PEMBAYARAN BELUM LUNAS",
        "",
        "Terdapat tagihan penghuni yang belum dibayar.",
        "",
        `Nama penghuni: ${safeText(data.tenant_name)}`,
        `Nomor kamar: ${safeText(data.room_number)}`,
        `Periode: ${safeText(data.billing_period)}`,
        `Sisa tagihan: ${formatRupiah(data.amount)}`,
        "",
        "Silakan buka dashboard KosManage untuk menindaklanjuti.",
      ].join("\n");

    case "billing_created":
      return [
        "🏠 KOSMANAGE - TAGIHAN BARU DIBUAT",
        "",
        "Tagihan sewa bulanan telah diterbitkan.",
        "",
        `Periode: ${safeText(data.billing_period)}`,
        `Jumlah tagihan baru: ${String(data.created_count ?? 1)}`,
        `Jatuh tempo: ${safeText(data.due_date)}`,
        "",
        "Silakan buka dashboard KosManage untuk melihat daftar tagihan.",
      ].join("\n");

    case "maintenance_created":
      return [
        "🔧 KOSMANAGE - LAPORAN MAINTENANCE",
        "",
        "Terdapat laporan kerusakan baru.",
        "",
        `Kamar: ${safeText(data.room_number)}`,
        `Kategori: ${safeText(data.category)}`,
        `Judul: ${safeText(data.title)}`,
        `Status: ${safeText(data.status, "Menunggu pemeriksaan")}`,
        "",
        "Silakan buka dashboard untuk melihat laporan lengkap.",
      ].join("\n");

    case "maintenance_status_changed":
      return [
        "🔧 KOSMANAGE - STATUS MAINTENANCE DIPERBARUI",
        "",
        `Kamar: ${safeText(data.room_number)}`,
        `Judul: ${safeText(data.title)}`,
        `Status terbaru: ${safeText(data.status)}`,
        "",
        "Silakan buka dashboard KosManage untuk melihat detail laporan.",
      ].join("\n");

    case "tenant_registered":
      return [
        "🏠 KOSMANAGE - PENGHUNI BARU TERDAFTAR",
        "",
        `Nama penghuni: ${safeText(data.tenant_name)}`,
        `Nomor kamar: ${safeText(data.room_number)}`,
        `Mulai sewa: ${safeText(data.start_date)}`,
        "",
        "Silakan buka dashboard KosManage untuk melihat profil penghuni.",
      ].join("\n");

    case "lease_expiring":
      return [
        "📅 KOSMANAGE - MASA SEWA AKAN BERAKHIR",
        "",
        `Nama penghuni: ${safeText(data.tenant_name)}`,
        `Nomor kamar: ${safeText(data.room_number)}`,
        `Berakhir pada: ${safeText(data.end_date)}`,
        "",
        "Silakan buka dashboard KosManage untuk konfirmasi perpanjangan.",
      ].join("\n");

    case "finance_summary":
      return [
        "📊 KOSMANAGE - RINGKASAN KEUANGAN",
        "",
        `Periode: ${safeText(data.period_label)}`,
        `Total tertagih: ${formatRupiah(data.total_due)}`,
        `Total dibayar: ${formatRupiah(data.total_paid)}`,
        `Sisa piutang: ${formatRupiah(data.total_outstanding)}`,
        "",
        "Silakan buka Laporan Keuangan di KosManage untuk detail lengkap.",
      ].join("\n");

    case "tenant_billing_created":
      return [
        "🏠 KOSMANAGE - TAGIHAN BARU",
        "",
        "Tagihan sewa kamar telah diterbitkan.",
        "",
        `Periode: ${safeText(data.billing_period)}`,
        `Kamar: ${safeText(data.room_number)}`,
        `Jumlah tagihan: ${formatRupiah(data.amount)}`,
        `Jatuh tempo: ${safeText(data.due_date)}`,
        "",
        "Silakan buka aplikasi KosManage untuk melihat detail tagihan.",
      ].join("\n");

    case "tenant_payment_reminder":
      return [
        "⏰ KOSMANAGE - PENGINGAT PEMBAYARAN",
        "",
        "Tagihan sewa kamar Anda mendekati jatuh tempo.",
        "",
        `Periode: ${safeText(data.billing_period)}`,
        `Kamar: ${safeText(data.room_number)}`,
        `Jumlah tagihan: ${formatRupiah(data.amount)}`,
        `Jatuh tempo: ${safeText(data.due_date)}`,
        "",
        "Silakan buka aplikasi KosManage untuk melakukan pembayaran.",
      ].join("\n");

    case "tenant_payment_success":
      return [
        "✅ KOSMANAGE - PEMBAYARAN BERHASIL",
        "",
        "Pembayaran sewa kamar Anda telah berhasil dikonfirmasi.",
        "",
        `Periode: ${safeText(data.billing_period)}`,
        `Kamar: ${safeText(data.room_number)}`,
        `Jumlah dibayar: ${formatRupiah(data.amount)}`,
        "Status: Lunas",
        "",
        "Terima kasih telah melakukan pembayaran tepat waktu.",
      ].join("\n");

    case "tenant_payment_status_changed":
      return [
        "🏠 KOSMANAGE - STATUS PEMBAYARAN DIPERBARUI",
        "",
        `Periode: ${safeText(data.billing_period)}`,
        `Kamar: ${safeText(data.room_number)}`,
        `Status terbaru: ${safeText(data.status)}`,
        "",
        "Silakan buka aplikasi KosManage untuk melihat detail pembayaran.",
      ].join("\n");

    case "tenant_maintenance_status_changed":
      return [
        "🔧 KOSMANAGE - STATUS LAPORAN KERUSAKAN",
        "",
        `Laporan: ${safeText(data.title)}`,
        `Kamar: ${safeText(data.room_number)}`,
        `Status terbaru: ${safeText(data.status)}`,
        "",
        "Silakan buka aplikasi KosManage untuk melihat perkembangan laporan.",
      ].join("\n");

    case "tenant_lease_expiring":
      return [
        "📅 KOSMANAGE - PENGINGAT MASA SEWA",
        "",
        "Masa sewa kamar Anda akan segera berakhir.",
        "",
        `Kamar: ${safeText(data.room_number)}`,
        `Berakhir pada: ${safeText(data.end_date)}`,
        "",
        "Silakan hubungi pemilik kos atau buka aplikasi KosManage.",
      ].join("\n");
  }
}
