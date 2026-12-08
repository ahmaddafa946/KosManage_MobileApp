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

  return client
      .from('notifications')
      .stream(primaryKey: ['id'])
      .eq('profile_id', uid)
      .map((events) {
        final rows = events
            .map((event) => PaymentNotification.fromJson(event))
            .toList(growable: true)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return rows.take(50).toList(growable: false);
      });
});

final unreadNotificationCountProvider = StreamProvider.autoDispose<int>((ref) {
  final profileAsync = ref.watch(currentProfileProvider);
  final client = Supabase.instance.client;
  final uid = profileAsync.value?.id ?? client.auth.currentUser?.id;
  if (uid == null || uid.isEmpty) return Stream.value(0);

  return client
      .from('notifications')
      .stream(primaryKey: ['id'])
      .eq('profile_id', uid)
      .map((events) {
        return events.where((e) => e['is_read'] == false).length;
      });
});
