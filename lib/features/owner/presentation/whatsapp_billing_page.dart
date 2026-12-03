import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/models/owner_management.dart';
import '../../../domain/models/whatsapp_billing.dart';
import '../../../domain/services/owner_display.dart';
import '../../../domain/services/whatsapp_billing_rules.dart';
import '../../shared/presentation/app_ui.dart';
import '../application/owner_data_refresh_provider.dart';
import '../application/owner_module_providers.dart';
import 'whatsapp_billing_detail_sheet.dart';

class WhatsAppBillingPage extends ConsumerStatefulWidget {
  const WhatsAppBillingPage({super.key});

  @override
  ConsumerState<WhatsAppBillingPage> createState() =>
      _WhatsAppBillingPageState();
}

class _WhatsAppBillingPageState extends ConsumerState<WhatsAppBillingPage> {
  String _filterStatus = 'all';
  String _searchQuery = '';
  bool _actionLoading = false;

  Future<WhatsAppBillingOverviewData> _loadOverview(
    OwnerProperty property,
  ) async {
    final repo = ref.read(whatsappBillingRepositoryProvider);
    final results = await Future.wait([
      repo.getBillingPayments(property.id),
      repo.getPropertyConsents(property.id),
    ]);
    return WhatsAppBillingOverviewData(
      property: property,
      payments: results[0] as List<OwnerPayment>,
      consentsByTenantId: results[1] as Map<String, WhatsAppConsent>,
    );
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

  Future<void> _generateDrafts(OwnerProperty property) async {
    setState(() => _actionLoading = true);
    try {
      final count = await ref
          .read(whatsappBillingRepositoryProvider)
          .generateDraftInvoices(property.id);
      if (!mounted) return;
      setState(() {});
      _showSnack(
        count > 0
            ? '$count draft tagihan baru berhasil disiapkan untuk persetujuan Owner.'
            : 'Seluruh penghuni aktif sudah memiliki tagihan untuk periode berjalan.',
      );
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _dispatchDueReminders(OwnerProperty property) async {
    setState(() => _actionLoading = true);
    try {
      final result = await ref
          .read(whatsappBillingRepositoryProvider)
          .sendDueReminders(property.id);
      final sent = (result['sent_count'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      setState(() {});
      _showSnack(
        sent > 0
            ? '$sent pengingat jatuh tempo berhasil dikirim via WhatsApp.'
            : 'Tidak ada tagihan yang memerlukan pengiriman pengingat (D-3/D-0/D+3) saat ini.',
      );
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Bad state: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  void _openDetail(
    OwnerPayment payment,
    WhatsAppConsent? consent,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => WhatsAppBillingDetailSheet(
        initialPayment: payment,
        initialConsent: consent,
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ownerDataRefreshProvider);
    final propertyAsync = ref.watch(ownerPropertyProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('WhatsApp Billing Bot'),
        actions: [
          IconButton(
            tooltip: 'Konfigurasi WhatsApp Business',
            onPressed: () => context.push('/owner/whatsapp-config'),
            icon: const Icon(Icons.settings_suggest_outlined),
          ),
        ],
      ),
      body: propertyAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => AppErrorState(
          message: error.toString().replaceFirst('Bad state: ', ''),
          onRetry: () => ref.invalidate(ownerPropertyProvider),
        ),
        data: (property) => FutureBuilder<WhatsAppBillingOverviewData>(
          future: _loadOverview(property),
          builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return AppErrorState(
              message: snapshot.error
                      ?.toString()
                      .replaceFirst('Bad state: ', '') ??
                  'Data WhatsApp Billing belum dapat dimuat.',
              onRetry: () => setState(() {}),
            );
          }

          final overview = snapshot.data!;
          final metrics = calculateWhatsAppBillingMetrics(overview.payments);
          final filteredItems = filterWhatsAppBillingItems(
            overview.payments,
            filterStatus: _filterStatus,
            searchQuery: _searchQuery,
          );

          return RefreshIndicator(
            onRefresh: () async => setState(() {}),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                // Top Action Header
                _BillingHeaderBanner(
                  propertyName: overview.property.name,
                  metrics: metrics,
                  loading: _actionLoading,
                  onGenerateDrafts: () => _generateDrafts(overview.property),
                  onSendReminders: () =>
                      _dispatchDueReminders(overview.property),
                ),
                const SizedBox(height: 16),

                // Section A: WhatsApp Billing Dashboard KPIs (6 Metrics)
                Text(
                  'Ringkasan WhatsApp Billing',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                _BillingDashboardGrid(metrics: metrics),
                const SizedBox(height: 20),

                // Section B: Billing List Search & Filters
                Text(
                  'Daftar Tagihan Penghuni (${filteredItems.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                AppSearchField(
                  hint: 'Cari nama penghuni, nomor kamar, atau periode...',
                  onChanged: (value) => setState(() => _searchQuery = value),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('Semua', 'all'),
                      _buildFilterChip('Menunggu Persetujuan', 'draft'),
                      _buildFilterChip('Disetujui', 'approved'),
                      _buildFilterChip('Terkirim WA', 'sent'),
                      _buildFilterChip('Belum Dibayar', 'unpaid'),
                      _buildFilterChip('Terlambat', 'overdue'),
                      _buildFilterChip('Lunas', 'paid'),
                      _buildFilterChip('Gagal Kirim', 'failed'),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                if (filteredItems.isEmpty)
                  AppEmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Belum Ada Tagihan Sesuai Filter',
                    message:
                        'Buat draft tagihan otomatis dari data penghuni aktif atau ubah filter pencarian.',
                    action: FilledButton.icon(
                      onPressed: _actionLoading
                          ? null
                          : () => _generateDrafts(overview.property),
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text('Buat Draft Tagihan Periode Ini'),
                    ),
                  )
                else
                  ...filteredItems.map((payment) {
                    final consent = payment.tenantId != null
                        ? overview.consentsByTenantId[payment.tenantId!]
                        : null;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _WhatsAppBillingItemCard(
                        payment: payment,
                        consent: consent,
                        onTap: () => _openDetail(payment, consent),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        label: Text(label),
        selected: _filterStatus == value,
        onSelected: (_) => setState(() => _filterStatus = value),
      ),
    );
  }
}

class _BillingHeaderBanner extends StatelessWidget {
  const _BillingHeaderBanner({
    required this.propertyName,
    required this.metrics,
    required this.loading,
    required this.onGenerateDrafts,
    required this.onSendReminders,
  });

  final String propertyName;
  final WhatsAppBillingDashboardMetrics metrics;
  final bool loading;
  final VoidCallback onGenerateDrafts;
  final VoidCallback onSendReminders;

  @override
  Widget build(BuildContext context) {
    final percent = (metrics.collectionRatio * 100).round();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Penagihan Otomatis · $propertyName',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$percent% Terkumpul',
                  style: const TextStyle(
                    color: Color(0xFF34D399),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            formatRupiah(metrics.totalBilledAmount),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Lunas: ${formatRupiah(metrics.totalPaidAmount)} · Sisa: ${formatRupiah(metrics.totalOutstandingAmount)}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: metrics.collectionRatio,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              valueColor: const AlwaysStoppedAnimation<Color>(
                Color(0xFF10B981),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: loading ? null : onGenerateDrafts,
                icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                label: const Text('Buat Draft Tagihan'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.35),
                  ),
                ),
                onPressed: loading ? null : onSendReminders,
                icon: const Icon(Icons.notifications_active_outlined, size: 17),
                label: const Text('Kirim Reminder Jatuh Tempo'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BillingDashboardGrid extends StatelessWidget {
  const _BillingDashboardGrid({required this.metrics});

  final WhatsAppBillingDashboardMetrics metrics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Total Tagihan',
                value: '${metrics.totalBillsCount} Tagihan',
                subtitle: formatRupiah(metrics.totalBilledAmount),
                icon: Icons.receipt_long_outlined,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Menunggu Persetujuan',
                value: '${metrics.awaitingApprovalCount} Draft',
                subtitle: 'Perlu review Owner',
                icon: Icons.pending_actions_outlined,
                color: Colors.amber.shade800,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Tagihan Terkirim',
                value: '${metrics.sentBillsCount} Pesan',
                subtitle: 'Via WhatsApp Cloud API',
                icon: Icons.mark_chat_read_outlined,
                color: const Color(0xFF0284C7),
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Belum Dibayar',
                value: '${metrics.unpaidBillsCount} Tagihan',
                subtitle: formatRupiah(metrics.totalOutstandingAmount),
                icon: Icons.hourglass_bottom_rounded,
                color: Colors.orange.shade800,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Tagihan Terlambat',
                value: '${metrics.overdueBillsCount} Tagihan',
                subtitle: 'Melewati jatuh tempo',
                icon: Icons.warning_amber_rounded,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _MetricCard(
                label: 'Total Pembayaran Lunas',
                value: formatRupiah(metrics.totalPaidAmount),
                subtitle: '${metrics.paidBillsCount} tagihan selesai',
                icon: Icons.verified_outlined,
                color: const Color(0xFF10B981),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    this.color,
  });

  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = color ?? scheme.primary;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: activeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 19, color: activeColor),
            ),
            const SizedBox(height: 10),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WhatsAppBillingItemCard extends StatelessWidget {
  const _WhatsAppBillingItemCard({
    required this.payment,
    required this.consent,
    required this.onTap,
  });

  final OwnerPayment payment;
  final WhatsAppConsent? consent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final approvalTone = switch (payment.billingApprovalStatus) {
      'approved' => AppTone.success,
      'draft' => AppTone.warning,
      'cancelled' => AppTone.danger,
      _ => AppTone.neutral,
    };
    final deliveryTone = switch (payment.whatsappDeliveryStatus) {
      'sent' || 'delivered' || 'read' => AppTone.info,
      'failed' => AppTone.danger,
      _ => AppTone.neutral,
    };

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      payment.tenantName ?? 'Penghuni',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppStatusChip(
                    label: paymentStatusLabel(payment.status),
                    tone: paymentTone(payment.status),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Kamar ${payment.roomNumber ?? "-"} · Periode ${payment.billingPeriod} · Jatuh Tempo ${formatDateId(payment.dueDate)}',
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatRupiah(payment.amountDue),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    payment.tenantPhone ?? 'No. WA belum diisi',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const Divider(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  AppStatusChip(
                    label: billingApprovalStatusLabel(
                      payment.billingApprovalStatus,
                    ),
                    tone: approvalTone,
                  ),
                  AppStatusChip(
                    label: whatsappDeliveryStatusLabel(
                      payment.whatsappDeliveryStatus,
                    ),
                    tone: deliveryTone,
                  ),
                  AppStatusChip(
                    label: whatsappConsentStatusLabel(
                      consent?.consentStatus ?? 'pending',
                    ),
                    tone: consent?.isOptedIn == true
                        ? AppTone.success
                        : AppTone.warning,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
