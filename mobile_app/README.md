# Safe Trek KG — mobile app

Flutter app (Android first, iOS-ready) for the Safe Trek KG mountain-safety platform. Overview, features and the
backend are described in the [root README](../README.md).

## Commands

```bash
flutter pub get
flutter gen-l10n            # generates lib/l10n/gen (git-ignored)
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
flutter build apk --release --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

Toolchain: Flutter 3.50.2 / Dart 3.14, JDK 21 (for Gradle), Android compileSdk 37, minSdk 24.

## Documentation

- [Architecture](../docs/ARCHITECTURE.md): layers, offline action queue, localization (how to add a language)
- [Offline maps](../docs/OFFLINE_MAPS.md): tile sources and licensing, loopback server, 2D fallback
- [Demo guide](../docs/DEMO_GUIDE.md)
- [Project status](../docs/PROJECT_STATUS.md)
