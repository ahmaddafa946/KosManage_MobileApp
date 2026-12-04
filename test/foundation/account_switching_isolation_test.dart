import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kos_manage_mobile/data/repositories/owner_dashboard_repository.dart';
import 'package:kos_manage_mobile/data/repositories/owner_payments_repository.dart';
import 'package:kos_manage_mobile/data/repositories/owner_property_repository.dart';
import 'package:kos_manage_mobile/data/repositories/owner_rooms_repository.dart';
import 'package:kos_manage_mobile/data/repositories/owner_tenants_repository.dart';
import 'package:kos_manage_mobile/domain/models/app_role.dart';
import 'package:kos_manage_mobile/domain/models/owner_dashboard_data.dart';
import 'package:kos_manage_mobile/domain/models/owner_management.dart';
import 'package:kos_manage_mobile/domain/models/payment_transaction.dart';
import 'package:kos_manage_mobile/domain/models/user_profile.dart';
import 'package:kos_manage_mobile/features/home/presentation/home_gate_page.dart';
import 'package:kos_manage_mobile/features/owner/application/owner_dashboard_provider.dart';
import 'package:kos_manage_mobile/features/owner/application/owner_data_refresh_provider.dart';
import 'package:kos_manage_mobile/features/owner/application/owner_module_providers.dart';
import 'package:kos_manage_mobile/features/owner/presentation/owner_dashboard_page.dart';
import 'package:kos_manage_mobile/features/owner/presentation/rooms_page.dart';
import 'package:kos_manage_mobile/features/owner/presentation/tenants_page.dart';

// ============================================================================
// MULTI-ACCOUNT IN-MEMORY FAKE REPOSITORIES
// Account A (owner-a): 1 property (prop-a), 10 rooms, 8 tenants
// Account B (owner@kosmanage.dev / owner-b): 1 property (prop-b), 3 rooms, 2 tenants
// ============================================================================
const profileOwnerA = UserProfile(
  id: 'owner-a',
  name: 'Owner Alpha',
  role: AppRole.owner,
  email: 'alpha@kosmanage.dev',
);

const profileOwnerB = UserProfile(
  id: 'owner-b',
  name: 'Owner Demo KosManage',
  role: AppRole.owner,
  email: 'owner@kosmanage.dev',
);

const propertyA = OwnerProperty(id: 'prop-a', name: 'Kos Alpha Raya');
const propertyB = OwnerProperty(id: 'prop-b', name: 'Kos Demo Utama');

final roomsByProperty = <String, List<OwnerRoom>>{
  'prop-a': List.generate(
    10,
    (i) => OwnerRoom(
      id: 'room-a-${i + 1}',
      roomNumber: 'A-${101 + i}',
      price: 2000000,
      status: i < 8 ? 'occupied' : 'available',
      tenantName: i < 8 ? 'Penghuni Alpha ${i + 1}' : null,
    ),
  ),
  'prop-b': const [
    OwnerRoom(
      id: 'room-b-1',
      roomNumber: 'B-101',
      price: 1500000,
      status: 'occupied',
      tenantName: 'Andi Demo',
    ),
    OwnerRoom(
      id: 'room-b-2',
      roomNumber: 'B-102',
      price: 1500000,
      status: 'occupied',
      tenantName: 'Siti Demo',
    ),
    OwnerRoom(
      id: 'room-b-3',
      roomNumber: 'B-103',
      price: 1500000,
      status: 'available',
    ),
  ],
};

final tenantsByProperty = <String, List<OwnerTenant>>{
  'prop-a': List.generate(
    8,
    (i) => OwnerTenant(
      id: 'ten-a-${i + 1}',
      name: 'Penghuni Alpha ${i + 1}',
      status: 'active',
      startDate: '2026-01-01',
      roomNumber: 'A-${101 + i}',
      rentPrice: 2000000,
    ),
  ),
  'prop-b': const [
    OwnerTenant(
      id: 'ten-b-1',
      name: 'Andi Demo',
      status: 'active',
      startDate: '2026-10-01',
      roomNumber: 'B-101',
      rentPrice: 1500000,
    ),
    OwnerTenant(
      id: 'ten-b-2',
      name: 'Siti Demo',
      status: 'active',
      startDate: '2026-10-01',
      roomNumber: 'B-102',
      rentPrice: 1500000,
    ),
  ],
};

