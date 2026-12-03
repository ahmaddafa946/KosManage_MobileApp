import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/repositories/owner_dashboard_repository.dart';
import '../../../domain/models/owner_dashboard_data.dart';
import '../../home/presentation/home_gate_page.dart';

final ownerDashboardRepositoryProvider = Provider<OwnerDashboardRepository>((
  ref,
) {
  return SupabaseOwnerDashboardRepository(Supabase.instance.client);
});

final ownerDashboardByOwnerIdProvider =
    FutureProvider.autoDispose.family<OwnerDashboardData, String>((
      ref,
      ownerId,
    ) async {
      if (ownerId.isEmpty) {
        throw StateError('Tidak ada sesi login.');
      }
      return ref.watch(ownerDashboardRepositoryProvider).load(ownerId);
    });

final ownerDashboardProvider =
    FutureProvider.autoDispose<OwnerDashboardData>((ref) async {
      final profile = await ref.watch(currentProfileProvider.future);
      return ref.watch(ownerDashboardByOwnerIdProvider(profile.id).future);
    });
