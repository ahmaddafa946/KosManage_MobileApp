/// Runtime connection target for the KosManage clients.
///
/// The current canonical backend is the latest Supabase Staging project.
/// All Web and Mobile builds use this same project so test accounts and data
/// stay consistent. The publishable key is intentionally public; never use a
/// service-role or secret key in a client application.
class AppConfig {
  const AppConfig({required this.supabaseUrl, required this.supabaseAnonKey});

  static const canonicalSupabaseUrl =
      'https://dwtczpljhjdqtpfhdmte.supabase.co';
  static const canonicalSupabaseAnonKey =
      'sb_publishable_fyCj0DHkcXe6piIYfVmGjQ_ij_djy_6';

  final String supabaseUrl;
  final String supabaseAnonKey;

  static AppConfig fromEnvironment() {
    // Deliberately ignore stale per-machine / GitHub Actions defines.
    return const AppConfig(
      supabaseUrl: canonicalSupabaseUrl,
      supabaseAnonKey: canonicalSupabaseAnonKey,
    );
  }

  bool get isValid {
    final uri = Uri.tryParse(supabaseUrl);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        supabaseAnonKey.trim().isNotEmpty;
  }
}
