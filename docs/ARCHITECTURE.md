# Safe Trek KG — Mobile app architecture

The mobile app (`mobile_app/`) is a single Flutter code base. Android is the target for the hackathon. iOS uses the
same Dart code: only `ios/Runner/Info.plist` has platform settings, and nothing in `lib/` is Android-specific.

Guiding rule: **offline first.** Every screen that matters in the mountains (map, active trip, SOS, phrasebook) must
work with no network and no server, and must never lose a safety action.

## Layers

```
lib/
  main.dart            bootstrap: SharedPreferences, sqflite, tile dir, secure storage, notifications → ProviderScope
  app.dart             MaterialApp.router: themes, locale, localization delegates
  router.dart          GoRouter: onboarding guard + StatefulShellRoute with 5 tabs
  core/                pure Dart helpers, no Flutter state
    config.dart          API_BASE_URL (--dart-define), thresholds, offline zoom range, 112
    theme.dart           StkColors palette, light / dark / high-contrast themes
    l10n.dart            context.l10n, native language names, server-content language helpers
    geo.dart             haversine, track projection, RouteLine, bbox + buffer, slippy-tile math
  data/                models, storage, network
    models/              TrekRoute, UserProfile, LocalTrip, QueuedAction
    local_db.dart        sqflite tables: kv, action_queue, offline_packs (+ in-memory versions for tests)
    api_client.dart      Dio client for every backend endpoint; ApiException.isRetryable
    repositories.dart    routes (server → cache → bundled seed), weather (server → cache)
  services/            long-lived platform services
    action_queue.dart    Offline Action Queue + exponential backoff
    connectivity_service.dart
    location_service.dart  device GPS (foreground notification during a trip) + demo SimulatedWalker
    local_tile_server.dart loopback HTTP server for the 3D map
    tile_sources.dart      terrain / satellite / labels sources + on-disk TileCache
    offline_map_manager.dart  download manager (estimate, download, pause, resume, delete)
    notification_service.dart, tts_service.dart, phrasebook.dart
  state/               Riverpod providers and notifiers
    providers.dart       wiring of every service and repository
    settings.dart        language, theme, high contrast, server URL, onboarding flag, demo toggles
    profile.dart         profile, pledge, account sync, Telegram links
    trip.dart            TripNotifier (trip lifecycle → queue), TripMonitor (GPS upload, off-route, reminders)
  features/            screens, one folder per area
    onboarding/ home/ explore/ map/ assistant/ trip/ offline/ profile/
  widgets/             shared widgets: app shell + bottom navigation, elevation chart, badges, chips
```

Dependencies only point downwards: `features → state → services/data → core`.

### State management

Riverpod 3 (`flutter_riverpod`). Services that the whole app shares (`ActionQueue`, `ConnectivityService`,
`LocationService`, `OfflineMapManager`) are `ChangeNotifier`s exposed with `ChangeNotifierProvider`, so screens
rebuild on progress. Business state uses `Notifier` (`TripNotifier`, `ProfileNotifier`, `SettingsNotifier`).
Server data uses `FutureProvider` (`routesProvider`, `routeProvider.family`, `weatherProvider.family`).

`main.dart` creates the `ProviderContainer` once, after async start-up, and overrides `sharedPrefsProvider` and
`bootstrapProvider`. Tests override the same providers with in-memory stores and a forced-offline connectivity service.

### Navigation

GoRouter with a `StatefulShellRoute.indexedStack` for the five tabs (`/home`, `/explore`, `/map`, `/assistant`,
`/profile`), so every tab keeps its own stack. Full-screen routes: `/onboarding`, `/pledge`, `/plan/:routeId`,
`/trip`, `/queue`, `/offline`, `/profile/edit`. A redirect sends the user to `/onboarding` until it is finished, and
the trip planner sends the user to `/pledge` until the pledge is accepted.

## Offline Action Queue

```
UI action ─► TripNotifier ─► ActionQueue.enqueue ─► sqflite (action_queue)
                                                   status: Saved Offline (no network) / Pending Sync
connectivity back / 30 s timer / manual "Sync now" ─► ActionQueue.flush
   1. create_trip  → POST /api/trips          (gets the server trip id + share token)
   2. everything else, sorted by priority     → POST /api/sync (chunks of 100)
      SOS → start/return/extend/cancel → check-in → GPS
   applied | duplicate → Delivered      rejected → Rejected (shown, never retried)
   network / 5xx / 401 / 408 / 429      → retry with backoff 5 s · 2^n, max 15 min, ±20 % jitter
```