class FakeMultiAccountPropertyRepository implements OwnerPropertyRepository {
  @override
  Future<OwnerProperty> getPrimaryProperty(String ownerId) async {
    if (ownerId == 'owner-a') return propertyA;
    if (ownerId == 'owner-b') return propertyB;
    throw StateError('Property owner belum ditemukan untuk $ownerId');
  }
}

class FakeMultiAccountDashboardRepository implements OwnerDashboardRepository {
  Completer<OwnerDashboardData>? delayOwnerBCompleter;

  @override
  Future<OwnerDashboardData> load(String ownerId) async {
    if (ownerId == 'owner-a') {
      return const OwnerDashboardData(
        propertyId: 'prop-a',
        propertyName: 'Kos Alpha Raya',
        totalRooms: 10,
        occupiedRooms: 8,
        availableRooms: 2,
        maintenanceRooms: 0,
        activeTenants: 8,
        paidThisMonth: 16000000,
        totalOutstanding: 0,
        recentPayments: [],
        upcomingPayments: [],
        overduePayments: [],
        activeMaintenance: [],
        expiringTenants: [],
      );
    }
    if (ownerId == 'owner-b') {
      if (delayOwnerBCompleter != null) {
        return delayOwnerBCompleter!.future;
      }
      return const OwnerDashboardData(
        propertyId: 'prop-b',
        propertyName: 'Kos Demo Utama',
        totalRooms: 3,
        occupiedRooms: 2,
        availableRooms: 1,
        maintenanceRooms: 0,
        activeTenants: 2,
        paidThisMonth: 3000000,
        totalOutstanding: 0,
        recentPayments: [],
        upcomingPayments: [],
        overduePayments: [],
        activeMaintenance: [],
        expiringTenants: [],
      );
    }
    throw StateError('Dashboard tidak ditemukan untuk $ownerId');
  }
}

class FakeMultiAccountRoomsRepository implements OwnerRoomsRepository {
  @override
  Future<List<OwnerRoom>> getRooms(
    String propertyId, {
    String query = '',
    String status = 'all',
  }) async {
    return roomsByProperty[propertyId] ?? const [];
  }

  @override
  Future<List<OwnerFacility>> getFacilities(String propertyId) async => const [];

  @override
  Future<List<String>> getRoomFacilityIds(String roomId) async => const [];

  @override
  Future<OwnerFacility> createFacility(String propertyId, String name) =>
      throw UnimplementedError();

