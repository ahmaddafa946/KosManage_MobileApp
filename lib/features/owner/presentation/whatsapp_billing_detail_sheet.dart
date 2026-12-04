import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/owner_management.dart';
import '../../../domain/models/whatsapp_billing.dart';
import '../../../domain/services/owner_display.dart';
import '../../../domain/services/whatsapp_billing_rules.dart';
import '../../shared/presentation/app_ui.dart';
import '../application/owner_module_providers.dart';

class WhatsAppBillingDetailSheet extends ConsumerStatefulWidget {
  const WhatsAppBillingDetailSheet({
    super.key,
    required this.initialPayment,
    required this.initialConsent,
    required this.onChanged,
  });

  final OwnerPayment initialPayment;
  final WhatsAppConsent? initialConsent;
  final VoidCallback onChanged;

  @override
  ConsumerState<WhatsAppBillingDetailSheet> createState() =>
      _WhatsAppBillingDetailSheetState();
}

class _WhatsAppBillingDetailSheetState
    extends ConsumerState<WhatsAppBillingDetailSheet> {
  late OwnerPayment _payment;
  WhatsAppConsent? _consent;
  List<BillingNotificationLog> _history = const [];
  bool _loadingHistory = true;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _payment = widget.initialPayment;
    _consent = widget.initialConsent;
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    setState(() => _loadingHistory = true);
    try {
      final repo = ref.read(whatsappBillingRepositoryProvider);
      final historyFuture = repo.getNotificationHistory(_payment.id);
      final consentFuture = _payment.tenantId != null
          ? repo.getTenantConsent(_payment.tenantId!)
          : Future<WhatsAppConsent?>.value(null);

      final results = await Future.wait([historyFuture, consentFuture]);
      if (!mounted) return;
      setState(() {
        _history = results[0] as List<BillingNotificationLog>;
        _consent = (results[1] as WhatsAppConsent?) ?? _consent;
        _loadingHistory = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _approveBill() async {
    setState(() => _processing = true);
    try {
      await ref.read(whatsappBillingRepositoryProvider).approveBill(_payment.id);
      setState(() {
        _payment = OwnerPayment(
          id: _payment.id,
          billingPeriod: _payment.billingPeriod,
          dueDate: _payment.dueDate,
          amountDue: _payment.amountDue,
          amountPaid: _payment.amountPaid,
          status: _payment.status,
          billingApprovalStatus: 'approved',
          whatsappDeliveryStatus: _payment.whatsappDeliveryStatus,
          whatsappLastSentAt: _payment.whatsappLastSentAt,
          invoiceNumber: _payment.invoiceNumber,
          tenantId: _payment.tenantId,
          tenantName: _payment.tenantName,
          tenantPhone: _payment.tenantPhone,
          roomNumber: _payment.roomNumber,
          paymentDate: _payment.paymentDate,
          paymentMethod: _payment.paymentMethod,
          notes: _payment.notes,
        );
      });
      widget.onChanged();
      _showSnack('Tagihan berhasil disetujui. Siap dikirim via WhatsApp.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _cancelBill() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan Tagihan?'),
        content: const Text(
          'Tagihan yang dibatalkan tidak akan dikirimkan melalui WhatsApp.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Batalkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _processing = true);
    try {
      await ref.read(whatsappBillingRepositoryProvider).cancelBill(_payment.id);
      setState(() {
        _payment = OwnerPayment(
          id: _payment.id,
          billingPeriod: _payment.billingPeriod,
          dueDate: _payment.dueDate,
          amountDue: _payment.amountDue,
          amountPaid: _payment.amountPaid,
          status: _payment.status,
          billingApprovalStatus: 'cancelled',
          whatsappDeliveryStatus: _payment.whatsappDeliveryStatus,
          invoiceNumber: _payment.invoiceNumber,
          tenantId: _payment.tenantId,
          tenantName: _payment.tenantName,
          tenantPhone: _payment.tenantPhone,
          roomNumber: _payment.roomNumber,
        );
      });
      widget.onChanged();
      _showSnack('Tagihan telah dibatalkan.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _sendOrRetryWhatsApp({required bool isRetry}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isRetry ? 'Kirim Ulang Tagihan?' : 'Kirim Tagihan WhatsApp?'),
        content: Text(
          'Pesan tagihan periode ${_payment.billingPeriod} sebesar ${formatRupiah(_payment.remaining)} akan dikirim ke nomor ${_payment.tenantPhone ?? "-"} (${_payment.tenantName ?? "Penghuni"}).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text(isRetry ? 'Kirim Ulang' : 'Kirim Sekarang'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _processing = true);
    try {
      await ref
          .read(whatsappBillingRepositoryProvider)
          .sendBill(_payment.id, isRetry: isRetry);

      setState(() {
        _payment = OwnerPayment(
          id: _payment.id,
          billingPeriod: _payment.billingPeriod,
          dueDate: _payment.dueDate,
          amountDue: _payment.amountDue,
          amountPaid: _payment.amountPaid,
          status: _payment.status,
          billingApprovalStatus: _payment.billingApprovalStatus,
          whatsappDeliveryStatus: 'sent',
          whatsappLastSentAt: DateTime.now().toIso8601String(),
          invoiceNumber: _payment.invoiceNumber,
          tenantId: _payment.tenantId,
          tenantName: _payment.tenantName,
          tenantPhone: _payment.tenantPhone,
          roomNumber: _payment.roomNumber,
        );
      });
      await _loadDetails();
      widget.onChanged();
      _showSnack('Tagihan berhasil dikirim melalui WhatsApp!');
    } catch (e) {
      await _loadDetails();
      widget.onChanged();
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _openConsentDialog() async {
    final tenantId = _payment.tenantId;
    if (tenantId == null) return;

    final phoneController = TextEditingController(
      text: _payment.tenantPhone ?? _consent?.phoneNumber ?? '',
    );
    final evidenceController = TextEditingController(
      text: _consent?.notes ?? '',
    );
    var selectedSource =
        _consent?.consentSource ?? 'signed_lease_agreement';
    String? dialogError;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Kelola Persetujuan WhatsApp'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Penghuni harus benar-benar memberikan persetujuan sebelum menerima penagihan WhatsApp.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Nomor WhatsApp Penghuni',
                    hintText: '0812xxxx atau 62812xxxx',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedSource,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Sumber Bukti Persetujuan',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'signed_lease_agreement',
                      child: Text(
                        'Klausul Kontrak Sewa Tertulis',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'written_onboarding_form',
                      child: Text(
                        'Formulir Pendaftaran Penghuni',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'whatsapp_inbound_keyword',
                      child: Text(
                        'Pesan Masuk WhatsApp Penghuni',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setDialogState(() => selectedSource = val);
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: evidenceController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Referensi Bukti Persetujuan (Wajib)',
                    hintText:
                        'Contoh: Kontrak Sewa Kamar 101 Tgl 01 Nov 2026',
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (_consent?.isOptedIn == true)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(ctx, 'opt_out'),
                child: const Text('Opt-Out (Berhenti)'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final normalized =
                    normalizeWhatsAppPhoneDart(phoneController.text);
                if (normalized == null) {
                  setDialogState(
                    () => dialogError = 'Nomor WhatsApp tidak valid.',
                  );
                  return;
                }
                if (evidenceController.text.trim().length < 10) {
                  setDialogState(
                    () => dialogError =
                        'Referensi bukti persetujuan minimal 10 karakter.',
                  );
                  return;
                }
                Navigator.pop(ctx, 'opt_in');
              },
              child: const Text('Simpan Opt-In'),
            ),
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;

    setState(() => _processing = true);
    try {
      final repo = ref.read(whatsappBillingRepositoryProvider);
      if (action == 'opt_in') {
        final updated = await repo.recordOptInConsent(
          tenantId: tenantId,
          phoneNumber: phoneController.text,
          consentSource: selectedSource,
          evidenceNotes: evidenceController.text,
        );
        setState(() {
          _consent = updated;
          _payment = OwnerPayment(
            id: _payment.id,
            billingPeriod: _payment.billingPeriod,
            dueDate: _payment.dueDate,
            amountDue: _payment.amountDue,
            amountPaid: _payment.amountPaid,
            status: _payment.status,
            billingApprovalStatus: _payment.billingApprovalStatus,
            whatsappDeliveryStatus: _payment.whatsappDeliveryStatus,
            invoiceNumber: _payment.invoiceNumber,
            tenantId: _payment.tenantId,
            tenantName: _payment.tenantName,
            tenantPhone: updated.phoneNumber,
            roomNumber: _payment.roomNumber,
          );
        });
        widget.onChanged();
        _showSnack('Persetujuan WhatsApp (Opt-In) berhasil disimpan.');
      } else if (action == 'opt_out') {
        final updated = await repo.recordOptOutConsent(
          tenantId: tenantId,
          optOutReason: 'Dihentikan atas permintaan penghuni',
        );
        setState(() => _consent = updated);
        widget.onChanged();
        _showSnack('Status komunikasi diubah menjadi Opt-Out.');
      }
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _openVerifyPaymentDialog() async {
    var selectedMethod = 'transfer';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Verifikasi Pembayaran Manual'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pastikan Anda telah memeriksa bukti transfer atau menerima uang tunai sebesar ${formatRupiah(_payment.remaining)} dari ${_payment.tenantName ?? "Penghuni"}.',
                style: const TextStyle(fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selectedMethod,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Metode Pembayaran Diterima',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'transfer',
                    child: Text('Transfer Bank Manual'),
                  ),
                  DropdownMenuItem(
                    value: 'cash',
                    child: Text('Pembayaran Tunai (Cash)'),
                  ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setDialogState(() => selectedMethod = val);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.verified_outlined, size: 18),
              label: const Text('Konfirmasi Lunas'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _processing = true);
    try {
      await ref.read(whatsappBillingRepositoryProvider).verifyManualPayment(
            paymentId: _payment.id,
            paymentMethod: selectedMethod,
          );
      setState(() {
        _payment = OwnerPayment(
          id: _payment.id,
          billingPeriod: _payment.billingPeriod,
          dueDate: _payment.dueDate,
          amountDue: _payment.amountDue,
          amountPaid: _payment.amountDue,
          status: 'paid',
          billingApprovalStatus: _payment.billingApprovalStatus,
          whatsappDeliveryStatus: _payment.whatsappDeliveryStatus,
          invoiceNumber: _payment.invoiceNumber,
          tenantId: _payment.tenantId,
          tenantName: _payment.tenantName,
          tenantPhone: _payment.tenantPhone,
          roomNumber: _payment.roomNumber,
          paymentMethod: selectedMethod,
        );
      });
      widget.onChanged();
      _showSnack('Pembayaran berhasil diverifikasi menjadi LUNAS.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final eligibility = evaluateWhatsAppSendEligibility(
      payment: _payment,
      consent: _consent,
    );
    final previewText = buildWhatsAppInvoicePreview(_payment);
    final isPaid = _payment.status == 'paid';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _payment.tenantName ?? 'Detail Tagihan',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Kamar ${_payment.roomNumber ?? "-"} · Periode ${_payment.billingPeriod}',
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                AppStatusChip(
                  label: paymentStatusLabel(_payment.status),
                  tone: paymentTone(_payment.status),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Status Badges Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    _InfoRow(
                      label: 'Nomor Invoice',
                      value: _payment.invoiceNumber ?? '-',
                    ),
                    _InfoRow(
                      label: 'Total Tagihan',
                      value: formatRupiah(_payment.amountDue),
                    ),
                    _InfoRow(
                      label: 'Sisa Tagihan',
                      value: formatRupiah(_payment.remaining),
                    ),
                    _InfoRow(
                      label: 'Jatuh Tempo',
                      value: formatDateId(_payment.dueDate),
                    ),
                    _InfoRow(
                      label: 'Status Persetujuan Owner',
                      value: billingApprovalStatusLabel(
                        _payment.billingApprovalStatus,
                      ),
                    ),
                    _InfoRow(
                      label: 'Status Pengiriman WhatsApp',
                      value: whatsappDeliveryStatusLabel(
                        _payment.whatsappDeliveryStatus,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // WhatsApp & Consent Section
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Nomor & Persetujuan WhatsApp Penghuni',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        AppStatusChip(
                          label: whatsappConsentStatusLabel(
                            _consent?.consentStatus ?? 'pending',
                          ),
                          tone: _consent?.isOptedIn == true
                              ? AppTone.success
                              : _consent?.isOptedOut == true
                                  ? AppTone.danger
                                  : AppTone.warning,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _InfoRow(
                      label: 'Nomor WhatsApp',
                      value: _payment.tenantPhone ??
                          _consent?.phoneNumber ??
                          'Belum diisi',
                    ),
                    if (_consent?.consentSource != null)
                      _InfoRow(
                        label: 'Sumber Persetujuan',
                        value: whatsappConsentSourceLabel(
                          _consent?.consentSource,
                        ),
                      ),
                    if (_consent?.notes?.isNotEmpty == true)
                      _InfoRow(
                        label: 'Bukti Persetujuan',
                        value: _consent!.notes!,
                      ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: _processing ? null : _openConsentDialog,
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: const Text('Catat / Ubah Persetujuan'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // WhatsApp Message Preview
            Card(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.chat_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Preview Pesan WhatsApp (Bahasa Indonesia)',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    Text(
                      previewText,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Guard Banner if cannot send yet
            if (!eligibility.canSend &&
                eligibility.blockingReason != null &&
                !isPaid)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: Colors.amber.shade900,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          eligibility.blockingReason!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Action Buttons: Approval & Cancellation
            if (!isPaid && _payment.billingApprovalStatus != 'approved') ...[
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _processing ? null : _approveBill,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('Setujui Tagihan'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_payment.billingApprovalStatus != 'cancelled')
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      onPressed: _processing ? null : _cancelBill,
                      icon: const Icon(Icons.cancel_outlined, size: 18),
                      label: const Text('Batalkan'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],

            // Action Buttons: Send / Retry WhatsApp & Verify Payment
            if (!isPaid) ...[
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (!_processing && eligibility.canSend)
                          ? () => _sendOrRetryWhatsApp(
                                isRetry: eligibility.canRetry,
                              )
                          : null,
                      icon: Icon(
                        eligibility.canRetry
                            ? Icons.replay_rounded
                            : Icons.send_rounded,
                        size: 18,
                      ),
                      label: Text(
                        eligibility.canRetry
                            ? 'Kirim Ulang WhatsApp'
                            : 'Kirim Tagihan WhatsApp',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _processing ? null : _openVerifyPaymentDialog,
                      icon: const Icon(Icons.payments_outlined, size: 18),
                      label: const Text(
                        'Verifikasi Pembayaran (Transfer / Tunai)',
                      ),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 20),
            const Text(
              'Riwayat Pengiriman Pesan & Pengingat',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 8),
            if (_loadingHistory)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_history.isEmpty)
              Text(
                'Belum ada riwayat pengiriman pesan WhatsApp untuk tagihan ini.',
                style: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              ..._history.map(
                (log) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              notificationTypeLabel(log.notificationType),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            AppStatusChip(
                              label: whatsappDeliveryStatusLabel(log.status),
                              tone: log.status == 'failed'
                                  ? AppTone.danger
                                  : const {'sent', 'delivered', 'read'}
                                          .contains(log.status)
                                      ? AppTone.success
                                      : AppTone.info,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Tujuan: ${log.recipientPhone} · Template: ${log.templateName}',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (log.errorMessage != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Error: ${log.errorMessage}',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 145,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