- Every action gets a UUID `idempotency_key` when it is **created**, not when it is sent, so a retry after a
  timeout can never apply the same SOS or GPS point twice (the server stores applied keys).
- A trip created offline has only a local id. Its queued actions reference that local id; when `create_trip` is
  delivered the queue fills in the server `trip_id` for every dependent action. If `create_trip` is rejected, its
  dependents are rejected too instead of being retried forever.
- Statuses shown to the user: **Saved Offline**, **Pending Sync**, **Delivered** (and **Rejected** with the
  server's reason). The queue screen (`/queue`) lists every action.
- GPS points are uploaded every 2 minutes during an active trip; SOS ignores the interval.

## Maps

See [OFFLINE_MAPS.md](OFFLINE_MAPS.md). In short: `features/map/map_webview.dart` loads
`http://127.0.0.1:<port>/map/map.html` from `LocalTileServer`. `assets/maplibre/bridge.js` exposes `window.stk`
(setData, setProgress, setUser, flyTo, set3D, setFollow, resetNorth, fitRoute, setOffline…) and posts events back
through the `SafeTrek` JavaScript channel. `features/map/map_bridge.dart` is the Dart side. When WebGL is missing,
`map_2d.dart` draws the same route data with a `CustomPainter`.

## Localization

- ARB files: `lib/l10n/app_en.arb` (template), `app_ru.arb`, `app_ky.arb` — every UI string, no hard-coded text.
  `test/localization_test.dart` fails the build if keys differ, a value is empty, placeholders differ, or a widget in
  `lib/features` contains a hard-coded `Text('…')`.
- Generated code goes to `lib/l10n/gen/` (git-ignored) via `flutter gen-l10n`; CI runs it before analyze.
- Server content (route names, descriptions, risk reasons) comes from the backend in `ky` / `ru` / `en` and is picked
  with `context.contentLang` (falls back to English).

### Adding a language (zh, ar, tr, de …)

1. Copy `lib/l10n/app_en.arb` to `lib/l10n/app_<code>.arb`, set `"@@locale": "<code>"` and translate the values
   (keep the `{placeholders}`).
2. Add the code to `kSupportedLanguageCodes` in `lib/core/l10n.dart` (native names for `zh`, `ar`, `tr`, `de` are
   already in `kLanguageNativeNames`, so the language picker shows it automatically).
3. Run `flutter gen-l10n` and `flutter test` (the localization test checks the new file too).
4. iOS: add the code to `CFBundleLocalizations` in `ios/Runner/Info.plist`.
5. Arabic is right-to-left: Flutter mirrors `Row`s, app bars and navigation automatically. Not yet tested in RTL:
   symmetric paddings are used almost everywhere, but the map overlay controls and the elevation chart should be
   checked by hand.
6. Server content: until the backend has the language, `context.contentLang` returns `en`.

## Security and privacy

- The access token, the generated device password and the medical card are kept in `flutter_secure_storage`
  (Android Keystore / iOS Keychain), not in SharedPreferences.
- Cleartext HTTP is allowed only for `127.0.0.1`, `localhost` (loopback map server) and `10.0.2.2` (emulator → host);
  see `android/app/src/main/res/xml/network_security_config.xml`. A production backend must use HTTPS.
- The medical card is sent to the backend only when the user syncs their account; the backend shows it only on the
  password-protected rescue dashboard, never on the public trip page.
- No API keys are in the app. Release signing reads `android/key.properties`, which is git-ignored.

## Testing

| File | What it checks |
|---|---|
| `test/geo_test.dart` | distances, projection, buffered bbox, tile math (checked against the backend formula) |
| `test/action_queue_test.dart` | offline → online flush, ordering, idempotency, backoff, server id assignment, rejection cascade |
| `test/map_and_offline_test.dart` | map GeoJSON, danger sections, offline estimate, tile URLs, demo walker |
| `test/localization_test.dart` | ARB key / placeholder parity, real ky/ru translations, no hard-coded UI text |
| `test/phrasebook_test.dart` | ≥ 20 phrases in ky/ru/en, matching and search |
| `test/sos_and_models_test.dart` | SOS SMS text, models round-trip |
| `test/widget_test.dart` | onboarding in Russian → pledge → badge → home; SOS in airplane mode; Explore in Kyrgyz offline |
