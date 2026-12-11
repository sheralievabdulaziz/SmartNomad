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

  Future<Map<String, dynamic>> login(String phone, String password) =>
      _map(() => dio.post('/api/auth/login', data: {'phone': phone, 'password': password}));

  Future<Map<String, dynamic>> me() => _map(() => dio.get('/api/auth/me'));

  Future<Map<String, dynamic>> updateMe(Map<String, dynamic> body) => _map(() => dio.patch('/api/auth/me', data: body));

  Future<Map<String, dynamic>> telegramLink() => _map(() => dio.get('/api/telegram/link'));

  Future<Map<String, dynamic>> telegramStatus() => _map(() => dio.get('/api/telegram/status'));

  // --- routes / AI / weather -----------------------------------------------------------------
  Future<List<dynamic>> routes() => _call<List>(() => dio.get('/api/routes'));

  Future<Map<String, dynamic>> route(int id) => _map(() => dio.get('/api/routes/$id'));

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

  Future<Map<String, dynamic>> translate(String text, String target, {String? source}) => _map(
      () => dio.post('/api/ai/translate', data: {'text': text, 'target_lang': target, 'source_lang': ?source}));

  Future<Map<String, dynamic>> weatherForRoute(int routeId, {int days = 3}) =>
      _map(() => dio.get('/api/weather', queryParameters: {'route_id': routeId, 'days': days}));

  Future<Map<String, dynamic>> risk(Map<String, dynamic> body) => _map(() => dio.post('/api/risk/assessment', data: body));

  Future<Map<String, dynamic>> offlinePackage(int routeId) => _map(() => dio.get('/api/offline/packages/$routeId'));

  // --- trips / sync --------------------------------------------------------------------------
  Future<Map<String, dynamic>> createTrip(Map<String, dynamic> body) => _map(() => dio.post('/api/trips', data: body));

  Future<Map<String, dynamic>> trip(int id) => _map(() => dio.get('/api/trips/$id'));

  Future<Map<String, dynamic>> nearbyHikers(double lat, double lon, {double radiusKm = 10}) => _map(() =>
      dio.get('/api/trips/nearby', queryParameters: {'lat': lat, 'lon': lon, 'radius_km': radiusKm}));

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
