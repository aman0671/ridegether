class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.googleMapId,
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String googleMapId;

  factory AppConfig.fromEnvironment() => const AppConfig(
        supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
        supabasePublishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
        googleMapId: String.fromEnvironment('GOOGLE_MAP_ID'),
      );

  void validate() {
    if (supabaseUrl.isEmpty || supabasePublishableKey.isEmpty || googleMapId.isEmpty) {
      throw StateError('Missing required public app configuration.');
    }
  }
}
