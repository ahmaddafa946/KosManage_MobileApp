import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../domain/models/telegram_settings.dart';
import '../../home/presentation/home_gate_page.dart';
import '../../owner/application/owner_module_providers.dart';

typedef DeepLinkLauncher = Future<bool> Function(Uri uri);

Future<bool> _defaultLaunchTelegramUri(Uri uri) {
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

class TelegramNotificationsPage extends ConsumerStatefulWidget {
  const TelegramNotificationsPage({
    super.key,
    this.launchDeepLink = _defaultLaunchTelegramUri,
  });

  final DeepLinkLauncher launchDeepLink;

  @override
  ConsumerState<TelegramNotificationsPage> createState() =>
      _TelegramNotificationsPageState();
}

class _TelegramNotificationsPageState
    extends ConsumerState<TelegramNotificationsPage> {
  TelegramConnectionInfo? _connection;
  NotificationPreferences _preferences = const NotificationPreferences();
  TelegramLinkInfo? _pendingLink;
  bool _loading = true;
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final repo = ref.read(telegramRepositoryProvider);
      final conn = await repo.getConnection();
      final prefs = await repo.getPreferences();
      if (!mounted) return;
      setState(() {
        _connection = conn;
        _preferences = prefs;
        if (conn != null && conn.isActive) {
          _pendingLink = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusIsError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _handleConnect() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final link = await ref.read(telegramRepositoryProvider).createLink();
      if (!mounted) return;
      setState(() => _pendingLink = link);

      if (link.deepLink != null && link.deepLink!.isNotEmpty) {
        final uri = Uri.tryParse(link.deepLink!);
        final opened = uri != null ? await widget.launchDeepLink(uri) : false;
        if (!mounted) return;
        setState(() {
          _statusIsError = false;
          _statusMessage = opened
              ? 'Telegram dibuka. Tekan Start di bot lalu klik "Periksa Status".'
              : 'Tautan dibuat (berlaku 10 menit). Buka bot @${link.botUsername ?? 'KosManageBot'} di Telegram lalu tekan Start.';
        });
      } else {
        setState(() {
          _statusIsError = true;
          _statusMessage = 'Bot Telegram belum dikonfigurasi pada server.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUnlink() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(telegramRepositoryProvider).unlink();
      if (!mounted) return;
      setState(() {
        _connection = null;
        _pendingLink = null;
        _statusIsError = false;
        _statusMessage = 'Koneksi Telegram berhasil diputuskan.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSendTest() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final res =
          await ref.read(telegramRepositoryProvider).sendTestNotification();
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusMessage = res.mocked
            ? 'Notifikasi percobaan diproses pada mode uji (mock).'
            : 'Notifikasi percobaan berhasil dikirim ke Telegram Anda.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updatePreference(NotificationPreferences next) async {
    final profile = ref.read(currentProfileProvider).value;
    if (profile == null) return;
    final previous = _preferences;
    setState(() {
      _preferences = next;
      _busy = true;
      _statusMessage = null;
    });
    try {
      final saved = await ref
          .read(telegramRepositoryProvider)
          .savePreferences(profile.id, next);
      if (!mounted) return;
      setState(() {
        _preferences = saved;
        _statusIsError = false;
        _statusMessage =
            'Preferensi notifikasi disimpan (berlaku di Web & Mobile).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preferences = previous;
        _statusIsError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLinked = _connection != null && _connection!.isActive;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pengaturan Notifikasi Telegram'),
        actions: [
          IconButton(
            tooltip: 'Periksa Status',
            onPressed: _busy ? null : _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_statusMessage != null) ...[
                  Card(
                    color: _statusIsError
                        ? colorScheme.errorContainer
                        : colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: _statusIsError
                              ? colorScheme.onErrorContainer
                              : colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.send_rounded,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Status Koneksi Telegram',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            Chip(
                              label: Text(
                                isLinked
                                    ? (_connection!.isBlocked
                                        ? 'Bot Diblokir'
                                        : 'Terhubung')
                                    : 'Belum Terhubung',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (isLinked) ...[
                          Text(
                            _connection!.displayLabel,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _connection!.isBlocked
                                ? 'Bot Telegram diblokir. Buka blokir bot lalu hubungkan ulang.'
                                : 'Akun Telegram siap menerima notifikasi KosManage.',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed:
                                    _busy || _connection!.isBlocked
                                        ? null
                                        : _handleSendTest,
                                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                                label: const Text('Kirim Notifikasi Percobaan'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _handleUnlink,
                                icon: const Icon(Icons.link_off_rounded, size: 18),
                                label: const Text('Putuskan Telegram'),
                              ),
                            ],
                          ),
                        ] else ...[
                          Text(
                            '1. Tekan "Hubungkan Telegram" untuk membuat tautan aman (berlaku 10 menit).\n'
                            '2. Tekan tombol Start pada bot Telegram KosManage.\n'
                            '3. Kembali ke aplikasi ini lalu tekan "Periksa Status".',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _busy ? null : _handleConnect,
                                icon: const Icon(Icons.link_rounded, size: 18),
                                label: const Text('Hubungkan Telegram'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _loadData,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Periksa Status'),
                              ),
                            ],
                          ),
                          if (_pendingLink?.deepLink != null) ...[
                            const SizedBox(height: 10),
                            TextButton.icon(
                              onPressed: () {
                                final uri = Uri.tryParse(_pendingLink!.deepLink!);
                                if (uri != null) {
                                  widget.launchDeepLink(uri);
                                }
                              },
                              icon: const Icon(Icons.open_in_new_rounded, size: 16),
                              label: Text(
                                'Buka @${_pendingLink!.botUsername ?? 'KosManageBot'} di Telegram',
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Preferensi Notifikasi',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Aktifkan Notifikasi Telegram'),
                        subtitle: const Text(
                          'Sakelar utama pengiriman notifikasi ke Telegram.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.telegramEnabled,
                        onChanged: _busy
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(telegramEnabled: v),
                                ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Notifikasi Pembayaran'),
                        subtitle: const Text(
                          'Pembayaran berhasil & tagihan belum dibayar.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.notifyPayments,
                        onChanged: _busy || !_preferences.telegramEnabled
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(notifyPayments: v),
                                ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Notifikasi Tagihan'),
                        subtitle: const Text(
                          'Tagihan bulanan baru diterbitkan.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.notifyBilling,
                        onChanged: _busy || !_preferences.telegramEnabled
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(notifyBilling: v),
                                ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Notifikasi Maintenance'),
                        subtitle: const Text(
                          'Laporan kerusakan baru & perubahan status perbaikan.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.notifyMaintenance,
                        onChanged: _busy || !_preferences.telegramEnabled
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(notifyMaintenance: v),
                                ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Notifikasi Masa Sewa'),
                        subtitle: const Text(
                          'Penghuni baru terdaftar & masa sewa akan berakhir.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.notifyLease,
                        onChanged: _busy || !_preferences.telegramEnabled
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(notifyLease: v),
                                ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('Ringkasan Keuangan'),
                        subtitle: const Text(
                          'Ringkasan pembayaran & piutang bulanan kos.',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: _preferences.notifyFinanceSummary,
                        onChanged: _busy || !_preferences.telegramEnabled
                            ? null
                            : (v) => _updatePreference(
                                  _preferences.copyWith(
                                    notifyFinanceSummary: v,
                                  ),
                                ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
