import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../home/presentation/home_gate_page.dart';
import 'owner_dashboard_provider.dart';
import 'owner_data_refresh_policy.dart';
import 'owner_module_providers.dart';

/// Refreshes owner screens only after new rows arrive in watched tables.
///
/// Scoped to the active authenticated owner profile so switching accounts
/// automatically tears down the old Realtime channel and creates a fresh
/// subscription for the new account.
final ownerDataRefreshProvider = StreamProvider.autoDispose<int>((ref) {
  final profileAsync = ref.watch(currentProfileProvider);
  final activeUserId = profileAsync.value?.id;
  if (activeUserId == null || activeUserId.isEmpty) {
    return Stream<int>.value(0);
  }

  final client = Supabase.instance.client;
  final controller = StreamController<int>();
  final pendingTables = <String>{};
  var revision = 0;
  Timer? debounce;

  void flushPendingRefresh() {
    debounce = null;
    if (controller.isClosed || pendingTables.isEmpty) return;

    final changedTables = Set<String>.of(pendingTables);
    pendingTables.clear();

    // A new property may change which property is considered primary.
    if (changedTables.contains('properties')) {
      ref.invalidate(ownerPropertyByOwnerIdProvider(activeUserId));
      ref.invalidate(ownerPropertyProvider);
    }
    ref.invalidate(ownerDashboardByOwnerIdProvider(activeUserId));
    ref.invalidate(ownerDashboardProvider);
    ref.invalidate(ownerPendingCashTransactionsProvider);
    controller.add(++revision);
  }

  void queueRefresh(String table) {
    if (controller.isClosed) return;
    pendingTables.add(table);
    debounce?.cancel();
    debounce = Timer(
      const Duration(milliseconds: 350),
      flushPendingRefresh,
    );
  }

  var channel = client.channel('kosmanage-owner-insert-refresh-$activeUserId');
  for (final table in ownerRefreshTables) {
    if (!shouldRefreshOwnerData(
      table: table,
      event: PostgresChangeEvent.insert,
    )) {
      continue;
    }

    channel = channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: table,
      callback: (_) => queueRefresh(table),
    );
  }

  channel.subscribe();
  controller.add(0);

  ref.onDispose(() {
    debounce?.cancel();
    pendingTables.clear();
    unawaited(client.removeChannel(channel));
    unawaited(controller.close());
  });

  return controller.stream;
});
