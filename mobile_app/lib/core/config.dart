/// Build-time configuration.
///
/// Override at build time:
/// `flutter build apk --release --dart-define=API_BASE_URL=https://safetrek.example.com`
/// The value can also be changed at runtime in Profile → Server URL.
class AppConfig {
  AppConfig._();

  /// 10.0.2.2 is the host machine as seen from the Android emulator.
  static const String defaultApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  /// Distance from the trail (metres) after which the off-route warning fires.
  static const double offRouteThresholdM = 120;

  /// How often GPS fixes are queued for the server during an active trip.
  static const Duration gpsUploadInterval = Duration(minutes: 2);

  /// Offline pack zoom levels.
  static const int offlineMinZoom = 11;
  static const int offlineMaxZoom = 14;
  static const List<double> offlineBufferOptionsKm = [2, 3, 5];

  static const String emergencyNumber = '112';
}
