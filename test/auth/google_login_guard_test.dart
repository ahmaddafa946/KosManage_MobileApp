import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kos_manage_mobile/data/repositories/auth_repository.dart';
import 'package:kos_manage_mobile/domain/models/app_role.dart';
import 'package:kos_manage_mobile/domain/models/user_profile.dart';
import 'package:kos_manage_mobile/features/auth/application/auth_controller.dart';
import 'package:kos_manage_mobile/features/auth/presentation/login_page.dart';
import 'package:kos_manage_mobile/features/home/presentation/home_gate_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockAuthRepo implements AuthRepository {
  Object? googleError;
  int signOutCalls = 0;

  @override
  Session? get currentSession => null;

  @override
  Future<void> signIn({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> signInWithGoogle() async {
    if (googleError != null) throw googleError!;
  }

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

Widget _buildLoginApp({
  required _MockAuthRepo repo,
  required Future<UserProfile> Function() profileLoader,
}) {
  final router = GoRouter(
    initialLocation: '/login',
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      GoRoute(
        path: '/register',
        builder: (_, _) => const Scaffold(body: Text('Register Screen')),
      ),
      GoRoute(
        path: '/home',
        builder: (_, _) => const Scaffold(body: Text('Owner Dashboard')),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
      currentProfileProvider.overrideWith((ref) => profileLoader()),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  testWidgets(
    'Login Google yang ditolak Before User Created Hook menampilkan pesan khusus & aksi Daftar',
    (tester) async {
      final repo = _MockAuthRepo()
        ..googleError = const AuthException(
          'GOOGLE_ACCOUNT_NOT_REGISTERED: Akun Google ini belum terdaftar di KosManage.',
        );

      await tester.pumpWidget(
        _buildLoginApp(
          repo: repo,
          profileLoader: () async => const UserProfile(
            id: 'owner-1',
            name: 'Owner',
            role: AppRole.owner,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('login-google'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Akun Google ini belum terdaftar di KosManage. Silakan buat akun terlebih dahulu melalui menu Daftar, lalu masuk kembali menggunakan Google.',
        ),
        findsOneWidget,
      );
      expect(find.text('Owner Dashboard'), findsNothing);
    },
  );

  testWidgets(
    'Login Google akun Owner terdaftar tetap masuk ke dashboard Owner',
    (tester) async {
      final repo = _MockAuthRepo();

      await tester.pumpWidget(
        _buildLoginApp(
          repo: repo,
          profileLoader: () async => const UserProfile(
            id: 'owner-1',
            name: 'Owner Terdaftar',
            role: AppRole.owner,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('login-google'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(find.text('Owner Dashboard'), findsOneWidget);
    },
  );

  testWidgets(
    'Login Google yang profilnya gagal dimuat melakukan signOut dan tidak masuk Home',
    (tester) async {
      final repo = _MockAuthRepo();

      await tester.pumpWidget(
        _buildLoginApp(
          repo: repo,
          profileLoader: () async =>
              throw StateError('Profil pengguna tidak ditemukan'),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('login-google'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(repo.signOutCalls, 1);
      expect(find.text('Owner Dashboard'), findsNothing);
    },
  );
}
