# Demo guide (≈ 7 minutes)

A script for presenting Safe Trek KG: the Android app plus the backend and rescue dashboard.

> All data in the demo is synthetic. The rescue dashboard is **not** connected to official emergency services.

## 0. Preparation (before the presentation)

1. **Backend** on the laptop:
   ```bash
   cd backend
   pip install -r requirements.txt
   cp .env.example .env
   uvicorn app.main:app --host 0.0.0.0 --port 8000
   ```
   Open http://localhost:8000/rescue and log in (`rescue-demo` when `RESCUE_PASSWORD` is empty outside production).
2. **APK:** download `SafeTrekKG-release.apk` from the latest *flutter-apk* GitHub Actions run (Artifacts) and
   install it: `adb install -r SafeTrekKG-release.apk`.
3. **Server URL in the app:**
   - Android emulator: the default `http://10.0.2.2:8000` already points at the laptop.
   - Real phone on the same Wi-Fi: Profile → **Server URL** → `http://<laptop LAN IP>:8000`.
     Cleartext HTTP to a LAN address is blocked by the network security config, so for a real phone either run the
     backend behind HTTPS (e.g. the Render deployment) or use the emulator.
4. While online, open the Map tab once and run **Download Offline Map** for *Ala-Archa: Ak-Sai Waterfall*
   (3 km buffer). This is what makes the airplane-mode part of the demo work.
5. Optional: put the phone screen on the projector (`scrcpy`).

## 1. Onboarding and the pledge (1 min)

1. First launch: the language picker shows **Кыргызча / Русский / English**. Pick Kyrgyz to show that the whole UI
   switches; then go on in the language of the jury (it can be changed later in Profile).
2. Profile steps: name, phone, country, age → experience, fitness, days in Kyrgyzstan, gear checklist
   (tent, first-aid kit, warm clothes, power bank) → emergency contact + **Telegram linking** → optional medical card.
3. **Responsible Tourist Pledge:** the accept button stays disabled until all six points are ticked. Accepting
   gives the badge **Responsible Traveler — Kyrgyzstan** (also shown in Profile).

## 2. AI Assistant (1.5 min)

1. Tab **AI Assistant → Chat**. Ask: *"I'm a beginner, 2 days in Kyrgyzstan, I want an easy day hike near Bishkek."*
2. The answer contains a **route card**: colour risk level, current weather (Open-Meteo), sunset time, elevation
   profile and a gear checklist. Tap **Confirm route** → goes to trip planning.
3. **Translator** tab: type *"I need a doctor"* → Kyrgyz and Russian versions, tap the speaker icon (TTS).
4. **Phrasebook** tab: works offline; emergency phrases are on top.

## 3. 3D map (1 min)

1. Tab **Map**: satellite imagery on 3D terrain, route in **blue**, **red** dangerous sections, markers for start,
   finish, water, camp and danger.
2. Show the buttons: 2D/3D, compass reset, my location, Follow Me, fullscreen.
3. Tap a point on the **elevation chart** under the map: the camera flies to that point.

## 4. Trip, airplane mode and SOS (2 min)

1. Explore → *Ala-Archa* → **Plan this trip**: group size, expected return time (sunset warning if late), notes →
   **Start the trip now** → **Register trip**.
2. Profile → **Demo mode** → enable **DEMO GPS — SIMULATED LOCATION** (a banner appears on every screen). The
   simulated hiker walks along the trail: on the map the walked part turns **green**, the blue dot moves.
3. **Turn on airplane mode.** The map keeps rendering in 3D from the offline tiles (loopback server).
4. Enable **Simulate leaving the trail** → after a few seconds: **Off the trail!** warning + notification.
5. Open the active trip: big countdown, altitude, remaining distance, GPS / network status.
6. Press **SOS** → confirmation dialog → **SEND SOS**. Because there is no network:
   - the SOS is stored in the queue with status **Saved Offline**;
   - **Send SOS by SMS** opens the SMS app with `SAFETREK SOS`, trip ID, LAT, LON, altitude, accuracy and time.
7. Home → **Sync queue**: every action (create trip, start, GPS points, SOS) is **Saved Offline**.
8. **Turn airplane mode off.** Within seconds the queue flushes: statuses become **Pending Sync → Delivered**, and the
   SOS appears as a **level 3** alert on the rescue dashboard on the laptop.
9. **Share Live Trip** → share sheet with the public link `/trip/{share_token}`. Open it in the laptop browser: name,
   route, status, timer and last position — no phone numbers or medical data.

## 5. Automatic escalation (1 min)

1. Profile → Demo mode → **Run demo alert escalation** (calls `POST /api/demo/simulate-overdue`).
   Alternatively use **▶ Simulate overdue (demo)** on the dashboard.
2. Demo time runs 60× faster: ~0 s level 1 (yellow, hiker), ~30 s level 2 (orange, Telegram to the contact),
   ~60 s level 3 (red, rescue dashboard). The dashboard camera flies to the new alert; press **Acknowledge**.
3. "Sent" messages (without a Telegram token they are only logged): `GET /api/demo/notifications`.

## 6. Wrap-up

- Press **I Returned** on the active trip → all alerts close and the contact gets a stand-down message.
- Mention: works in 3 languages, offline-first, idempotent sync (no duplicate SOS), honest status in
  [PROJECT_STATUS.md](PROJECT_STATUS.md).

## Troubleshooting

| Symptom | Fix |
|---|---|
| Routes show "offline (bundled)" while online | Check Profile → Server URL; from the emulator use `10.0.2.2`, not `localhost` |
| Map is a flat 2D drawing | The device / emulator has no WebGL; enable GPU in the AVD settings (*Graphics: Hardware*) |
| Map blank in airplane mode | The offline map was not downloaded for this route, or you zoomed beyond the downloaded area |
| AI answers are short / rule-based | Expected without `LLM_API_KEY` on the backend, or when offline |
| No GPS on the emulator | Use Demo GPS, or set a location in the emulator's *Extended controls → Location* |
| Reset everything | Profile → **Reset app data** (deletes profile, trips, queue and offline maps on the device); dashboard **Reset demo** |
