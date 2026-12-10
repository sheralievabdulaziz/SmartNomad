import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/local_db.dart';
import 'state/providers.dart';
import 'state/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final db = await LocalDb.open();
  final support = await getApplicationSupportDirectory();
  final tileRoot = Directory(p.join(support.path, 'tiles'));

  const secure = FlutterSecureStorage();
  String? token, password;
  Map<String, dynamic> medical = const {};
  try {
    token = await secure.read(key: 'jwt');
    password = await secure.read(key: 'device_password');
    final m = await secure.read(key: 'medical');
    if (m != null) medical = (jsonDecode(m) as Map).cast<String, dynamic>();
  } on PlatformException catch (_) {
    // Keystore unavailable (e.g. after a backup restore) — start without stored secrets.
  }

  final container = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(prefs),
    bootstrapProvider.overrideWithValue(BootstrapData(
      db: db,
      tileRoot: tileRoot,
      secure: secure,
      token: token,
      devicePassword: password,
      medical: medical,
    )),
  ]);
  await container.read(notificationsProvider).init();
  runApp(UncontrolledProviderScope(container: container, child: const SafeTrekApp()));
}
