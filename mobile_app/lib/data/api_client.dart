import 'package:dio/dio.dart';

/// Error raised by [ApiClient]. [statusCode] is null for network failures (no connection, timeout).
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  bool get isNetwork => statusCode == null;

  /// Retry network errors, timeouts, rate limits and server errors; client errors are permanent.
  bool get isRetryable =>
      statusCode == null || statusCode == 401 || statusCode == 408 || statusCode == 429 || statusCode! >= 500;

  @override
  String toString() => statusCode == null ? message : 'HTTP $statusCode: $message';
}

/// Thin typed wrapper over the Safe Trek KG FastAPI backend (see backend/app/api).
class ApiClient {
  ApiClient({required String baseUrl, required this.tokenGetter, Dio? dio})
      : dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl,
              // 60 s: the free Render instance needs up to ~50 s to wake up from a cold start.
              connectTimeout: const Duration(seconds: 60),
              receiveTimeout: const Duration(seconds: 60),
              sendTimeout: const Duration(seconds: 60),
              headers: {'Accept': 'application/json'},
            )) {
    this.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final t = tokenGetter();
      if (t != null && t.isNotEmpty) options.headers['Authorization'] = 'Bearer $t';
      handler.next(options);
    }));
  }

  final Dio dio;
  final String? Function() tokenGetter;

  String get baseUrl => dio.options.baseUrl;

  Future<T> _call<T>(Future<Response<dynamic>> Function() fn) async {
    try {
      final res = await fn();
      return res.data as T;
    } on DioException catch (e) {
      final r = e.response;
      if (r != null) {
        final data = r.data;
        final detail = data is Map ? (data['detail'] ?? data).toString() : (data?.toString() ?? e.message ?? '');
        throw ApiException(detail, statusCode: r.statusCode);
      }
      throw ApiException(e.message ?? e.type.name);
    }
  }

  Future<Map<String, dynamic>> _map(Future<Response<dynamic>> Function() fn) async =>
      (await _call<Map>(fn)).cast<String, dynamic>();

  // --- health / auth -------------------------------------------------------------------------
  Future<Map<String, dynamic>> health() => _map(() => dio.get('/health'));

  Future<Map<String, dynamic>> register(Map<String, dynamic> body) =>
      _map(() => dio.post('/api/auth/register', data: body));

  /// Passwordless sign-in by phone and/or device id (the server creates the account if needed).
  Future<Map<String, dynamic>> login({String? phone, String? deviceId, String? name}) => _map(() => dio.post(
        '/api/auth/login',
        data: {'phone': ?phone, 'device_id': ?deviceId, 'name': ?name},
      ));

  Future<Map<String, dynamic>> me() => _map(() => dio.get('/api/auth/me'));

  Future<Map<String, dynamic>> updateMe(Map<String, dynamic> body) => _map(() => dio.patch('/api/auth/me', data: body));

  Future<Map<String, dynamic>> telegramLink() => _map(() => dio.get('/api/telegram/link'));

  Future<Map<String, dynamic>> telegramStatus() => _map(() => dio.get('/api/telegram/status'));

  // --- routes / AI / weather -----------------------------------------------------------------
  Future<List<dynamic>> routes() => _call<List>(() => dio.get('/api/routes'));

  Future<Map<String, dynamic>> route(int id) => _map(() => dio.get('/api/routes/$id'));

  /// AI chat with Gemini as a mountain guide / MChS rescuer (`engine: gemini`); the server answers from its
  /// rule-based knowledge base (`engine: rule_based`) when Gemini is not configured or fails.
  Future<Map<String, dynamic>> assistantChat({
    required String message,
    required String lang,
    String? routeContext,
    int? routeId,
    Map<String, dynamic>? profile,
    List<Map<String, String>> history = const [],
  }) =>
      _map(() => dio.post('/api/assistant/chat', data: {
            'message': message,
            'lang': lang,
            'route_context': ?routeContext,
            'route_id': ?routeId,
            'profile': ?profile,
            'history': history,
          }));

  Future<Map<String, dynamic>> chat({
    required String message,
    required String language,
    Map<String, dynamic>? profile,
    int? routeId,
    List<Map<String, String>> history = const [],
  }) =>
      _map(() => dio.post('/api/ai/chat', data: {
            'message': message,
            'language': language,
            'profile': ?profile,
            'route_id': ?routeId,
            'history': history,
          }));

  /// Manual text translation (phrasebook → Gemini → glossary on the server).
  Future<Map<String, dynamic>> translate(String text, String target, {String? source}) => _map(
      () => dio.post('/api/translate/text', data: {'text': text, 'target_lang': target, 'source_lang': ?source}));

  /// Voice translation: the recorded file goes to Gemini (speech recognition + translation).
  /// Returns {recognized_text, translated_text, detected_lang, no_speech, important, …}.
  Future<Map<String, dynamic>> translateAudio(String path, {required String target, String? source}) async {
    final name = path.split('/').last;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'wav';
    final form = FormData.fromMap({
      'audio': await MultipartFile.fromFile(path, filename: name, contentType: DioMediaType('audio', ext == 'm4a' ? 'mp4' : ext)),
      'target_lang': target,
      'source_lang': source ?? 'auto',
    });
    return _map(() => dio.post('/api/translate/audio', data: form));
  }

  /// Mountain forecast at the route's highest point (or at [lat]/[lon]), with `weather_alert` and a
  /// compact `card` (Open-Meteo through the backend, cached 30 min there).
  Future<Map<String, dynamic>> weatherForRoute(int routeId, {int days = 3, double? lat, double? lon}) =>
      _map(() => dio.get('/api/routes/$routeId/weather', queryParameters: {'days': days, 'lat': ?lat, 'lon': ?lon}));

  Future<Map<String, dynamic>> risk(Map<String, dynamic> body) => _map(() => dio.post('/api/risk/assessment', data: body));

  Future<Map<String, dynamic>> offlinePackage(int routeId) => _map(() => dio.get('/api/offline/packages/$routeId'));

  // --- trips / sync --------------------------------------------------------------------------
  Future<Map<String, dynamic>> createTrip(Map<String, dynamic> body) => _map(() => dio.post('/api/trips', data: body));

  Future<Map<String, dynamic>> trip(int id) => _map(() => dio.get('/api/trips/$id'));

  Future<Map<String, dynamic>> nearbyHikers(double lat, double lon, {double radiusKm = 10}) => _map(() =>
      dio.get('/api/trips/nearby', queryParameters: {'lat': lat, 'lon': lon, 'radius_km': radiusKm}));

  /// Other hikers in progress on [routeId] (live map, polled every 5 s): name, lat/lon, status
  /// active / overdue / sos, last ping. The caller's own trips are never returned.
  Future<Map<String, dynamic>> routeHikers(int routeId, {int? excludeTripId}) => _map(() => dio.get(
        '/api/routes/$routeId/active-hikers',
        queryParameters: {'exclude_trip_id': ?excludeTripId},
      ));

  Future<Map<String, dynamic>> markOfflineDownloaded(int tripId) =>
      _map(() => dio.post('/api/trips/$tripId/offline-package'));

  Future<Map<String, dynamic>> sync(List<Map<String, dynamic>> items) =>
      _map(() => dio.post('/api/sync', data: {'items': items}));

  // --- demo ----------------------------------------------------------------------------------
  Future<Map<String, dynamic>> demoSimulateOverdue({int? routeId, String? touristName}) =>
      _map(() => dio.post('/api/demo/simulate-overdue', data: {
            'route_id': ?routeId,
            'tourist_name': ?touristName,
            'overdue_minutes': 1,
          }));
}
