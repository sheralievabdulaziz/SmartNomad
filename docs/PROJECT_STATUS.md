# Project status

Honest status of every module, as of this branch. Legend:

- ✅ **Done** — implemented and covered by automated tests or verified by running it.
- 🟡 **Done, not verified on a device** — implemented, analyzer- and unit-test-clean, but not yet run on a real
  Android phone or emulator.
- ⚠️ **Partial / limitation** — works with a known limitation described in the row.
- ❌ **Not done.**

## How this was verified

| Check | Result |
|---|---|
| `flutter analyze` (Flutter 3.50.2, Dart 3.14) | ✅ No issues |
| `flutter test` | ✅ 43 tests pass (40 unit + 3 widget tests) |
| `flutter build apk --release` | ✅ Built by the `flutter-apk` GitHub Actions workflow (artifact `SafeTrekKG-release.apk`, ~29.6 MB). Not built in the development container, which has no Android SDK |
| 3D map page (`map.html` + `bridge.js`) in headless Chromium, all tiles returning 404 (airplane mode) and with a synthetic DEM | ✅ No JS errors; `ready` is sent; route (planned / walked / danger), markers, GPS dot, accuracy circle, chart cursor and attribution render in 2D and 3D; `setOffline` keeps the overlays; with WebGL disabled the page sends `webgl_unsupported`. This smoke test found and fixed three bugs (no `ready` offline, overlays lost on `setOffline`, GPS dot hidden by terrain) |
| Run on an Android phone / emulator | ❌ Not done yet. Native parts (GPS, WebView + WebGL, notifications, TTS, SMS intent, secure storage) are only exercised through their Dart APIs |
| iOS build | ❌ Not built (needs macOS + Xcode). The code and `Info.plist` are prepared, nothing in `lib/` is Android-only |
| Backend (Stage 1) | ✅ 44 pytest tests on SQLite and PostgreSQL, unchanged in this stage |

## Mobile app modules

| Module | Status | Notes |
|---|---|---|
| Project setup, theme, palette, light / dark / high-contrast | ✅ | Material 3 themes built from the required palette |
| Localization ky / ru / en (ARB) | ✅ | 300+ keys; a test enforces key/placeholder parity and no hard-coded `Text('…')` in screens. ⚠️ Kyrgyz texts were written by the team without a native-speaker review yet |
| Adding zh / ar / tr / de | ⚠️ | Documented in ARCHITECTURE.md; native names ready, no translations yet; RTL (Arabic) not tested |
| Onboarding (language, profile, experience, fitness, days, gear, contact, Telegram, medical card) | ✅ | Widget test covers the full Russian flow |
| Responsible Tourist Pledge + badge | ✅ | Required before planning a trip; widget test |
| Account sync with backend (register / login / `PATCH /me`) | 🟡 | Passwordless upsert by phone / device id in the background, no password screens; checked against the API schema and unit tests, not against a live server from a device. Anyone who knows a phone number can get its token (demo trade-off) |
| Telegram linking | 🟡 | Opens `t.me` links from `/api/telegram/link`; needs a bot token on the backend to be real (otherwise DEMO MODE) |
| Bottom navigation (Home, Explore, Map, AI Assistant, Profile) | ✅ | StatefulShellRoute keeps each tab's state |
| Explore + route details | ✅ | Server → cache → bundled seed fallback; widget test in Kyrgyz offline |
| AI chat (`/api/ai/chat`) + recommendation card | 🟡 | Card: risk colour, weather, sunset, elevation chart, gear checklist, Confirm route. Offline: rule-based local answers |
| AI translator + TTS | ⚠️ | Online translation via `/api/ai/translate`. Android has no Kyrgyz TTS voice: Kyrgyz text is read with a Russian voice (understandable, not native) |
| Offline phrasebook (29 phrases) | ✅ | Bundled, works with no network; tests |
| 3D map (MapLibre in WebView, Esri imagery, AWS Terrarium DEM, Carto labels) | 🟡 | Local MapLibre copy, no CDN; JS bridge, colours, markers, GPS dot, controls, elevation-chart fly-to. Map data and tile math tested in Dart; the page smoke-tested in headless Chromium; the Android WebView itself not yet seen on a device |
| Off-trail warning (> 120 m) | ✅ | Projection logic tested; demo deviation triggers it |
| Offline map download (2/3/5 km, z11–14, pause/resume/delete, MB and %) | 🟡 | Estimate and tile math tested; real download not run from a device |
| Loopback tile server (airplane mode) | 🟡 | Implemented with `dart:io HttpServer` on 127.0.0.1; needs a device test of WebView ↔ loopback in airplane mode |
| 2D fallback without WebGL | 🟡 | `CustomPainter` version of the map; switched on by the `webgl_unsupported` bridge message |
| Satellite imagery offline | ⚠️ | Opt-in only because of Esri terms (see OFFLINE_MAPS.md). Carto labels are never stored offline |
| Offline Action Queue (sqflite, idempotency keys, backoff, statuses) | ✅ | 9 unit tests with a fake server: ordering, duplicates, backoff, server-id assignment, rejection cascade |
| Active trip screen (countdown, altitude, distance, GPS / network, I Returned, Extend, SOS) | ✅ | Widget test: SOS in airplane mode → Saved Offline + SMS fallback |
| SMS SOS fallback | 🟡 | Message format tested; opening the SMS app is a platform intent (not tested on a device) |
| Share Live Trip (`/trip/{share_token}`) | 🟡 | Available once the trip is registered on the server |
| Background GPS during a trip | ⚠️ | Foreground-service notification while the app runs. No separate background isolate: if Android kills the app, tracking stops until it is reopened |
| Local notifications (return soon, overdue, off-trail) | 🟡 | Scheduled from the running app, not with exact alarms |
| Demo mode (simulated GPS, deviation, `/api/demo/simulate-overdue`) | ✅ | Walker logic tested; escalation button calls the backend |
| CI: `flutter_apk.yml` (pub get, gen-l10n, analyze, test, build, artifact `SafeTrekKG-release.apk`) | ✅ | Green on the pull request; Gradle runs on JDK 21 (Android lint needs it), Gradle cache enabled |
| Release signing | ⚠️ | Uses the debug key unless `android/key.properties` is provided (git-ignored). Fine for the demo, not for Google Play |

## Known risks and next steps

1. Install the CI-built APK on a real phone and check the WebView map (WebGL), the loopback server in
   airplane mode, GPS permissions on Android 14+, and notifications permission on Android 13+.
2. Native-speaker review of the Kyrgyz texts.
3. Licensed imagery for offline use (Esri / ArcGIS licence or another provider), or terrain-only offline maps.
4. A real background location service (WorkManager / background isolate) so tracking survives the app being killed.
5. Verified GPX tracks to replace the twelve DEMO route sketches.
6. iOS build and TestFlight on macOS.
7. Integration tests on an emulator in CI (`integration_test`), e.g. with an Android emulator runner.
