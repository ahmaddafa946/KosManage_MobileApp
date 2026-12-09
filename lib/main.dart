import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'app/theme/app_theme.dart';
import 'core/config/app_config.dart';
import 'core/bootstrap/app_bootstrap.dart';
import 'features/onboarding/application/onboarding_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeAppLocalization();

  final config = AppConfig.fromEnvironment();
  if (!config.isValid) {
    runApp(const ProviderScope(child: ConfigurationMissingApp()));
    return;
  }

  await Supabase.initialize(
    url: config.supabaseUrl,
    publishableKey: config.supabaseAnonKey,
  );

  final prefs = await SharedPreferences.getInstance();
  final onboardingCompleted = prefs.getBool(kOnboardingCompletedKey) ?? false;

  runApp(
    ProviderScope(
      overrides: [
        initialOnboardingCompletedProvider.overrideWithValue(
          onboardingCompleted,
        ),
      ],
      child: const KosManageApp(),
    ),
  );
}

class ConfigurationMissingApp extends StatelessWidget {
  const ConfigurationMissingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KosManage Mobile',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: const Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Konfigurasi Supabase belum tersedia.\n\n'
                'Jalankan aplikasi dengan SUPABASE_URL dan SUPABASE_ANON_KEY '
                'melalui --dart-define atau --dart-define-from-file.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
