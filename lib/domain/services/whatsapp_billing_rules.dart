import '../models/owner_management.dart';
import '../models/whatsapp_billing.dart';
import 'owner_display.dart';

/// Normalizes an Indonesian or E.164 phone number into Meta Cloud API format (e.g. 6281234567890).
/// Returns null if invalid.
String? normalizeWhatsAppPhoneDart(String? rawPhone) {
  if (rawPhone == null) return null;
  final cleaned = rawPhone.trim().replaceAll(RegExp(r'[\s\-().+]'), '');
  if (!RegExp(r'^\d+$').hasMatch(cleaned)) return null;

  var normalized = cleaned;
  if (normalized.startsWith('08')) {
    normalized = '62${normalized.substring(1)}';
  } else if (normalized.startsWith('8')) {
    normalized = '62$normalized';
  } else if (normalized.startsWith('0062')) {
    normalized = normalized.substring(2);
  }

  if (!RegExp(r'^[1-9]\d{9,14}$').hasMatch(normalized)) {
    return null;
  }
  return normalized;
}

bool isValidWhatsAppPhone(String? rawPhone) =>
    normalizeWhatsAppPhoneDart(rawPhone) != null;

/// Evaluates whether a billing item can be sent via WhatsApp.
/// All four guards must pass:
/// 1. Invoice is approved by Owner ('approved').
/// 2. Invoice is not already paid ('paid') and has remaining balance > 0.
/// 3. Tenant has valid active WhatsApp consent ('opted_in').
/// 4. Tenant phone is valid and matches the consented phone number.
class WhatsAppSendEligibility {
  const WhatsAppSendEligibility({
    required this.canSend,
    required this.canRetry,
    this.blockingReason,
  });

  final bool canSend;
  final bool canRetry;
  final String? blockingReason;
}

WhatsAppSendEligibility evaluateWhatsAppSendEligibility({
  required OwnerPayment payment,
  required WhatsAppConsent? consent,
}) {
  if (payment.status == 'paid' || payment.remaining <= 0) {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason: 'Tagihan sudah lunas.',
    );
  }

  if (payment.billingApprovalStatus == 'cancelled') {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason: 'Tagihan telah dibatalkan oleh Owner.',
    );
  }

  if (payment.billingApprovalStatus != 'approved') {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason: 'Tagihan harus disetujui Owner terlebih dahulu.',
    );
  }

  final normalizedTenantPhone = normalizeWhatsAppPhoneDart(payment.tenantPhone);
  if (normalizedTenantPhone == null) {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason: 'Nomor WhatsApp penghuni belum diisi atau tidak valid.',
    );
  }

  if (consent == null || !consent.isOptedIn) {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason:
          'Penghuni belum memberikan persetujuan (opt-in) komunikasi WhatsApp.',
    );
  }

  final consentedPhone = normalizeWhatsAppPhoneDart(consent.phoneNumber);
  if (consentedPhone == null || consentedPhone != normalizedTenantPhone) {
    return const WhatsAppSendEligibility(
      canSend: false,
      canRetry: false,
      blockingReason:
          'Nomor WhatsApp berubah sejak persetujuan terakhir. Wajib validasi & persetujuan ulang.',
    );
  }

  final isRetry = payment.whatsappDeliveryStatus == 'failed';
  return WhatsAppSendEligibility(
    canSend: true,
    canRetry: isRetry,
  );
}

/// Calculates the 6 KPI metrics for the WhatsApp Billing Dashboard.
WhatsAppBillingDashboardMetrics calculateWhatsAppBillingMetrics(
  Iterable<OwnerPayment> payments,
) {
  var totalBillsCount = 0;
  num totalBilledAmount = 0;
  var awaitingApprovalCount = 0;
  var sentBillsCount = 0;
  var unpaidBillsCount = 0;
  var overdueBillsCount = 0;
  var paidBillsCount = 0;
  num totalPaidAmount = 0;
  num totalOutstandingAmount = 0;

  for (final payment in payments) {
    if (payment.billingApprovalStatus == 'cancelled') {
      continue;
    }

    totalBillsCount++;
    totalBilledAmount += payment.amountDue;
    totalPaidAmount += payment.amountPaid;
    totalOutstandingAmount += payment.remaining;

    if (payment.billingApprovalStatus == 'draft' && payment.status != 'paid') {
      awaitingApprovalCount++;
    }

    if (const {'sent', 'delivered', 'read'}
        .contains(payment.whatsappDeliveryStatus)) {
      sentBillsCount++;
    }

    if (payment.status == 'paid') {
      paidBillsCount++;
    } else if (payment.status == 'overdue') {
      overdueBillsCount++;
      unpaidBillsCount++;
    } else if (payment.status == 'unpaid' || payment.status == 'partial') {
      unpaidBillsCount++;
    }
  }

  return WhatsAppBillingDashboardMetrics(
    totalBillsCount: totalBillsCount,
    totalBilledAmount: totalBilledAmount,
    awaitingApprovalCount: awaitingApprovalCount,
    sentBillsCount: sentBillsCount,
    unpaidBillsCount: unpaidBillsCount,
    overdueBillsCount: overdueBillsCount,
    paidBillsCount: paidBillsCount,
    totalPaidAmount: totalPaidAmount,
    totalOutstandingAmount: totalOutstandingAmount,
  );
}

