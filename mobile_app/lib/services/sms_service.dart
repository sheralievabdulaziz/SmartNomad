import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/location_service.dart';

enum SmsSendResult {
  /// Sent in the background through the SIM card (SEND_SMS granted).
  sent,

  /// SEND_SMS denied / unavailable: the SMS app was opened with the text pre-filled.
  openedApp,

  /// Neither worked.
  failed,

  /// No phone number configured.
  noNumber,
}

/// Offline SOS text, readable by people and parsed by `POST /api/sms/incoming`:
/// `SOS! <Name> (<Route>). Координаты: <lat>, <lon> (https://maps.google.com/?q=<lat>,<lon>). Батарея: <b>%. Trip: <token>`
String buildSosSms({
  required String name,
  required String route,
  required String token,
  LocationFix? fix,
  int? batteryPct,
}) {
  final who = name.trim().isEmpty ? 'Safe Trek KG' : name.trim();
  final r = route.trim().isEmpty ? '?' : route.trim();
  final String coords;
  if (fix == null) {
    coords = 'нет GPS';
  } else {
    final lat = fix.lat.toStringAsFixed(6);
    final lon = fix.lon.toStringAsFixed(6);
    coords = '$lat, $lon (https://maps.google.com/?q=$lat,$lon)';
  }
  return 'SOS! $who ($r). Координаты: $coords. Батарея: ${batteryPct ?? '?'}%. Trip: $token';
}

/// `sms:` URI that opens the system SMS app with a pre-filled body.
Uri smsUri(String phone, String body) =>
    Uri.parse('sms:${cleanPhone(phone)}?body=${Uri.encodeComponent(body)}');

String cleanPhone(String phone) => phone.replaceAll(RegExp(r'[^0-9+]'), '');

/// Sends SMS through the SIM card (Android `SmsManager` via the `kg.safetrek/sms` channel in
/// MainActivity.kt). Falls back to the SMS app with a pre-filled text when SEND_SMS is denied or the
/// platform cannot send directly (iOS never allows background SMS).
class SmsService {
  SmsService({MethodChannel? channel, bool? directSupported})
      : _channel = channel ?? const MethodChannel('kg.safetrek/sms'),
        _direct = directSupported ?? (!kIsWeb && Platform.isAndroid);

  final MethodChannel _channel;
  final bool _direct;

  bool get canSendDirectly => _direct;

  /// Ask for SEND_SMS once, gracefully: never re-prompts after "Don't ask again".
  Future<bool> ensurePermission() async {
    if (!_direct) return false;
    try {
      var status = await Permission.sms.status;
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied || status.isRestricted) return false;
      status = await Permission.sms.request();
      return status.isGranted;
    } catch (e) {
      debugPrint('SMS permission: $e');
      return false;
    }
  }

  Future<int?> batteryLevel() async {
    try {
      final v = await _channel.invokeMethod<int>('batteryLevel');
      return (v != null && v >= 0 && v <= 100) ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<SmsSendResult> send(String phone, String body) async {
    final to = cleanPhone(phone);
    if (to.length < 3) return SmsSendResult.noNumber;
    if (_direct && await ensurePermission()) {
      try {
        final ok = await _channel.invokeMethod<bool>('sendSms', {'phone': to, 'body': body});
        if (ok == true) return SmsSendResult.sent;
      } catch (e) {
        debugPrint('direct SMS failed, opening the SMS app: $e');
      }
    }
    try {
      final opened = await launchUrl(smsUri(to, body), mode: LaunchMode.externalApplication);
      return opened ? SmsSendResult.openedApp : SmsSendResult.failed;
    } catch (e) {
      debugPrint('SMS app unavailable: $e');
      return SmsSendResult.failed;
    }
  }
}
