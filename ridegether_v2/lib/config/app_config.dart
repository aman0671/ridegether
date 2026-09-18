class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.googleMapId,
    this.rideApiFunction = 'ride-api-v2',
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String googleMapId;
  final String rideApiFunction;

  factory AppConfig.fromEnvironment() => const AppConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    supabasePublishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
    googleMapId: String.fromEnvironment('GOOGLE_MAP_ID'),
    rideApiFunction: String.fromEnvironment(
      'RIDE_API_FUNCTION',
      defaultValue: 'ride-api-v2',
    ),
  );

  void validate() {
    if (supabaseUrl.isEmpty || supabasePublishableKey.isEmpty) {
      throw StateError('Missing required public app configuration.');
    }
  }
}
