import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/repositories/owner_payments_repository.dart';
import '../../../data/repositories/owner_property_repository.dart';
import '../../../data/repositories/owner_reports_repository.dart';
import '../../../data/repositories/owner_rooms_repository.dart';
import '../../../data/repositories/owner_tenants_repository.dart';
import '../../../data/repositories/whatsapp_billing_repository.dart';
import '../../../domain/models/owner_management.dart';
import '../../../domain/models/payment_transaction.dart';
import '../../../domain/models/whatsapp_billing.dart';
import '../../home/presentation/home_gate_page.dart';

final ownerPropertyRepositoryProvider = Provider<OwnerPropertyRepository>((
  ref,
) {
  return SupabaseOwnerPropertyRepository(Supabase.instance.client);
});

final ownerRoomsRepositoryProvider = Provider<OwnerRoomsRepository>((ref) {
  return SupabaseOwnerRoomsRepository(Supabase.instance.client);
});

final ownerTenantsRepositoryProvider = Provider<OwnerTenantsRepository>((ref) {
  return SupabaseOwnerTenantsRepository(Supabase.instance.client);
});

final ownerPaymentsRepositoryProvider = Provider<OwnerPaymentsRepository>((
  ref,
) {
  return SupabaseOwnerPaymentsRepository(Supabase.instance.client);
});

final ownerReportsRepositoryProvider = Provider<OwnerReportsRepository>((ref) {
  return SupabaseOwnerReportsRepository(Supabase.instance.client);
});

final whatsappBillingRepositoryProvider = Provider<WhatsAppBillingRepository>((
  ref,
) {
  return SupabaseWhatsAppBillingRepository(Supabase.instance.client);
});

final ownerPropertyByOwnerIdProvider =
    FutureProvider.autoDispose.family<OwnerProperty, String>((
      ref,
      ownerId,
    ) async {
      if (ownerId.isEmpty) {
        throw StateError('Sesi login tidak ditemukan.');
      }
      return ref
          .watch(ownerPropertyRepositoryProvider)
          .getPrimaryProperty(ownerId);
    });

final ownerPropertyProvider = FutureProvider.autoDispose<OwnerProperty>((
  ref,
) async {
  final profile = await ref.watch(currentProfileProvider.future);
  return ref.watch(ownerPropertyByOwnerIdProvider(profile.id).future);
});

final ownerPendingCashTransactionsProvider =
    FutureProvider.autoDispose<List<PaymentTransaction>>((ref) async {
      final property = await ref.watch(ownerPropertyProvider.future);
      final repo = ref.watch(ownerPaymentsRepositoryProvider);
      return repo.getPendingCashTransactions(property.id);
    });

final whatsappConfigStatusProvider =
    FutureProvider.autoDispose<WhatsAppConfigInfo>((ref) async {
      // Tie config status lifecycle to the authenticated profile as well
      await ref.watch(currentProfileProvider.future);
      return ref
          .watch(whatsappBillingRepositoryProvider)
          .getWhatsAppConfigStatus();
    });