  @override
  Future<OwnerRoom> createRoom(
    String propertyId, {
    required String roomNumber,
    required int? floor,
    required num price,
    required String status,
    required String? notes,
    required List<String> facilityIds,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deleteRoom(String roomId) => throw UnimplementedError();

  @override
  Future<OwnerRoom> updateRoom(
    String roomId, {
    required String roomNumber,
    required int? floor,
    required num price,
    required String status,
    required String? notes,
    required List<String> facilityIds,
  }) =>
      throw UnimplementedError();
}

class FakeMultiAccountTenantsRepository implements OwnerTenantsRepository {
  @override
  Future<List<OwnerTenant>> getTenants(
    String propertyId, {
    String query = '',
    String status = 'all',
  }) async {
    return tenantsByProperty[propertyId] ?? const [];
  }

  @override
  Future<List<OwnerRoom>> getAvailableRooms(
    String propertyId, {
    String? currentRoomId,
  }) async =>
      const [];

  @override
  Future<OwnerTenant> createTenant(
    String propertyId, {
    required String name,
    required String? roomId,
    required String phone,
    required String email,
    required String identityNumber,
    required String startDate,
    required String endDate,
    required num rentPrice,
    required num deposit,
    required String notes,
  }) =>
      throw UnimplementedError();

  @override
  Future<OwnerTenant> deactivateTenant(
    String tenantId, {
    required String endDate,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deleteTenant(String tenantId) => throw UnimplementedError();

  @override
  Future<OwnerTenant> updateTenant(
    String tenantId, {
    required String name,
    required String? roomId,
    required String phone,
    required String email,
    required String identityNumber,
    required String startDate,
    required String endDate,
    required num rentPrice,
    required num deposit,
    required String notes,
  }) =>
      throw UnimplementedError();
}

class FakeMultiAccountPaymentsRepository implements OwnerPaymentsRepository {
  @override
  Future<List<PaymentTransaction>> getPendingCashTransactions(
    String propertyId,
  ) async {
    if (propertyId == 'prop-a') {
      return const [
        PaymentTransaction(
          id: 'tx-a-1',
          paymentId: 'pay-a-1',
          tenantId: 'ten-a-1',
          orderId: 'KMC-A-1',
          paymentMethod: 'cash',
          paymentProvider: 'manual',
          grossAmount: 2000000,
          status: 'waiting_confirmation',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<void> confirmCashPayment(String transactionId, String status) async {}

  @override
  Future<OwnerPayment> createPayment(
    String propertyId, {
    required String tenantId,
    required String billingPeriod,
    required String dueDate,
    required num amountDue,
    required num amountPaid,
    required String? paymentDate,
    required String? paymentMethod,
    required String notes,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deletePayment(String paymentId) => throw UnimplementedError();

  @override
  Future<List<OwnerPayment>> getPayments(
    String propertyId, {
    String billingPeriod = '',
    String status = 'all',
    String method = 'all',
    String? tenantId,
  }) async =>
      const [];

  @override
  Future<OwnerPayment> updatePayment(
    String paymentId, {
    required String tenantId,
    required String billingPeriod,
    required String dueDate,
    required num amountDue,
    required num amountPaid,
    required String? paymentDate,
    required String? paymentMethod,
    required String notes,
  }) =>
      throw UnimplementedError();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  group('Account Switching & Data Isolation Regression Suite (Same ProviderContainer)', () {
    test(
      'TEST 1, 2, 5, 6, 7: Switching Account A -> Account B (owner@kosmanage.dev: 3 rooms, 2 tenants) -> Account A on the SAME ProviderContainer isolates property, dashboard, and pending transactions without stale data',
      () async {
        UserProfile? activeProfile = profileOwnerA;
        final dashboardRepo = FakeMultiAccountDashboardRepository();

        final container = ProviderContainer(
          overrides: [
            currentProfileProvider.overrideWith((ref) async {
              final current = activeProfile;
              if (current == null) throw StateError('Signed out');
              return current;
            }),
            ownerPropertyRepositoryProvider.overrideWithValue(
              FakeMultiAccountPropertyRepository(),
            ),
            ownerDashboardRepositoryProvider.overrideWithValue(dashboardRepo),
            ownerPaymentsRepositoryProvider.overrideWithValue(
              FakeMultiAccountPaymentsRepository(),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Keep listeners active on the same container (simulates active app subscriptions)
        final propSub = container.listen(ownerPropertyProvider, (_, _) {});
        final dashSub = container.listen(ownerDashboardProvider, (_, _) {});
        final cashSub = container.listen(
          ownerPendingCashTransactionsProvider,
          (_, _) {},
        );
        addTearDown(() {
          propSub.close();
          dashSub.close();
          cashSub.close();
        });

        // TEST 1: Login Account A -> Load Dashboard A & Property A
        final propA = await container.read(ownerPropertyProvider.future);
        final dashA = await container.read(ownerDashboardProvider.future);
        final cashA = await container.read(
          ownerPendingCashTransactionsProvider.future,
        );

        expect(propA.id, 'prop-a');
        expect(propA.name, 'Kos Alpha Raya');
        expect(dashA.propertyId, 'prop-a');
        expect(dashA.totalRooms, 10);
        expect(dashA.activeTenants, 8);
        expect(cashA.length, 1);

        // TEST 5: Switch to Account B while Account B's dashboard is still loading -> must NOT expose Account A's dashboard data
        dashboardRepo.delayOwnerBCompleter = Completer<OwnerDashboardData>();
        activeProfile = profileOwnerB;
        container.invalidate(currentProfileProvider);

        // Wait for currentProfileProvider to resolve to Account B
        final resolvedProfileB = await container.read(
          currentProfileProvider.future,
        );
        expect(resolvedProfileB.id, 'owner-b');

        // Because ownerDashboardByOwnerIdProvider is a family keyed by ownerId,
        // Account B's entry ('owner-b') has its own isolated cache and is in
        // Pure Loading state with zero data from Account A ('prop-a').
        final loadingDashBState = container.read(
          ownerDashboardByOwnerIdProvider(resolvedProfileB.id),
        );
        expect(loadingDashBState.isLoading, isTrue);
        expect(
          loadingDashBState.value,
          isNull,
          reason:
              'Account B family cache must never contain Account A dashboard data while loading',
        );

        // Complete Account B dashboard loading (TEST 2 & TEST 7: 1 property, 3 rooms, 2 tenants)
        dashboardRepo.delayOwnerBCompleter!.complete(
          const OwnerDashboardData(
            propertyId: 'prop-b',
            propertyName: 'Kos Demo Utama',
            totalRooms: 3,
            occupiedRooms: 2,
            availableRooms: 1,
            maintenanceRooms: 0,
            activeTenants: 2,
            paidThisMonth: 3000000,
            totalOutstanding: 0,
            recentPayments: [],
            upcomingPayments: [],
            overduePayments: [],
            activeMaintenance: [],
            expiringTenants: [],
          ),
        );
        dashboardRepo.delayOwnerBCompleter = null;

        final propB = await container.read(ownerPropertyProvider.future);
        final dashB = await container.read(ownerDashboardProvider.future);
        final cashB = await container.read(
          ownerPendingCashTransactionsProvider.future,
        );

        expect(propB.id, 'prop-b');
        expect(propB.name, 'Kos Demo Utama');
        expect(dashB.propertyId, 'prop-b');
        expect(dashB.totalRooms, 3);
        expect(dashB.occupiedRooms, 2);
        expect(dashB.activeTenants, 2);
        expect(cashB, isEmpty);

        // TEST 6: Switch back to Account A -> Account A data loads accurately
        activeProfile = profileOwnerA;
        container.invalidate(currentProfileProvider);

        final propAAgain = await container.read(ownerPropertyProvider.future);
        final dashAAgain = await container.read(ownerDashboardProvider.future);
        expect(propAAgain.id, 'prop-a');
        expect(dashAAgain.propertyId, 'prop-a');
        expect(dashAAgain.totalRooms, 10);
        expect(dashAAgain.activeTenants, 8);
      },
    );

    test(
      'TEST 8: Realtime subscription for previous account is disposed and recreated when switching accounts',
      () async {
        var activeProfile = profileOwnerA;
        final subscribedUsers = <String>[];
        final disposedUsers = <String>[];

        final testRefreshProvider = StreamProvider.autoDispose<int>((ref) {
          final profileAsync = ref.watch(currentProfileProvider);
          final userId = profileAsync.value?.id;
          if (userId == null) return const Stream<int>.empty();

          subscribedUsers.add(userId);
          ref.onDispose(() {
            disposedUsers.add(userId);
          });
          return Stream<int>.value(1);
        });

        final container = ProviderContainer(
          overrides: [
            currentProfileProvider.overrideWith((ref) async => activeProfile),
          ],
        );
        addTearDown(container.dispose);

        final sub = container.listen(testRefreshProvider, (_, _) {});
        addTearDown(sub.close);

        await container.read(currentProfileProvider.future);
        await container.read(testRefreshProvider.future);
        expect(subscribedUsers, ['owner-a']);
        expect(disposedUsers, isEmpty);

        // Switch to Account B
        activeProfile = profileOwnerB;
        container.invalidate(currentProfileProvider);
        await container.read(currentProfileProvider.future);
        await container.read(testRefreshProvider.future);

        expect(
          disposedUsers,
          contains('owner-a'),
          reason: 'Account A realtime subscription must be disposed on switch',
        );
        expect(subscribedUsers, ['owner-a', 'owner-b']);
      },
    );

    testWidgets(
      'TEST 3 & TEST 4: RoomsPage and TenantsPage automatically switch from Account A (10 rooms, 8 tenants) to Account B (3 rooms, 2 tenants) without retaining Account A items',
      (tester) async {
        var activeProfile = profileOwnerA;

        final container = ProviderContainer(
          overrides: [
            currentProfileProvider.overrideWith((ref) async => activeProfile),
            ownerPropertyRepositoryProvider.overrideWithValue(
              FakeMultiAccountPropertyRepository(),
            ),
            ownerDashboardRepositoryProvider.overrideWithValue(
              FakeMultiAccountDashboardRepository(),
            ),
            ownerRoomsRepositoryProvider.overrideWithValue(
              FakeMultiAccountRoomsRepository(),
            ),
            ownerTenantsRepositoryProvider.overrideWithValue(
              FakeMultiAccountTenantsRepository(),
            ),
            ownerDataRefreshProvider.overrideWith(
              (ref) => Stream<int>.value(0),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Render RoomsPage under Account A
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: RoomsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Kos Alpha Raya'), findsOneWidget);
        expect(find.text('10 kamar ditemukan'), findsOneWidget);
        expect(find.text('Kamar A-101'), findsOneWidget);
        expect(find.text('Kamar B-101'), findsNothing);

        // Switch to Account B on the SAME container
        activeProfile = profileOwnerB;
        container.invalidate(currentProfileProvider);
        await tester.pumpAndSettle();

        // TEST 3: Account B rooms (3 rooms) are shown; Account A rooms are gone
        expect(find.text('Kos Demo Utama'), findsOneWidget);
        expect(find.text('3 kamar ditemukan'), findsOneWidget);
        expect(find.text('Kamar B-101'), findsOneWidget);
        expect(find.text('Kamar B-102'), findsOneWidget);
        expect(find.text('Kamar B-103'), findsOneWidget);
        expect(find.text('Kamar A-101'), findsNothing);

        // Now render TenantsPage under Account B
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: TenantsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // TEST 4: Account B tenants (2 tenants: Andi Demo, Siti Demo) are shown; Account A tenants are gone
        expect(find.text('Kos Demo Utama'), findsOneWidget);
        expect(find.text('2 penghuni ditemukan'), findsOneWidget);
        expect(find.text('Andi Demo'), findsOneWidget);
        expect(find.text('Siti Demo'), findsOneWidget);
        expect(find.text('Penghuni Alpha 1'), findsNothing);
      },
    );

    testWidgets(
      'TEST 5 (UI Guard): OwnerDashboardPage renders CircularProgressIndicator (never stale Account A data) while Account B dashboard is loading',
      (tester) async {
        var activeProfile = profileOwnerA;
        final dashboardRepo = FakeMultiAccountDashboardRepository();

        final container = ProviderContainer(
          overrides: [
            currentProfileProvider.overrideWith((ref) async => activeProfile),
            ownerDashboardRepositoryProvider.overrideWithValue(dashboardRepo),
            ownerDataRefreshProvider.overrideWith(
              (ref) => Stream<int>.value(0),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: OwnerDashboardPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Okupansi Kos Alpha Raya'), findsOneWidget);

        // Switch to Account B with delayed response
        dashboardRepo.delayOwnerBCompleter = Completer<OwnerDashboardData>();
        activeProfile = profileOwnerB;
        container.invalidate(currentProfileProvider);
        await tester.pump();
        await tester.pump();

        // While Account B is loading, Account A's 'Okupansi Kos Alpha Raya' MUST NOT be rendered!
        expect(find.text('Okupansi Kos Alpha Raya'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Complete Account B dashboard load
        dashboardRepo.delayOwnerBCompleter!.complete(
          const OwnerDashboardData(
            propertyId: 'prop-b',
            propertyName: 'Kos Demo Utama',
            totalRooms: 3,
            occupiedRooms: 2,
            availableRooms: 1,
            maintenanceRooms: 0,
            activeTenants: 2,
            paidThisMonth: 3000000,
            totalOutstanding: 0,
            recentPayments: [],
            upcomingPayments: [],
            overduePayments: [],
            activeMaintenance: [],
            expiringTenants: [],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Okupansi Kos Demo Utama'), findsOneWidget);
        expect(find.text('Okupansi Kos Alpha Raya'), findsNothing);
      },
    );
  });
}
