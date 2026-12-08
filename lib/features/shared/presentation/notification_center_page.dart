import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/models/payment_notification.dart';
import '../../../domain/services/notification_navigation.dart';
import '../application/notification_providers.dart';
import 'app_ui.dart';

String _formatNotificationDate(String raw) {
  final parsed = DateTime.tryParse(raw)?.toLocal();
  if (parsed == null) return 'Waktu tidak diketahui';
  final day = parsed.day.toString().padLeft(2, '0');
  final month = parsed.month.toString().padLeft(2, '0');
  final hour = parsed.hour.toString().padLeft(2, '0');
  final minute = parsed.minute.toString().padLeft(2, '0');
  return '$day/$month/${parsed.year} • $hour:$minute';
}

IconData _notificationIcon(String type) {
  if (type.startsWith('maintenance_')) return Icons.build_circle_outlined;
  if (type.startsWith('payment_') ||
      type.startsWith('tenant_payment_') ||
      type.startsWith('cash_')) {
    return Icons.payments_outlined;
  }
  if (type.contains('invoice') || type.contains('billing')) {
    return Icons.receipt_long_outlined;
  }
  if (type.contains('tenant') || type.contains('lease')) {
    return Icons.people_alt_outlined;
  }
  return Icons.notifications_outlined;
}

class NotificationCenterPage extends ConsumerWidget {
  const NotificationCenterPage({super.key});

  Future<void> _markOneRead(
    BuildContext context,
    WidgetRef ref,
    PaymentNotification notification,
  ) async {
    try {
      await ref
          .read(notificationRepositoryProvider)
          .markAsRead(notification.id);
      ref.invalidate(notificationsProvider);
      ref.invalidate(unreadNotificationCountProvider);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notifikasi gagal diperbarui. Coba lagi.')),
      );
    }
  }

  Future<void> _openNotification(
    BuildContext context,
    WidgetRef ref,
    PaymentNotification notification,
  ) async {
    if (!notification.isRead) {
      try {
        await ref
            .read(notificationRepositoryProvider)
            .markAsRead(notification.id);
        ref.invalidate(notificationsProvider);
        ref.invalidate(unreadNotificationCountProvider);
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Notifikasi gagal diperbarui. Coba lagi.')),
        );
        return;
      }
    }
    if (!context.mounted) return;
    context.go(notificationDestination(notification.type));
  }

  Future<void> _markAllRead(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(notificationRepositoryProvider).markAllAsRead();
      ref.invalidate(notificationsProvider);
      ref.invalidate(unreadNotificationCountProvider);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal menandai semua notifikasi. Coba lagi.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notificationsAsync = ref.watch(notificationsProvider);
    final unreadCount = ref.watch(unreadNotificationCountProvider).value ?? 0;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Notifikasi',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (unreadCount > 0)
            TextButton.icon(
              onPressed: () => _markAllRead(context, ref),
              icon: const Icon(Icons.done_all, size: 18),
              label: const Text('Baca semua'),
            ),
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: () {
              ref.invalidate(notificationsProvider);
              ref.invalidate(unreadNotificationCountProvider);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: notificationsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => AppErrorState(
          message: 'Notifikasi belum dapat dimuat. Periksa koneksi internet.',
          onRetry: () => ref.invalidate(notificationsProvider),
        ),
        data: (notifications) {
          if (notifications.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Center(
                child: AppEmptyState(
                  icon: Icons.notifications_none_rounded,
                  title: 'Belum ada notifikasi',
                  message:
                      'Informasi maintenance, pembayaran, dan aktivitas kos akan muncul di sini.',
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(notificationsProvider);
              ref.invalidate(unreadNotificationCountProvider);
              await ref.read(notificationsProvider.future);
            },
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              itemCount: notifications.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = notifications[index];
                return Card(
                  clipBehavior: Clip.antiAlias,
                  color: item.isRead
                      ? scheme.surface
                      : scheme.primaryContainer.withValues(alpha: 0.28),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: item.isRead
                          ? scheme.surfaceContainerHighest
                          : scheme.primaryContainer,
                      foregroundColor: item.isRead
                          ? scheme.onSurfaceVariant
                          : scheme.primary,
                      child: Icon(_notificationIcon(item.type)),
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: item.isRead
                                  ? FontWeight.w600
                                  : FontWeight.w800,
                            ),
                          ),
                        ),
                        if (!item.isRead) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.message,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _formatNotificationDate(item.createdAt),
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                    trailing: item.isRead
                        ? Icon(
                            Icons.check_circle_outline,
                            color: scheme.onSurfaceVariant,
                            size: 20,
                          )
                        : IconButton(
                            tooltip: 'Tandai sudah dibaca',
                            onPressed: () => _markOneRead(context, ref, item),
                            icon: const Icon(Icons.done),
                          ),
                    onTap: () => _openNotification(context, ref, item),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
