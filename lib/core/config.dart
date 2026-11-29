/// Public client configuration.
///
/// The Supabase anon key is a public key protected by RLS (the same key the
/// mobile and web apps ship with). The service_role key must never appear in
/// this app; privileged work runs in Edge Functions.
/// Both values can be overridden at build time with --dart-define.
class AppConfig {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://hkcykdxiinvmepxebdsm.supabase.co',
  );

  static const supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImhrY3lrZHhpaW52bWVweGViZHNtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODczMTY0OTgsImV4cCI6MjEwMjg5MjQ5OH0.YSHUDWqOAd5mSuABx9_J4_phV0rdidy-CIBdqqVWJ1U',
  );

  /// Admins stay signed in on their device, but are signed out after this
  /// long without any activity...
  static const idleTimeout = Duration(hours: 24);

  /// ...and must sign in again (password + authenticator) after this long,
  /// however active they are.
  static const maxSession = Duration(days: 7);
}
