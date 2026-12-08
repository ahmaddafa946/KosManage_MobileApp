import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/services/google_sign_in_configuration.dart';

void main() {
  group('googleSignInFlowForPlatform', () {
    test('uses Supabase OAuth redirect for Flutter Web', () {
      expect(
        googleSignInFlowForPlatform(isWeb: true, platform: TargetPlatform.android),
        GoogleSignInFlow.supabaseOAuth,
      );
    });

    test('uses native Google Sign-In for Android', () {
      expect(
        googleSignInFlowForPlatform(isWeb: false, platform: TargetPlatform.android),
        GoogleSignInFlow.native,
      );
    });

    test('uses native Google Sign-In for iOS', () {
      expect(
        googleSignInFlowForPlatform(isWeb: false, platform: TargetPlatform.iOS),
        GoogleSignInFlow.native,
      );
    });

    test('rejects unsupported desktop native targets', () {
      expect(
        googleSignInFlowForPlatform(isWeb: false, platform: TargetPlatform.linux),
        GoogleSignInFlow.unsupported,
      );
    });
  });

  test('does not resolve an app profile before a browser OAuth redirect returns', () {
    expect(
      shouldResolveProfileImmediatelyAfterGoogleSignIn(
        isWeb: true,
        platform: TargetPlatform.linux,
      ),
      isFalse,
    );
  });

  test('resolves the profile after native Android sign-in returns', () {
    expect(
      shouldResolveProfileImmediatelyAfterGoogleSignIn(
        isWeb: false,
        platform: TargetPlatform.android,
      ),
      isTrue,
    );
  });

  group('googleSignInConfigurationError', () {
    test('does not require native client IDs for web OAuth', () {
      expect(
        googleSignInConfigurationError(
          isWeb: true,
          platform: TargetPlatform.linux,
          webClientId: '',
          iosClientId: '',
        ),
        isNull,
      );
    });

    test('requires the web server client ID for Android', () {
      expect(
        googleSignInConfigurationError(
          isWeb: false,
          platform: TargetPlatform.android,
          webClientId: '',
          iosClientId: '',
        ),
        contains('GOOGLE_WEB_CLIENT_ID'),
      );
    });

    test('requires an iOS client ID for iOS native sign-in', () {
      expect(
        googleSignInConfigurationError(
          isWeb: false,
          platform: TargetPlatform.iOS,
          webClientId: 'web-client-id',
          iosClientId: '',
        ),
        contains('GOOGLE_IOS_CLIENT_ID'),
      );
    });

    test('accepts Android with the web server client ID', () {
      expect(
        googleSignInConfigurationError(
          isWeb: false,
          platform: TargetPlatform.android,
          webClientId: 'web-client-id',
          iosClientId: '',
        ),
        isNull,
      );
    });

    test('accepts iOS with both app and server client IDs', () {
      expect(
        googleSignInConfigurationError(
          isWeb: false,
          platform: TargetPlatform.iOS,
          webClientId: 'web-client-id',
          iosClientId: 'ios-client-id',
        ),
        isNull,
      );
    });
  });
}
