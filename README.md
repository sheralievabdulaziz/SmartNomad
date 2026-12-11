# 🏔 Safe Trek KG

**Explore Kyrgyzstan. Stay Safe. Stay Connected.**

Safe Trek KG is a mountain-safety platform for hikers in Kyrgyzstan, built for the SMARTNOMAD hackathon. A hiker
registers a route and an expected return time. If they do not come back, the system escalates automatically in three
levels: the hiker → their emergency contact (Telegram) → a 3D rescue dashboard.

The project has two parts:

| Part | Folder | Stack |
|---|---|---|
| **Backend + rescue dashboard** (Stage 1) | [`backend/`](backend/) | FastAPI, SQLAlchemy (SQLite / PostgreSQL), APScheduler, MapLibre GL JS |
| **Mobile app** (Stage 2) | [`mobile_app/`](mobile_app/) | Flutter (Android first, iOS-ready), Riverpod, GoRouter, Dio, sqflite, MapLibre GL JS in a WebView |

> ⚠️ **DEMO.** The rescue dashboard is **not connected to official emergency services**. Routes are approximate
> sketches (`DEMO ROUTE — NOT FOR REAL NAVIGATION`), not verified GPX tracks. In a real emergency call **112**.

## Documentation

| Document | What it covers |
|---|---|
| [`docs/DEMO_GUIDE.md`](docs/DEMO_GUIDE.md) | Step-by-step demo script for the jury (app + dashboard) |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | Mobile app architecture, data flow, offline queue, how to add a language |
| [`docs/OFFLINE_MAPS.md`](docs/OFFLINE_MAPS.md) | Offline 3D maps: tile sources, licensing, loopback server, 2D fallback |
| [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md) | Honest status of every module: done, partial, not verified |

## Mobile app (Stage 2)

### Features

- **Onboarding in 3 languages** — Kyrgyz / Russian / English chosen on the very first screen. Profile: name, phone,
  country, age, mountain experience, fitness, days in Kyrgyzstan, gear (tent, first-aid kit, warm clothes, power bank),
  emergency contact, Telegram bot linking and an optional medical card.
- **Responsible Tourist Pledge** — required before the first trip; grants the badge
  *Responsible Traveler — Kyrgyzstan*.
- **Bottom navigation:** Home · Explore · Map · AI Assistant · Profile.
- **Live route participants** — while the map is open or a trip is running, the app polls
  `GET /api/routes/{route_id}/active-hikers` every 5 s, so a hiker who started first also sees everyone who joined
  later. People are large markers with a hiker icon and a name label ("You", "Aibek"); SOS gets a red pulsing halo.
  Checkpoints are small numbered circles (1, 2, 3…). A legend in the map corner explains the symbols; the active trip
  screen lists who is on the route now, with distance and last ping.
- **AI Assistant** — chat via `POST /api/ai/chat`. A recommended route comes back as a card with a colour risk level,
  Open-Meteo weather, sunset time, an elevation profile (fl_chart), a gear checklist and **Confirm route**.
  A rule-based offline answer is used when there is no network.
- **Voice translator** — hold (or tap) the microphone: the app records a short WAV (`record`, explicit microphone
  permission, live level meter) and sends it to `POST /api/translate/audio`; Gemini recognises Kyrgyz / Russian /
  English speech (even a single word) and translates it. The original and the translation are shown and the
  translation is read aloud (flutter_tts). Text input uses `POST /api/translate/text`. Below the microphone an
  **emergency phrasebook** (6 big buttons, works with no internet) shows a phrase in huge type and speaks it, plus the
  full offline phrasebook (29 verified phrases in ky / ru / en).
- **Passwordless account** — the app registers / re-syncs itself in the background (upsert by phone or device id,
  `POST /api/auth/register`); there are no password screens.
