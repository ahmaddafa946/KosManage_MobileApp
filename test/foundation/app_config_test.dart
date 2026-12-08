import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/core/config/app_config.dart';

void main() {
  test('uses the canonical Staging Supabase project for every build', () {
    final config = AppConfig.fromEnvironment();

    expect(config.supabaseUrl, 'https://dwtczpljhjdqtpfhdmte.supabase.co');
    expect(
      config.supabaseAnonKey,
      'sb_publishable_fyCj0DHkcXe6piIYfVmGjQ_ij_djy_6',
    );
    expect(config.isValid, isTrue);
  });

  test('accepts a valid HTTPS Supabase configuration', () {
    final config = AppConfig(
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'public-anon-key',
    );

    expect(config.isValid, isTrue);
  });

  test('rejects a non-https Supabase URL', () {
    final config = AppConfig(
      supabaseUrl: 'http://example.supabase.co',
      supabaseAnonKey: 'public-anon-key',
    );

    expect(config.isValid, isFalse);
  });
}
