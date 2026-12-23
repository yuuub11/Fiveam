/// Keys and endpoints from the build:
/// `--dart-define-from-file=config/secrets.json` (see secrets.example.json).
/// Without them only cloud sync and Google sign-in are off.
class AppConfig {
  // AI key: each user enters their own (Groq gsk_... or Gemini AIza... / AQ...)
  // in Settings; there is no built-in key.

  // Supabase (cloud sync). The anon key is public by design; access to data
  // is limited by row-level security on the server.
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  // Google OAuth clients (Calendar and sign-in).
  static const String googleDesktopClientId =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
  static const String googleDesktopClientSecret =
      String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET');

  /// OAuth client for the web build and the Android server client id
  /// (the same value as the meta tag in web/index.html).
  static const String googleWebClientId =
      String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

  /// Latest release on GitHub.
  static const String latestReleaseUrl =
      'https://github.com/yuuub11/Fiveam/releases/latest';

  /// Public privacy policy page (Cloudflare Pages, from web/privacy.html).
  /// The same address goes into the Play Console privacy policy field.
  static const String privacyPolicyUrl =
      'https://appfiveam.pages.dev/privacy';

  /// Optional Cloudflare R2 archive Worker URL (dual-read + offload of
  /// archives >30 days into R2 gzip chunks). Empty = Supabase archive only.
  static const String r2ArchiveUrl = String.fromEnvironment('R2_ARCHIVE_URL');

  static bool get hasSupabaseConfig =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