- **3D map** — MapLibre GL JS bundled in `assets/maplibre/` (no CDN), Esri World Imagery + AWS Terrarium DEM
  (`raster-dem`, `setTerrain`) + Carto labels. Route colours: **blue** planned, **green** walked, **red** dangerous
  sections. Markers for start, finish, water, camp and danger. Blue GPS dot with accuracy circle. Buttons: my location,
  follow me, 2D/3D, compass reset, fullscreen. Elevation chart under the map: tap a point and the camera flies there.
  Off-trail warning above 120 m.
- **Offline maps** — download manager (route bbox + 2 / 3 / 5 km buffer, zoom 11–14) with progress in MB and %,
  pause / resume / delete. Downloads DEM tiles (satellite imagery only if you opt in), GeoJSON, weather and the
  phrasebook. A loopback HTTP server on `127.0.0.1` serves the map and tiles, so the **3D map works in airplane
  mode**. Devices without WebGL get a 2D fallback.
- **Offline action queue** — Start Trip, I Returned, Extend Trip, SOS, GPS updates and check-ins are written to
  sqflite with an `idempotency_key` and sent to `POST /api/sync` with exponential backoff. Every action shows
  **Saved Offline → Pending Sync → Delivered**.
- **Active trip** — big countdown, altitude, remaining distance, GPS and network status, **I Returned**,
  **Extend Trip** and a big red **SOS** button with confirmation. Offline SOS is queued *and* an SMS fallback opens
  with `SAFETREK SOS`, Trip ID, LAT, LON, altitude, accuracy and time. **Share Live Trip** shares `/trip/{share_token}`.
- **Demo Mode** (Profile) — `DEMO GPS — SIMULATED LOCATION` walks the trail and can simulate leaving it; a button calls
  `POST /api/demo/simulate-overdue` to show the full escalation on the rescue dashboard.
- **Design** — light and dark themes plus a high-contrast mode for reading in direct sunlight; large touch targets for
  one-handed use. Palette: Primary `#12372A`, Secondary `#2D6A4F`, Accent `#38BDF8`, Background `#F5F7F5`,
  Dark `#101820`, Success `#22C55E`, Warning `#F59E0B`, Emergency `#DC2626`.

### Build and run

Requirements: Flutter **3.50.2** (stable) / Dart 3.14, JDK 21 (for Gradle), Android SDK 37.

```bash
cd mobile_app
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
```

Run against the backend on your computer from the Android emulator (`10.0.2.2` is the host machine):

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

Release APK:

```bash
flutter build apk --release --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

The server URL can also be changed at runtime in **Profile → Server**. Without any server the app still works:
routes come from a bundled seed, the AI assistant falls back to offline rules, and every safety action is queued.

### APK from CI

[`.github/workflows/flutter_apk.yml`](.github/workflows/flutter_apk.yml) runs on every pull request (and push to `main`)
that touches `mobile_app/`: Flutter setup → `pub get` → `gen-l10n` → `analyze` → `test` → `build apk --release` and uploads the
artifact **`SafeTrekKG-release.apk`** (with its SHA-256). Download it from the workflow run's *Artifacts* section.
Run the workflow manually (*Run workflow*) to bake a different `API_BASE_URL` into the APK.

The release APK is signed with the debug key unless `mobile_app/android/key.properties` exists (never committed).

## Backend (Stage 1)

| Iteration | Content |
|---|---|
| 1. Foundation | FastAPI monorepo, SQLAlchemy models (SQLite / PostgreSQL), 4 seeded routes in `ky` / `ru` / `en`, `GET /health`, JWT auth, routes API |
| 2. Safety Engine | Trip lifecycle, offline queue `POST /api/sync` (idempotent), APScheduler (UTC), escalation 1→2→3 without duplicates, Telegram + `DEMO MODE`, public page `/trip/{token}`, demo mode with accelerated time |
| 3. Rescue Dashboard | Password-protected `/rescue`, full-screen 3D MapLibre map (Esri Imagery + AWS Terrarium DEM, `pitch: 60`), statistics, filters, auto refresh, alert card, `Acknowledge` + camera fly-to |
| 4. AI & Safety | Open-Meteo + offline sunrise/sunset, deterministic risk assessment, AI chat and route recommendation (Claude tool calling + rule-based fallback), `ky` / `ru` / `en` translator, offline packages |

Tests: **44 pytest tests** (SQLite and PostgreSQL 16), `ruff` clean.

### Quick start

```bash
cd backend
pip install -r requirements.txt
cp .env.example .env        # every secret is optional: without them the app runs in DEMO MODE
uvicorn app.main:app --reload --host 0.0.0.0
```

- API and Swagger: http://localhost:8000/docs
- Rescue dashboard: http://localhost:8000/rescue (password `RESCUE_PASSWORD`; outside production an empty value means `rescue-demo`)
- Tests: `cd backend && pytest` (PostgreSQL: `TEST_DATABASE_URL=postgresql://user:pw@localhost/db pytest`)

