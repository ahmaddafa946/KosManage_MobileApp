import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class AuthRepository {
  Session? get currentSession;

  Future<void> signIn({required String email, required String password});

  Future<void> signInWithGoogle();

  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  });

  Future<void> signOut();
}

class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._client);

  final SupabaseClient _client;

  static const _googleWebClientId =
      String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
  static Future<void>? _googleInitialization;

  Future<void> _ensureGoogleInitialized() async {
    if (_googleWebClientId.isEmpty) {
      throw const AuthException(
        'GOOGLE_WEB_CLIENT_ID belum dikonfigurasi untuk build ini.',
      );
    }

    _googleInitialization ??= GoogleSignIn.instance.initialize(
      serverClientId: _googleWebClientId,
    );
    await _googleInitialization;
  }

  @override
  Session? get currentSession => _client.auth.currentSession;

  @override
  Future<void> signIn({required String email, required String password}) async {
    await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<void> signInWithGoogle() async {
    await _ensureGoogleInitialized();

    final googleUser = await GoogleSignIn.instance.authenticate();
    const scopes = ['email', 'profile'];
    final authorization =
        await googleUser.authorizationClient.authorizationForScopes(scopes) ??
        await googleUser.authorizationClient.authorizeScopes(scopes);
    final idToken = googleUser.authentication.idToken;

    if (idToken == null || idToken.isEmpty) {
      throw const AuthException('Google tidak mengembalikan ID token.');
    }

    await _client.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: authorization.accessToken,
    );
  }

  @override
  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: {'full_name': fullName.trim()},
    );
  }

  @override
  Future<void> signOut() => _client.auth.signOut();
}
