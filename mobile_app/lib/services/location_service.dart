import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/geo.dart';

/// One GPS fix (real or simulated).
class LocationFix {
  const LocationFix({
    required this.lat,
    required this.lon,
    required this.time,
    this.altitude,
    this.accuracy,
    this.heading,
    this.speed,
    this.simulated = false,
  });

  final double lat;
  final double lon;
  final double? altitude;
  final double? accuracy;
  final double? heading;
  final double? speed;
  final DateTime time;
  final bool simulated;

  GeoPoint get point => GeoPoint(lat, lon, altitude);

  /// Payload for `location` / `sos` / `check_in` sync items (backend `LocationIn`).
  Map<String, dynamic> toApi({int? batteryPct}) => {
        'lat': lat,
        'lon': lon,
        if (altitude != null && altitude! > -500 && altitude! < 9000) 'altitude_m': double.parse(altitude!.toStringAsFixed(1)),
        if (accuracy != null && accuracy! >= 0) 'accuracy_m': double.parse(accuracy!.toStringAsFixed(1)),
        'battery_pct': ?batteryPct,
        'recorded_at': time.toUtc().toIso8601String(),
        'source': 'gps',
      };
}

enum LocationPermissionState { unknown, granted, denied, deniedForever, serviceDisabled }

/// Simulated walker for DEMO GPS: moves along [line] at walking pace × [speedFactor], optionally
/// drifting [deviationM] metres off the trail to trigger the off-route warning.
class SimulatedWalker {
  SimulatedWalker(this.line, {this.speedFactor = 20, this.walkingSpeedMps = 1.2, this.startAlongM = 0})
      : _along = startAlongM;

  final RouteLine line;
  double speedFactor;
  final double walkingSpeedMps;
  final double startAlongM;
  double deviationM = 0;
  double _along;

  double get alongM => _along;

  LocationFix step(Duration dt, DateTime now) {
    _along = math.min(line.lengthM, _along + walkingSpeedMps * speedFactor * dt.inMilliseconds / 1000);
    var p = line.pointAt(_along);
    if (deviationM > 0) p = offsetM(p, eastM: deviationM);
    final ahead = line.pointAt(math.min(line.lengthM, _along + 10));
    final heading = (math.atan2(ahead.lon - p.lon, ahead.lat - p.lat) * 180 / math.pi + 360) % 360;
    return LocationFix(
      lat: p.lat,
      lon: p.lon,
      altitude: p.alt,
      accuracy: 6,
      heading: heading,
      speed: walkingSpeedMps * speedFactor,
      time: now,
      simulated: true,
    );
  }
}

/// Provides the current position from the device GPS or, in Demo Mode, from [SimulatedWalker].
class LocationService extends ChangeNotifier {
  LocationService();

  LocationFix? _fix;
  LocationPermissionState _permission = LocationPermissionState.unknown;
  StreamSubscription<Position>? _sub;
  Timer? _simTimer;
  SimulatedWalker? _walker;
  bool _tripMode = false;
  final _fixes = StreamController<LocationFix>.broadcast();

  LocationFix? get fix => _fix;
  LocationPermissionState get permission => _permission;
  bool get isSimulating => _walker != null;
  SimulatedWalker? get walker => _walker;
  Stream<LocationFix> get fixes => _fixes.stream;

  void _emit(LocationFix f) {
    _fix = f;
    _fixes.add(f);
    notifyListeners();
  }

  Future<LocationPermissionState> ensurePermission() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _permission = LocationPermissionState.serviceDisabled;
      } else {
        var p = await Geolocator.checkPermission();
        if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
        _permission = switch (p) {
          LocationPermission.always || LocationPermission.whileInUse => LocationPermissionState.granted,
          LocationPermission.deniedForever => LocationPermissionState.deniedForever,
          _ => LocationPermissionState.denied,
        };
      }
    } catch (_) {
      _permission = LocationPermissionState.denied;
    }
    notifyListeners();
    return _permission;
  }

  /// Start real GPS. [tripMode] uses a foreground-service notification so tracking continues
  /// with the screen off.
  Future<void> startDevice({bool tripMode = false, String? notificationTitle, String? notificationText}) async {
    if (_walker != null) return;
    if (_sub != null && _tripMode == tripMode) return;
    await _sub?.cancel();
    _sub = null;
    if (await ensurePermission() != LocationPermissionState.granted) return;
    _tripMode = tripMode;
    final LocationSettings settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: 5,
            intervalDuration: const Duration(seconds: 5),
            foregroundNotificationConfig: tripMode
                ? ForegroundNotificationConfig(
                    notificationTitle: notificationTitle ?? 'Safe Trek KG',
                    notificationText: notificationText ?? 'Trip tracking is on',
                    enableWakeLock: true,
                    setOngoing: true,
                  )
                : null,
          )
        : const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 5);
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _emit(_fromPosition(last));
    } catch (_) {}
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (p) => _emit(_fromPosition(p)),
      onError: (Object e) => debugPrint('GPS error: $e'),
    );
  }

  LocationFix _fromPosition(Position p) => LocationFix(
        lat: p.latitude,
        lon: p.longitude,
        altitude: p.altitude == 0 ? null : p.altitude,
        accuracy: p.accuracy,
        heading: p.heading,
        speed: p.speed,
        time: p.timestamp,
      );

  /// Demo Mode: replace the GPS with a walker along [line].
  void startSimulation(RouteLine line, {double speedFactor = 20, double deviationM = 0, double startAlongM = 0}) {
    stopDevice();
    _simTimer?.cancel();
    if (line.isEmpty) return;
    final keepAlong = _walker != null && identical(_walker!.line, line) ? _walker!.alongM : startAlongM;
    _walker = SimulatedWalker(line, speedFactor: speedFactor, startAlongM: keepAlong)..deviationM = deviationM;
    _emit(_walker!.step(Duration.zero, DateTime.now()));
    _simTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final w = _walker;
      if (w != null) _emit(w.step(const Duration(seconds: 1), DateTime.now()));
    });
  }

  void updateSimulation({double? speedFactor, double? deviationM}) {
    final w = _walker;
    if (w == null) return;
    if (speedFactor != null) w.speedFactor = speedFactor;
    if (deviationM != null) w.deviationM = deviationM;
  }

  void stopSimulation() {
    _simTimer?.cancel();
    _simTimer = null;
    _walker = null;
    notifyListeners();
  }

  void stopDevice() {
    _sub?.cancel();
    _sub = null;
    _tripMode = false;
  }

  @override
  void dispose() {
    stopDevice();
    _simTimer?.cancel();
    _fixes.close();
    super.dispose();
  }
}