### How escalation works

```
expected_return_time + OVERDUE_GRACE_MINUTES → Level 1: notify the hiker (in-app + Telegram)          [overdue_user]
                     + LEVEL2_DELAY_MINUTES (30) → Level 2: Telegram to the contact with coordinates [overdue_contact]
                     + LEVEL3_DELAY_MINUTES (30) → Level 3: rescue dashboard + rescuers' Telegram    [alert_rescue]
```

- APScheduler jobs `safety_check` (every `SCHEDULER_INTERVAL_SECONDS`, UTC) and `demo_tick` (demo trips only).
- Alerts are never duplicated (one open alert per trip and level); skipped levels catch up in order.
- `return` closes all alerts and tells the contact and rescuers to stand down; `extend` cancels overdue state but **not SOS**.
- `SOS` jumps straight to level 3; repeated presses update the coordinates of the same alert.
- Without `TELEGRAM_BOT_TOKEN` nothing is sent: messages are stored in `notifications` with status `demo_logged`.
- Telegram linking: `GET /api/telegram/link` returns `t.me/<bot>?start=c_…` (contact) and `?start=u_…` (self).

### Offline sync

The mobile app queues actions while offline and sends them in batches to `POST /api/sync`:

```json
{"items": [{"idempotency_key": "uuid-1", "type": "location", "trip_id": 7,
            "payload": {"lat": 42.55, "lon": 74.49, "recorded_at": "2026-12-10T08:00:00Z"}}]}
```

Types: `location`, `location_batch`, `check_in`, `sos`, `start`, `return`, `extend`, `cancel`. Each key is applied
exactly once (`applied` / `duplicate` / `rejected`); out-of-order points never move the last known position backwards.

### AI and safety

- `POST /api/risk/assessment` — deterministic rules, levels **Low / Moderate / High / Not Recommended**
  (green / yellow / orange / red) with reasons and advice in the chosen language.
- `POST /api/ai/chat`, `POST /api/routes/recommend` — with `LLM_API_KEY` set, Claude with tool calling; without a key,
  or on any error, the **rule-based recommendation engine** calls the same tools.
- `POST /api/ai/translate` — offline phrasebook (29 phrases); emergency phrases always come back in both Kyrgyz and
  Russian. A partial machine translation of an emergency message is never returned.
