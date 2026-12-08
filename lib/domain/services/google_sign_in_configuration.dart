import 'package:flutter/foundation.dart';

enum GoogleSignInFlow {
  supabaseOAuth,
  native,
  unsupported,
}

GoogleSignInFlow googleSignInFlowForPlatform({
  required bool isWeb,
  required TargetPlatform platform,
}) {
  if (isWeb) return GoogleSignInFlow.supabaseOAuth;
  if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
    return GoogleSignInFlow.native;
  }
  return GoogleSignInFlow.unsupported;
}

bool shouldResolveProfileImmediatelyAfterGoogleSignIn({
  required bool isWeb,
  required TargetPlatform platform,
}) {
  return googleSignInFlowForPlatform(isWeb: isWeb, platform: platform) ==
      GoogleSignInFlow.native;
}

String? googleSignInConfigurationError({
  required bool isWeb,
  required TargetPlatform platform,
  required String webClientId,
  required String iosClientId,
}) {
  final flow = googleSignInFlowForPlatform(
    isWeb: isWeb,
    platform: platform,
  );

  if (flow == GoogleSignInFlow.supabaseOAuth) return null;
  if (flow == GoogleSignInFlow.unsupported) {
    return 'Login Google native hanya didukung pada Android dan iOS.';
  }
  if (webClientId.trim().isEmpty) {
    return 'GOOGLE_WEB_CLIENT_ID belum dikonfigurasi untuk build ini.';
  }
  if (platform == TargetPlatform.iOS && iosClientId.trim().isEmpty) {
    return 'GOOGLE_IOS_CLIENT_ID belum dikonfigurasi untuk build iOS ini.';
  }
  return null;
}
