import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kos_manage_mobile/data/repositories/auth_repository.dart';
import 'package:kos_manage_mobile/features/auth/application/auth_controller.dart';
import 'package:kos_manage_mobile/features/onboarding/application/onboarding_provider.dart';
import 'package:kos_manage_mobile/features/onboarding/presentation/onboarding_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeSessionAuthRepo implements AuthRepository {
  _FakeSessionAuthRepo({this.session});

  final Session? session;
  int signOutCalls = 0;

  @override
  Session? get currentSession => session;

  @override
  Future<void> signIn({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {
    signOutCalls += 1;
  }

  @override
  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {}
}

Widget _buildOnboardingTestApp({
  required bool initiallyCompleted,
  required _FakeSessionAuthRepo authRepo,
}) {
  final router = GoRouter(
    initialLocation: initiallyCompleted ? '/login' : '/onboarding',
    routes: [
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingPage()),
      GoRoute(
        path: '/login',
        builder: (_, _) => const Scaffold(body: Text('Login Screen')),
      ),
      GoRoute(
        path: '/home',
        builder: (_, _) => const Scaffold(body: Text('Home Screen')),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      initialOnboardingCompletedProvider.overrideWithValue(initiallyCompleted),
      authRepositoryProvider.overrideWithValue(authRepo),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Onboarding tampil pada instalasi pertama dan tombol Mulai bekerja',
    (tester) async {
      final repo = _FakeSessionAuthRepo();
      await tester.pumpWidget(
        _buildOnboardingTestApp(initiallyCompleted: false, authRepo: repo),
      );
      await tester.pumpAndSettle();

      expect(find.text('Selamat Datang di KosManage'), findsOneWidget);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();

      expect(find.text('Pantau Kamar dan Penghuni'), findsOneWidget);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();

      expect(find.text('Kontrol Operasional Lebih Baik'), findsOneWidget);
      await tester.tap(find.byKey(const Key('onboarding-start')));
      await tester.pumpAndSettle();

      expect(find.text('Login Screen'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kOnboardingCompletedKey), isTrue);
      expect(repo.signOutCalls, 0);
    },
  );

  testWidgets(
    'Tombol Lewati menyimpan status selesai dan menjaga sesi autentikasi',
    (tester) async {
      final fakeSession = Session(
        accessToken: 'tok',
        tokenType: 'bearer',
        user: const User(
          id: 'owner-1',
          appMetadata: {},
          userMetadata: {},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00Z',
        ),
      );
      final repo = _FakeSessionAuthRepo(session: fakeSession);

      await tester.pumpWidget(
        _buildOnboardingTestApp(initiallyCompleted: false, authRepo: repo),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('onboarding-skip')));
      await tester.pumpAndSettle();

      expect(find.text('Home Screen'), findsOneWidget);
      expect(repo.signOutCalls, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kOnboardingCompletedKey), isTrue);
    },
  );

  testWidgets('Onboarding tidak muncul apabila status sudah selesai', (
    tester,
  ) async {
    final repo = _FakeSessionAuthRepo();
    await tester.pumpWidget(
      _buildOnboardingTestApp(initiallyCompleted: true, authRepo: repo),
    );
    await tester.pumpAndSettle();

    expect(find.text('Selamat Datang di KosManage'), findsNothing);
    expect(find.text('Login Screen'), findsOneWidget);
  });
}
