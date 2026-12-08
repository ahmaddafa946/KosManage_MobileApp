import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/repositories/notification_repository.dart';
import '../../../domain/models/payment_notification.dart';
import '../../home/presentation/home_gate_page.dart';

final notificationRepositoryProvider = Provider<NotificationRepository>((ref) {
  return SupabaseNotificationRepository(Supabase.instance.client);
});

final notificationsProvider =
    StreamProvider.autoDispose<List<PaymentNotification>>((ref) {
  final profileAsync = ref.watch(currentProfileProvider);
  final client = Supabase.instance.client;
  final uid = profileAsync.value?.id ?? client.auth.currentUser?.id;
  if (uid == null || uid.isEmpty) {
    return Stream.value(const <PaymentNotification>[]);
  }

  // Apply the row limit in the Supabase query itself. Taking 50 after the
  // stream emits does not limit the initial database result or SDK memory.
  return client
      .from('notifications')
      .stream(primaryKey: ['id'])
      .eq('profile_id', uid)
      .order('created_at', ascending: false)
      .limit(50)
      .map((events) => events
          .map(PaymentNotification.fromJson)
          .toList(growable: false));
});

final unreadNotificationCountProvider = StreamProvider.autoDispose<int>((ref) {
  final profileAsync = ref.watch(currentProfileProvider);
  final client = Supabase.instance.client;
  final uid = profileAsync.value?.id ?? client.auth.currentUser?.id;
  if (uid == null || uid.isEmpty) return Stream.value(0);

  // The unread count must cover the full history, not only the latest 50 rows.
  // Use a filtered COUNT query in response to Realtime changes rather than
  // streaming every notification row into memory.
  final controller = StreamController<int>();
  var disposed = false;
  var latestRequest = 0;

  Future<void> refreshCount() async {
    final request = ++latestRequest;
    try {
      final count = await client
          .from('notifications')
          .count(CountOption.exact)
          .eq('profile_id', uid)
          .eq('is_read', false);

      if (!disposed && request == latestRequest) {
        controller.add(count);
      }
    } catch (error, stackTrace) {
      if (!disposed && request == latestRequest) {
        controller.addError(error, stackTrace);
      }
    }
  }

  final channel = client.channel('notification-unread:$uid');
  channel.onPostgresChanges(
    event: PostgresChangeEvent.all,
    schema: 'public',
    table: 'notifications',
    filter: PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'profile_id',
      value: uid,
    ),
    callback: (_) => unawaited(refreshCount()),
  );
  // Load the badge count even if the Realtime handshake is unavailable.
  unawaited(refreshCount());
  channel.subscribe((status, [error]) {
    if (status == RealtimeSubscribeStatus.subscribed) {
      unawaited(refreshCount());
    } else if (status == RealtimeSubscribeStatus.channelError ||
        status == RealtimeSubscribeStatus.timedOut) {
      if (!disposed) {
        controller.addError(StateError('Pembaruan jumlah notifikasi terputus.'));
      }
    }
  });

  ref.onDispose(() {
    disposed = true;
    unawaited(client.removeChannel(channel));
    unawaited(controller.close());
  });

  return controller.stream;
});
