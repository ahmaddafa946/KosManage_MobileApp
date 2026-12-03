import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/models/whatsapp_billing.dart';
import '../../shared/presentation/app_ui.dart';
import '../application/owner_module_providers.dart';

class WhatsAppConfigPage extends ConsumerWidget {
  const WhatsAppConfigPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configAsync = ref.watch(whatsappConfigStatusProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Konfigurasi WhatsApp Business'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang status',
            onPressed: () => ref.invalidate(whatsappConfigStatusProvider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: configAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => AppErrorState(
          message: error.toString().replaceFirst('Bad state: ', ''),
          onRetry: () => ref.invalidate(whatsappConfigStatusProvider),
        ),
        data: (config) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(whatsappConfigStatusProvider);
            await ref.read(whatsappConfigStatusProvider.future);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _ConnectionBanner(config: config),
              const SizedBox(height: 16),
              if (config.hasConfigurationError) ...[
                Card(
                  color: scheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Kesalahan Konfigurasi Production',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                config.configurationError ??
                                    'Kredensial Meta WhatsApp Cloud API belum dikonfigurasi.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              AppSectionCard(
                title: 'Status Koneksi & Identitas Bisnis',
                icon: Icons.chat_bubble_outline_rounded,
                child: Column(
                  children: [
                    _ConfigRow(
                      label: 'Mode Integrasi',
                      value: config.isLiveMode
                          ? 'Live (Meta WhatsApp Cloud API)'
                          : config.isMockMode
                              ? 'Mock / Sandbox Development'
                              : 'Error Konfigurasi Production',
                      badgeTone: config.isLiveMode
                          ? AppTone.success
                          : config.isMockMode
                              ? AppTone.warning
                              : AppTone.danger,
                    ),
                    _ConfigRow(
                      label: 'Nomor WhatsApp Bisnis',
                      value: config.businessPhoneDisplay,
                    ),
                    _ConfigRow(
                      label: 'Versi Meta Graph API',
                      value: config.apiVersion,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              AppSectionCard(
                title: 'Status Kredensial & Webhook (Backend)',
                icon: Icons.verified_user_outlined,
                child: Column(
                  children: [
                    _SecretStatusRow(
                      label: 'Meta System User Access Token',
                      isConfigured: config.accessTokenConfigured,
                    ),
                    _SecretStatusRow(
                      label: 'WhatsApp Phone Number ID',
                      isConfigured: config.phoneNumberIdConfigured,
                    ),
                    _SecretStatusRow(
                      label: 'Meta App Secret (HMAC-SHA256 Webhook)',
                      isConfigured: config.appSecretConfigured,
                    ),
                    _SecretStatusRow(
                      label: 'Webhook Verify Token',
                      isConfigured: config.webhookVerifyTokenConfigured,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              AppSectionCard(
                title: 'Template Pesan WhatsApp (Bahasa Indonesia)',
                icon: Icons.description_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ConfigRow(
                      label: 'Template Tagihan Utama',
                      value: config.invoiceTemplateName,
                      badgeTone: AppTone.info,
                    ),
                    _ConfigRow(
                      label: 'Template Pengingat (D-3, D-0, D+3)',
                      value: config.reminderTemplateName,
                      badgeTone: AppTone.info,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Pengiriman di luar jendela 24 jam menggunakan template resmi yang telah disetujui Meta.',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        color: scheme.primary,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Keamanan Kredensial: Seluruh Access Token, App Secret, dan Service Role Key disimpan secara eksklusif di Supabase Secrets backend dan tidak pernah diekspos ke aplikasi mobile.',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner({required this.config});

  final WhatsAppConfigInfo config;

  @override
  Widget build(BuildContext context) {
    final isLive = config.isLiveMode;
    final hasErr = config.hasConfigurationError;

    final Color bgColor = hasErr
        ? const Color(0xFF7F1D1D)
        : isLive
            ? const Color(0xFF065F46)
            : const Color(0xFF1E293B);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  hasErr
                      ? Icons.warning_amber_rounded
                      : isLive
                          ? Icons.check_circle_outline_rounded
                          : Icons.science_outlined,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasErr
                          ? 'Konfigurasi Meta Belum Lengkap'
                          : isLive
                              ? 'Terhubung ke Meta Cloud API'
                              : 'Mode Simulasi Lokal (Mock Provider)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Graph API ${config.apiVersion} · ${config.businessPhoneDisplay}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConfigRow extends StatelessWidget {
  const _ConfigRow({
    required this.label,
    required this.value,
    this.badgeTone,
  });

  final String label;
  final String value;
  final AppTone? badgeTone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: Align(
              alignment: Alignment.centerRight,
              child: badgeTone != null
                  ? AppStatusChip(label: value, tone: badgeTone!)
                  : Text(
                      value,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SecretStatusRow extends StatelessWidget {
  const _SecretStatusRow({
    required this.label,
    required this.isConfigured,
  });

  final String label;
  final bool isConfigured;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          AppStatusChip(
            label: isConfigured ? 'Terkonfigurasi' : 'Belum Diset',
            tone: isConfigured ? AppTone.success : AppTone.warning,
          ),
        ],
      ),
    );
  }
}
