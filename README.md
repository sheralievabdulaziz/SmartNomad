# 🏔 Safe Trek KG

**Explore Kyrgyzstan. Stay Safe. Stay Connected.**

Платформа безопасности туристов в горах Кыргызстана (хакатон SMARTNOMAD). Турист указывает маршрут и время возвращения;
если он не вернулся, система автоматически поднимает тревогу по трём уровням: сам турист → близкий человек (Telegram)
→ 3D-панель спасателей.

> ⚠️ **DEMO.** Панель спасателей **не подключена к официальным экстренным службам**. Маршруты — приблизительные
> наброски (`DEMO ROUTE — NOT FOR REAL NAVIGATION`), а не проверенные GPX-треки. В экстренной ситуации звоните **112**.

## Этап 1 — что сделано

| Итерация | Содержание |
|---|---|
| 1. Foundation | FastAPI-монорепозиторий, модели SQLAlchemy (SQLite/PostgreSQL), сидирование 4 маршрутов на `ky`/`ru`/`en`, `GET /health`, JWT-авторизация, API маршрутов |
| 2. Safety Engine | Жизненный цикл похода, офлайн-очередь `POST /api/sync` (идемпотентность), APScheduler (UTC), эскалация 1→2→3 без дублей, Telegram + `DEMO MODE`, публичная страница `/trip/{token}`, демо-режим с ускорением времени |
| 3. Rescue Dashboard | `/rescue` с паролем, полноэкранная 3D-карта MapLibre (Esri Imagery + AWS Terrarium DEM, `pitch: 60`), статистика, фильтры, автообновление, карточка тревоги, `Acknowledge` + перелёт камеры |
| 4. AI & Safety | Open-Meteo + офлайн-расчёт восхода/заката, детерминированная оценка риска, AI-чат и подбор маршрута (Claude с tool calling + Rule-Based fallback), переводчик `ky`/`ru`/`en`, офлайн-пакеты |

Тесты: **44 pytest-теста** (SQLite и PostgreSQL 16), `ruff` — без замечаний.

## Быстрый старт

```bash
cd backend
pip install -r requirements.txt
cp .env.example .env        # все секреты необязательны: без них приложение работает в DEMO MODE
uvicorn app.main:app --reload
```

- API и Swagger: http://localhost:8000/docs
- Панель спасателей: http://localhost:8000/rescue (пароль — `RESCUE_PASSWORD`; при пустом значении вне production — `rescue-demo`)
- Тесты: `cd backend && pytest` (на PostgreSQL: `TEST_DATABASE_URL=postgresql://user:pw@localhost/db pytest`)

### Демо-сценарий для защиты (≈3 минуты)

1. Откройте `/rescue`, войдите.
2. Нажмите **▶ Simulate overdue (demo)** (или `POST /api/demo/simulate-overdue`). Создаётся изолированный демо-поход
   (`is_demo=true`) с треком, который «обрывается» на маршруте.
3. Время демо-походов ускорено (`DEMO_TIME_SCALE=60`: 1 час = 1 минута, проверка каждые 5 с):
   ~0 с — уровень 1 (жёлтый), ~30 с — уровень 2 (оранжевый, «Telegram» близкому), ~60 с — уровень 3 (красный, панель).
4. Камера сама перелетает к новой тревоге 3-го уровня; нажмите **Acknowledge**.
5. «Отправленные» сообщения — `GET /api/demo/notifications`; очистка — **Reset demo** (`POST /api/demo/reset`).

## Как работает эскалация

```
expected_return_time + OVERDUE_GRACE_MINUTES → Уровень 1: уведомление туристу (in-app + Telegram)  [overdue_user]
                     + LEVEL2_DELAY_MINUTES (30) → Уровень 2: Telegram близкому с координатами и ссылкой [overdue_contact]
                     + LEVEL3_DELAY_MINUTES (30) → Уровень 3: Rescue Dashboard + Telegram-канал спасателей [alert_rescue]
```

- Задание APScheduler `safety_check` (каждые `SCHEDULER_INTERVAL_SECONDS`, UTC) и `demo_tick` (только демо-походы).
- Тревоги не дублируются (одна открытая тревога на поход/уровень), пропущенные уровни догоняются по порядку.
- `return` закрывает все тревоги и сообщает близкому и спасателям «отбой»; `extend` отменяет просрочку, но **не SOS**.
- `SOS` — сразу уровень 3; повторные нажатия обновляют координаты той же тревоги.
- Без `TELEGRAM_BOT_TOKEN` ничего не отправляется: сообщения сохраняются в таблице `notifications` со статусом `demo_logged`.
- Привязка Telegram: `GET /api/telegram/link` выдаёт ссылки `t.me/<bot>?start=c_…` (для близкого) и `?start=u_…`
  (для себя); бот получает `/start <код>` через `POST /api/telegram/webhook` или polling (`TELEGRAM_POLLING=true`).