/// Filters billing items by status chip and search query (tenant name or room number).
List<OwnerPayment> filterWhatsAppBillingItems(
  List<OwnerPayment> items, {
  String filterStatus = 'all',
  String searchQuery = '',
}) {
  final q = searchQuery.trim().toLowerCase();

  return items.where((item) {
    final matchesFilter = switch (filterStatus) {
      'all' => true,
      'draft' => item.billingApprovalStatus == 'draft' && item.status != 'paid',
      'approved' =>
        item.billingApprovalStatus == 'approved' && item.status != 'paid',
      'sent' => const {'sent', 'delivered', 'read'}
          .contains(item.whatsappDeliveryStatus),
      'failed' => item.whatsappDeliveryStatus == 'failed',
      'unpaid' => item.status == 'unpaid' || item.status == 'partial',
      'overdue' => item.status == 'overdue',
      'paid' => item.status == 'paid',
      _ => true,
    };

    if (!matchesFilter) return false;
    if (q.isEmpty) return true;

    final name = (item.tenantName ?? '').toLowerCase();
    final room = (item.roomNumber ?? '').toLowerCase();
    final period = item.billingPeriod.toLowerCase();
    final invoice = (item.invoiceNumber ?? '').toLowerCase();

    return name.contains(q) ||
        room.contains(q) ||
        period.contains(q) ||
        invoice.contains(q);
  }).toList(growable: false);
}

/// Generates the Bahasa Indonesia WhatsApp message preview for an OwnerPayment.
String buildWhatsAppInvoicePreview(OwnerPayment payment) {
  final tenantName = (payment.tenantName ?? '').trim().isEmpty
      ? 'Penghuni'
      : payment.tenantName!.trim();
  final roomNumber = (payment.roomNumber ?? '').trim().isEmpty
      ? '-'
      : payment.roomNumber!.trim();
  final amount = payment.remaining > 0 ? payment.remaining : payment.amountDue;
  final formattedAmount =
      formatRupiah(amount).replaceFirst(RegExp(r'^Rp\s+'), 'Rp');
  final formattedDueDate = formatDateId(payment.dueDate);

  return [
    'Halo $tenantName!',
    '',
    'Berikut informasi tagihan sewa kos Anda.',
    '',
    'Detail Tagihan:',
    '- Nama: $tenantName',
    '- Kamar: $roomNumber',
    '- Periode: ${payment.billingPeriod}',
    '- Total Tagihan: $formattedAmount',
    '- Jatuh Tempo: $formattedDueDate',
    '',
    'Silakan melakukan pembayaran sesuai informasi tagihan.',
    '',
    'Setelah melakukan pembayaran, silakan konfirmasi kepada pemilik kos.',
    '',
    'Terima kasih telah menjadi bagian dari KosManage.',
  ].join('\n');
}

String billingApprovalStatusLabel(String status) {
  switch (status) {
    case 'draft':
      return 'Menunggu Persetujuan';
    case 'approved':
      return 'Disetujui Owner';
    case 'cancelled':
      return 'Dibatalkan';
    case 'not_required':
      return 'Manual / Non-Bot';
    default:
      return status;
  }
}

String whatsappDeliveryStatusLabel(String status) {
  switch (status) {
    case 'not_sent':
      return 'Belum Dikirim';
    case 'queued':
      return 'Antrean';
    case 'sent':
      return 'Terkirim ke WA';
    case 'delivered':
      return 'Diterima HP';
    case 'read':
      return 'Dibaca';
    case 'failed':
      return 'Gagal Kirim';
    default:
      return status;
  }
}

String whatsappConsentStatusLabel(String status) {
  switch (status) {
    case 'opted_in':
      return 'Opt-In Aktif';
    case 'opted_out':
      return 'Opt-Out (Berhenti)';
    case 'pending':
    default:
      return 'Belum Opt-In';
  }
}

String whatsappConsentSourceLabel(String? source) {
  switch (source) {
    case 'signed_lease_agreement':
      return 'Klausul Kontrak Sewa Tertulis';
    case 'written_onboarding_form':
      return 'Formulir Pendaftaran Penghuni';
    case 'whatsapp_inbound_keyword':
      return 'Pesan Masuk WhatsApp Penghuni';
    default:
      return source ?? '-';
  }
}

String notificationTypeLabel(String type) {
  switch (type) {
    case 'initial_invoice':
      return 'Tagihan Utama';
    case 'reminder_before_due':
      return 'Pengingat H-3 Jatuh Tempo';
    case 'reminder_on_due':
      return 'Pengingat Hari Jatuh Tempo (H-0)';
    case 'reminder_overdue':
      return 'Pengingat Terlambat (H+3)';
    default:
      return type;
  }
}