- `POST /api/assistant/chat` (`message`, `lang`, `route_context` / `route_id`, `history`) — the AI chat tab. With a
  Gemini key: `gemini-2.5-flash` as a professional mountain guide and MChS rescuer of Kyrgyzstan (short first-aid,
  weather, gear and route instructions in ky / ru / en, grounded in the app's own route / weather / risk data);
  `engine: "gemini"`. Without a key or when Gemini fails: the rule-based answer (`engine: "rule_based"`). The app shows
  "Gemini AI" or "Офлайн-база МЧС"; with no internet it answers from its built-in offline MChS base (11 topics).
- `GET /api/auth/me` — includes `telegram_chat_id`, `telegram_username`, `emergency_telegram_chat_id`,
  `emergency_telegram_username`, `user_telegram_connected`, `contact_telegram_connected` (a relative who followed a
  trip invite counts too). The app re-reads them when the Profile tab opens, when it returns from Telegram and on the
  refresh button.
- `POST /api/translate/audio` (multipart `audio` + `source_lang` + `target_lang`) — speech recognition and
  translation with Gemini (`LLM_API_KEY`, `gemini-2.5-flash`); returns `recognized_text`, `translated_text`,
  `detected_lang`. A WAV that is too short or silent returns `no_speech: true` with a `reason` (no Gemini call); an
  overloaded model is retried once on `gemini-2.5-flash-lite` (`GEMINI_FALLBACK_MODEL`), then 503 `speech_busy`.
  The app records only while the button is held and sends nothing for presses under 0.6 s.
  Without a Gemini key it answers 503 `speech_unavailable`. `POST /api/translate/text` — text version.
- `GET /api/routes/{route_id}/weather[?lat&lon&elevation]` — Open-Meteo mountain forecast at the route's highest point
  (current, 24 h hourly, daily incl. sunset), cached 30 min, with `weather_alert` for gusts > 15 m/s, temperature
  below −10 °C or heavy precipitation. The app keeps the last copy for offline use.
- `POST /api/auth/register`, `POST /api/auth/login` — passwordless upsert by phone or `device_id`, always return a
  JWT (no 409). ⚠️ Demo trade-off: anyone who knows a phone number can obtain that account's token.
- `GET /api/routes/{route_id}/active-hikers[?exclude_trip_id]` (alias `GET /api/trips/active?route_id=`) — active
  hikers on a route with position, first name, status `active` / `overdue` / `sos`, last ping time and
  `poll_seconds: 5`; the requesting account and device are excluded. Hikers on the same route see each other's exact
  position; a user without a trip on that route sees only people who opted into nearby sharing, rounded to ~100 m.
- `GET /api/weather` — Open-Meteo (no key) with a cache; offline it falls back to a climate estimate and an
  astronomical sunrise/sunset (`offline_estimate`).
- `GET /api/offline/packages[/{route_id}]` — tile manifest, GeoJSON, elevation profile, water/camp/danger points,
  no-signal zones, weather, 7 days of sunrise/sunset, phrasebook, emergency numbers 112/101/102/103.

### Privacy

The public page `/trip/{share_token}` shows only the name, route, status, timer and the last position with its time —
no phone numbers, medical card or contacts. Medical information is visible only on the password-protected rescue
dashboard. On the phone the access token is kept in the platform secure storage.

## Repository layout

```
backend/                 FastAPI app, seed routes, pytest suite, Dockerfile
mobile_app/              Flutter app (see docs/ARCHITECTURE.md)
  lib/core|data|services|state|features|widgets
  lib/l10n/app_{ky,ru,en}.arb
  assets/maplibre/       vendored MapLibre GL JS + map.html + bridge.js
  assets/data/           bundled routes seed + phrasebook
  test/                  unit + widget tests
docs/                    demo guide, architecture, offline maps, project status
.github/workflows/       backend.yml, flutter_apk.yml
render.yaml              Render deployment (web service + PostgreSQL)
```

## Deployment

- **Render:** `render.yaml` (web service + PostgreSQL). Set `RESCUE_PASSWORD`, `PUBLIC_BASE_URL`, optionally
  `TELEGRAM_*` and `LLM_API_KEY`. Run a **single** worker: the scheduler runs in-process.
- **Docker:** `docker build -t safetrek backend && docker run -p 8000:8000 -e RESCUE_PASSWORD=... safetrek`.

## Attribution

Imagery © Esri, Maxar, Earthstar Geographics · Terrain: Mapzen / AWS Open Data · © OpenStreetMap contributors © CARTO ·
Weather data by Open-Meteo.com (CC BY 4.0) · MapLibre GL JS (BSD-3-Clause) · Tailwind CSS (MIT).