## Офлайн-синхронизация

Мобильное приложение копит действия без связи и отправляет пачкой в `POST /api/sync`:

```json
{"items": [{"idempotency_key": "uuid-1", "type": "location", "trip_id": 7,
            "payload": {"lat": 42.55, "lon": 74.49, "recorded_at": "2026-12-10T08:00:00Z"}}]}
```

Типы: `location`, `location_batch`, `check_in`, `sos`, `start`, `return`, `extend`, `cancel`. Каждый ключ
применяется ровно один раз (`applied` / `duplicate` / `rejected`); точки, пришедшие не по порядку, не сдвигают
«последнюю известную позицию» назад.

## AI и безопасность

- `POST /api/risk/assessment` — детерминированные правила, уровни **Low / Moderate / High / Not Recommended**
  (зелёный / жёлтый / оранжевый / красный) с причинами и советами на выбранном языке. Жёсткие правила: новичок без
  акклиматизации (< 3 дней) выше 3000 м, новичок на сложном маршруте, быстрый набор > 3500 м, ночёвка без снаряжения,
  гроза / ветер ≥ 70 км/ч → `not_recommended`.
- `POST /api/ai/chat`, `POST /api/routes/recommend` — при заданном `LLM_API_KEY` используется Claude (`LLM_MODEL`,
  по умолчанию `claude-opus-5-5`) с tool calling (`list_routes`, `get_route_details`, `assess_risk`, `get_weather`,
  `recommend_routes`, `translate_phrase`) и включёнными серверными fallback-моделями при отказе. Без ключа
  или при любой ошибке работает **Rule-Based Recommendation Engine**, вызывающий те же инструменты.
- `POST /api/ai/translate` — офлайн-разговорник (29 фраз); для экстренных фраз всегда возвращаются и кыргызский,
  и русский вариант (`both_local`). Частичный машинный перевод экстренного сообщения не выдаётся — вместо него
  ближайшая проверенная фраза.
- `GET /api/weather` — Open-Meteo (без ключа) с кешем; без сети — климатическая оценка с поправкой на высоту и
  астрономический расчёт восхода/заката (помечено `offline_estimate`).
- `GET /api/offline/packages[/{route_id}]` — манифест тайлов (z10–14, спутник + рельеф + подписи), GeoJSON,
  профиль высот, точки воды/ночёвки/опасности, зоны без связи, погода, восход/закат на 7 дней, разговорник, номера 112/101/102/103.

## Приватность

Публичная страница `/trip/{share_token}` показывает только имя, маршрут, статус, таймер и последнюю позицию со временем
получения — без телефонов, медкарты и контактов. Медицинская информация видна только в защищённой паролем панели спасателей.

## Структура

```
backend/
  app/
    api/         # роутеры: auth, routes, trips+sync, demo, telegram, public, rescue, ai, weather/risk/offline
    models/      # User, Route, Trip, LocationUpdate, Alert, Notification, OfflinePackage, SyncOperation
    schemas/     # Pydantic-схемы (UTC-даты с "Z")
    services/    # safety_engine, trips, sync, telegram, demo, weather, sun, risk, recommend, offline
    ai/          # llm (Claude tool calling), rule_engine, tools, translator, phrasebook
    security/    # PBKDF2-пароли, JWT, сессия панели спасателей
    scheduler/   # APScheduler
    templates/   # rescue.html, rescue_login.html, trip_public.html (Tailwind CDN + MapLibre GL)
    static/      # map3d.js — общая 3D-карта
  seed/          # 4 маршрута (ky/ru/en)
  tests/         # pytest
render.yaml, backend/Dockerfile, .github/workflows/backend.yml
```

## Деплой

- **Render**: `render.yaml` (web-сервис + PostgreSQL). Задайте `RESCUE_PASSWORD`, `PUBLIC_BASE_URL`, при желании
  `TELEGRAM_*` и `LLM_API_KEY`. Запускайте **один** воркер — планировщик работает внутри процесса.
- **Docker**: `docker build -t safetrek backend && docker run -p 8000:8000 -e RESCUE_PASSWORD=... safetrek`.

## Атрибуция

Imagery © Esri, Maxar, Earthstar Geographics · Terrain: Mapzen / AWS Open Data · © OpenStreetMap contributors © CARTO ·
Weather data by Open-Meteo.com (CC BY 4.0) · MapLibre GL JS (BSD-3) · Tailwind CSS (MIT).
