import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kos_manage_mobile/data/repositories/auth_repository.dart';
import 'package:kos_manage_mobile/domain/models/app_role.dart';
import 'package:kos_manage_mobile/domain/models/user_profile.dart';
import 'package:kos_manage_mobile/features/auth/application/auth_controller.dart';
import 'package:kos_manage_mobile/features/auth/presentation/login_page.dart';
import 'package:kos_manage_mobile/features/auth/presentation/registration_page.dart';
import 'package:kos_manage_mobile/features/home/presentation/home_gate_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthRepository implements AuthRepository {
  Object? googleError;
  int googleSignInCalls = 0;
  int signOutCalls = 0;

  @override
  Session? get currentSession => null;

  @override
  Future<void> signIn({required String email, required String password}) async {}

  @override
  Future<void> signInWithGoogle() async {
    googleSignInCalls += 1;
    if (googleError != null) {
      throw googleError!;
    }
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

Widget _buildRoutedApp({
  required String initialLocation,
  required _FakeAuthRepository repo,
  required Future<UserProfile> Function() profileLoader,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      GoRoute(path: '/register', builder: (_, _) => const RegistrationPage()),
      GoRoute(
        path: '/home',
        builder: (_, _) => const Scaffold(body: Text('Owner Home Dashboard')),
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
  testWidgets('Google Registration Owner navigates to /home', (tester) async {
    final repo = _FakeAuthRepository();

    await tester.pumpWidget(
      _buildRoutedApp(
        initialLocation: '/register',
        repo: repo,
        profileLoader: () async => const UserProfile(
          id: 'owner-google-1',
          name: 'Owner Google',
          role: AppRole.owner,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final googleBtn = find.byKey(const Key('register-google'));
    expect(googleBtn, findsOneWidget);
    await tester.ensureVisible(googleBtn);
    await tester.tap(googleBtn);
    await tester.pumpAndSettle();

    expect(repo.googleSignInCalls, 1);
    expect(find.text('Owner Home Dashboard'), findsOneWidget);
  });

  testWidgets('Google Registration rejects Tenant account and signs out', (
    tester,
  ) async {
    final repo = _FakeAuthRepository();

    await tester.pumpWidget(
      _buildRoutedApp(
        initialLocation: '/register',
        repo: repo,
        profileLoader: () async => const UserProfile(
          id: 'tenant-google-1',
          name: 'Tenant Google',
          role: AppRole.tenant,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final googleBtn = find.byKey(const Key('register-google'));
    await tester.ensureVisible(googleBtn);
    await tester.tap(googleBtn);
    await tester.pumpAndSettle();

    expect(repo.signOutCalls, 1);
    expect(find.text('Owner Home Dashboard'), findsNothing);
    expect(find.textContaining('pemilik kos'), findsWidgets);
  });

  testWidgets('Google Registration shows clear message when user cancels', (
    tester,
  ) async {
    final repo = _FakeAuthRepository()
      ..googleError = const AuthException('Google sign-in canceled by user');

    await tester.pumpWidget(
      _buildRoutedApp(
        initialLocation: '/register',
        repo: repo,
        profileLoader: () async => const UserProfile(
          id: 'owner-1',
          name: 'Owner',
          role: AppRole.owner,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final googleBtn = find.byKey(const Key('register-google'));
    await tester.ensureVisible(googleBtn);
    await tester.tap(googleBtn);
    await tester.pumpAndSettle();

    expect(find.text('Pendaftaran dengan Google dibatalkan.'), findsOneWidget);
  });

  testWidgets('Google Login shows clear message on invalid token error', (
    tester,
  ) async {
    final repo = _FakeAuthRepository()
      ..googleError = const AuthException('Google tidak mengembalikan ID token.');

    await tester.pumpWidget(
      _buildRoutedApp(
        initialLocation: '/login',
        repo: repo,
        profileLoader: () async => const UserProfile(
          id: 'owner-1',
          name: 'Owner',
          role: AppRole.owner,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final googleBtn = find.text('Masuk dengan Google');
    expect(googleBtn, findsOneWidget);
    await tester.ensureVisible(googleBtn);
    await tester.tap(googleBtn);
    await tester.pumpAndSettle();

    expect(
      find.text('Token autentikasi Google tidak valid. Silakan coba lagi.'),
      findsOneWidget,
    );
  });
}
