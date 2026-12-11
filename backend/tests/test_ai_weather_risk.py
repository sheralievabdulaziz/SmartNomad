from types import SimpleNamespace

import pytest

from tests.conftest import register


# ------------------------------------------------------------------ weather
def test_weather_offline_estimate_has_sun_times(client):
    r = client.get("/api/weather", params={"route_id": 3})
    assert r.status_code == 200
    w = r.json()
    assert w["source"] == "offline_estimate"
    d0 = w["daily"][0]
    assert d0["sunrise_local"] < d0["sunset_local"]
    assert d0["temp_min_c"] < d0["temp_max_c"]
    assert w["summary"]["sunset_local"] and w["summary"]["is_estimate"] is True
    assert client.get("/api/weather").status_code == 422


def test_weather_open_meteo_parsing(monkeypatch, client):
    from app.config import get_settings
    from app.services import weather

    raw = {
        "elevation": 2150, "timezone": "Asia/Bishkek",
        "current": {"temperature_2m": 4.2, "apparent_temperature": 0.1, "precipitation": 0.3, "weather_code": 61,
                    "wind_speed_10m": 22.0, "wind_gusts_10m": 48.0},
        "daily": {"time": ["2026-12-10", "2026-12-11"], "weather_code": [61, 95],
                  "temperature_2m_max": [6.0, 3.0], "temperature_2m_min": [-4.0, -9.0],
                  "precipitation_sum": [3.2, 12.5], "precipitation_probability_max": [70, 90],
                  "wind_speed_10m_max": [25.0, 40.0], "wind_gusts_10m_max": [50.0, 75.0],
                  "sunrise": ["2026-12-10T08:21", "2026-12-11T08:22"], "sunset": ["2026-12-10T17:27", "2026-12-11T17:27"]},
    }
    calls = []
    monkeypatch.setattr(get_settings(), "weather_offline", False)
    monkeypatch.setattr(weather, "fetch_open_meteo", lambda *a: calls.append(a) or raw)
    weather.clear_cache()
    w = client.get("/api/weather", params={"lat": 42.56, "lon": 74.48, "elevation": 2150}).json()
    assert w["source"] == "open-meteo"
    assert w["current"]["temperature_c"] == 4.2 and w["current"]["description"]["ru"] == "Небольшой дождь"
    assert w["daily"][0]["sunset_local"] == "17:27" and w["daily"][0]["sunset_utc"] == "2026-12-10T11:27:00Z"
    s = w["summary"]
    assert s["max_wind_kmh"] == 75.0 and s["max_precipitation_mm"] == 12.5 and s["worst_weather_code"] == 95
    client.get("/api/weather", params={"lat": 42.56, "lon": 74.48, "elevation": 2150})
    assert len(calls) == 1  # cached
    # risk engine reacts to the thunderstorm forecast
    monkeypatch.setattr(weather, "fetch_open_meteo", lambda *a: raw)
    weather.clear_cache()
    risk = client.post("/api/risk/assessment", json={"route_id": 1, "experience_level": "experienced",
                                                     "group_size": 2, "days_in_kyrgyzstan": 10}).json()
    assert risk["level"] == "not_recommended" and any(r["code"] == "storm" for r in risk["reasons"])
    weather.clear_cache()


def test_weather_network_failure_falls_back(monkeypatch, client):
    import httpx

    from app.config import get_settings
    from app.services import weather

    def boom(*a):
        raise httpx.ConnectError("down")

    monkeypatch.setattr(get_settings(), "weather_offline", False)
    monkeypatch.setattr(weather, "fetch_open_meteo", boom)
    weather.clear_cache()
    w = client.get("/api/weather", params={"lat": 41.9, "lon": 75.0}).json()
    assert w["source"] == "offline_estimate" and "error" in w
    weather.clear_cache()


# ------------------------------------------------------------------ risk
def _risk(client, **kw):
    body = {"use_weather": False, **kw}
    r = client.post("/api/risk/assessment", json=body)
    assert r.status_code == 200, r.text
    return r.json()


def test_risk_beginner_without_acclimatization_above_3000_is_not_recommended(client):
    r = _risk(client, route_id=3, experience_level="beginner", days_in_kyrgyzstan=1, has_camping_gear=True,
              group_size=2, language="ru")
    assert r["level"] == "not_recommended" and r["color"] == "#ef4444" and r["label"] == "Не рекомендуется"
    assert r["reasons"][0]["code"] == "beginner_high_no_acclim"
    assert "3000" in r["reasons"][0]["message"]
    # same beginner after acclimatization: still serious but allowed
    r2 = _risk(client, route_id=3, experience_level="beginner", days_in_kyrgyzstan=5, has_camping_gear=True,
               group_size=2, previous_altitude_experience=True)
    assert r2["level"] in ("moderate", "high")


def test_risk_levels_and_colors(client):
    low = _risk(client, route_id=5, experience_level="experienced", fitness_level="high", days_in_kyrgyzstan=7,
                group_size=3)
    assert low["level"] == "low" and low["color"] == "#22c55e"
    hard_beginner = _risk(client, route_id=4, experience_level="beginner", days_in_kyrgyzstan=10,
                          has_camping_gear=True, group_size=2)
    assert hard_beginner["level"] == "not_recommended"
    pro = _risk(client, route_id=4, experience_level="experienced", fitness_level="high", days_in_kyrgyzstan=6,
                has_camping_gear=True, previous_altitude_experience=True, group_size=2)
    assert pro["level"] in ("moderate", "high")
    no_gear = _risk(client, route_id=2, experience_level="intermediate", days_in_kyrgyzstan=4, group_size=2)
    assert no_gear["level"] in ("high", "not_recommended") and any(r["code"] == "no_gear" for r in no_gear["reasons"])
    custom = _risk(client, max_altitude_m=2000, difficulty="easy", experience_level="intermediate", group_size=2,
                   weather={"max_wind_kmh": 80}, language="ky")
    assert custom["level"] == "not_recommended" and custom["label"] == "Сунушталбайт"
    assert client.post("/api/risk/assessment", json={"experience_level": "beginner"}).status_code == 422


def test_risk_late_start_day_hike(client):
    r = _risk(client, route_id=1, experience_level="experienced", group_size=2, days_in_kyrgyzstan=5,
              start_time="2026-12-10T09:30:00Z")  # 15:30 local, sunset ~17:30, hike 5 h
    assert any(x["code"] == "late_start" for x in r["reasons"])


# ------------------------------------------------------------------ recommend / chat (rule-based)
def test_recommend_rule_based_for_beginner(client):
    r = client.post("/api/routes/recommend", json={"experience_level": "beginner", "days_in_kyrgyzstan": 1,
                                                    "days_available": 1, "language": "en"}).json()
    assert r["engine"] == "rule_based" and r["fallback_reason"] == "LLM_API_KEY not set"
    recs = r["recommendations"]
    assert recs[0]["difficulty"] == "easy" and recs[0]["recommended"]
    by_slug = {x["slug"]: x for x in recs}
    assert by_slug["ala-kul-pass-altyn-arashan"]["risk"]["level"] == "not_recommended"
    assert by_slug["son-kul"]["recommended"] is False
    assert recs[0]["name"] in r["summary"]
    assert len(recs) == 12


def test_recommend_uses_logged_in_profile(client):
    data = register(client, phone="+996700555000", experience_level="experienced", days_in_kyrgyzstan=8,
                    previous_altitude_experience=True, has_camping_gear=True, language="ru")
    h = {"Authorization": f"Bearer {data['access_token']}"}
    r = client.post("/api/routes/recommend", headers=h, json={"days_available": 3, "interests": ["lake"]}).json()
    assert r["profile"]["experience_level"] == "experienced" and r["profile"]["language"] == "ru"
    assert r["recommendations"][0]["slug"] in ("ala-kul-pass-altyn-arashan", "son-kul", "sary-chelek-lake")
    assert all(x["recommended"] for x in r["recommendations"])


@pytest.mark.parametrize(
    "message,lang,intent",
    [
        ("Помогите, я заблудился!", "ru", "emergency"),
        ("What's the weather at Son-Kul?", "en", "weather"),
        ("Когда закат на Ала-Арче?", "ru", "sun"),
        ("Кайсы маршрут мага ылайыктуу? Сунуш бериңиз", "ky", "recommend"),
        ("Is Ala-Kul safe for me?", "en", "risk"),
        ('How do you say "Where is water?" in Kyrgyz', "en", "translate"),
        ("What should I pack?", "en", "packing"),
        ("горная болезнь что делать", "ru", "altitude"),
        ("hello", "en", "greeting"),
    ],
)
def test_chat_rule_based_intents(client, message, lang, intent):
    r = client.post("/api/ai/chat", json={"message": message, "profile": {"experience_level": "beginner"}})
    assert r.status_code == 200
    body = r.json()
    assert body["engine"] == "rule_based" and body["intent"] == intent and body["language"] == lang
    assert body["reply"]


def test_chat_rule_based_grounded_answers(client):
    r = client.post("/api/ai/chat", json={"message": "Is Ala-Kul safe for me?",
                                          "profile": {"experience_level": "beginner", "days_in_kyrgyzstan": 1}}).json()
    assert r["risk"]["level"] == "not_recommended" and "Not recommended" in r["reply"]
    assert {c["name"] for c in r["tool_calls"]} >= {"assess_risk"}
    t = client.post("/api/ai/chat", json={"message": 'How do you say "Where is water?" in Kyrgyz'}).json()
    assert "Суу кайда?" in t["reply"]
    e = client.post("/api/ai/chat", json={"message": "SOS my friend is injured"}).json()
    assert "112" in e["reply"] and "Досума жардам керек." in e["reply"] and e["show_sos_button"]


# ------------------------------------------------------------------ translate
def test_translate_important_returns_ky_and_ru(client):
    r = client.post("/api/ai/translate", json={"text": "I need a doctor", "target_lang": "ru"}).json()
    assert r["translation"] == "Мне нужен врач." and r["important"] is True
    assert r["both_local"] == {"ky": "Мага дарыгер керек.", "ru": "Мне нужен врач."}
    r = client.post("/api/ai/translate", json={"text": "Помогите!", "target_lang": "en"}).json()
    assert r["translation"] == "Help!" and r["both_local"]["ky"] == "Жардам бериңиздер!"
    r = client.post("/api/ai/translate", json={"text": "Рахмат", "target_lang": "en"}).json()
    assert r["translation"] == "Thank you!" and r["important"] is False and "both_local" not in r
    r = client.post("/api/ai/translate", json={"text": "my leg is broken, please help", "target_lang": "ky"}).json()
    assert r["important"] and r["both_local"]["ky"] and r["both_local"]["ru"] and r["emergency_number"] == "112"


# ------------------------------------------------------------------ offline packages
def test_offline_packages(client):
    lst = client.get("/api/offline/packages").json()
    assert len(lst) == 12 and all(p["tile_count"] > 0 and p["version"] == 1 for p in lst)
    pkg = client.get("/api/offline/packages/4").json()
    assert pkg["disclaimer"] == "DEMO ROUTE — NOT FOR REAL NAVIGATION"
    assert pkg["geojson"]["type"] == "FeatureCollection" and len(pkg["elevation_profile"]) > 10
    assert pkg["tiles"]["min_zoom"] == 10 and pkg["tiles"]["max_zoom"] == 14
    assert {s["id"] for s in pkg["tiles"]["sources"]} == {"satellite", "terrain", "labels"}
    assert len(pkg["tiles"]["tiles"]) == pkg["tiles"]["tile_count_per_source"]
    assert pkg["weather"]["daily"] and pkg["sun"][0]["sunset_local"]
    phrases = pkg["phrasebook"]
    assert len(phrases) >= 20 and all(p["ky"] and p["ru"] and p["en"] for p in phrases)
    assert pkg["emergency"]["numbers"][0]["number"] == "112"
    # stable version when nothing changed
    assert client.get("/api/offline/packages").json()[3]["version"] == 1
    assert client.get("/api/offline/packages/999").status_code == 404


# ------------------------------------------------------------------ LLM tool calling (fake Claude client)
class FakeClaude:
    """Mimics anthropic.Anthropic().beta.messages.create for a 2-step tool-use conversation."""

    def __init__(self, fail=False):
        self.requests = []
        self.fail = fail
        self.beta = SimpleNamespace(messages=SimpleNamespace(create=self._create))
        self.messages = SimpleNamespace(create=self._create_plain)

    def _create(self, **kw):
        self.requests.append(kw)
        if self.fail:
            raise RuntimeError("api down")
        if len(self.requests) == 1:
            return SimpleNamespace(stop_reason="tool_use", model=kw["model"], content=[
                SimpleNamespace(type="text", text="Let me check."),
                SimpleNamespace(type="tool_use", id="tu_1", name="assess_risk",
                                input={"route_id": 4, "experience_level": "beginner", "days_in_kyrgyzstan": 1}),
            ])
        return SimpleNamespace(stop_reason="end_turn", model=kw["model"], content=[
            SimpleNamespace(type="text", text="Ala-Kul is NOT recommended for you. Try Ala-Archa."),
        ])

    def _create_plain(self, **kw):
        return SimpleNamespace(stop_reason="end_turn", content=[
            SimpleNamespace(type="text", text='{"ky": "Суу кайда?", "ru": "Где вода?", "en": "Where is water?"}')])


def test_llm_tool_calling_loop(client, monkeypatch):
    from app.ai import llm

    fake = FakeClaude()
    engine = llm.ClaudeEngine(client=fake)
    monkeypatch.setattr(llm, "get_llm", lambda: engine)
    from app.api import ai as ai_api

    monkeypatch.setattr(ai_api, "get_llm", lambda: engine)
    r = client.post("/api/ai/chat", json={"message": "Can I do Ala-Kul tomorrow?", "language": "en"}).json()
    assert r["engine"] == "llm" and "NOT recommended" in r["reply"]
    assert r["tool_calls"] == [{"name": "assess_risk", "input": {"route_id": 4, "experience_level": "beginner",
                                                                  "days_in_kyrgyzstan": 1}, "error": False}]
    first, second = fake.requests
    assert first["fallbacks"] == "default" and {t["name"] for t in first["tools"]} >= {"assess_risk", "get_weather"}
    tool_result = second["messages"][-1]["content"][0]
    assert tool_result["type"] == "tool_result" and tool_result["tool_use_id"] == "tu_1"
    assert '"not_recommended"' in tool_result["content"]


def test_llm_failure_falls_back_to_rules(client, monkeypatch):
    from app.ai import llm
    from app.api import ai as ai_api

    engine = llm.ClaudeEngine(client=FakeClaude(fail=True))
    monkeypatch.setattr(ai_api, "get_llm", lambda: engine)
    r = client.post("/api/ai/chat", json={"message": "What should I pack?"}).json()
    assert r["engine"] == "rule_based" and r["fallback_reason"].startswith("llm_error")
    rec = client.post("/api/routes/recommend", json={"experience_level": "beginner"}).json()
    assert rec["engine"] == "rule_based" and rec["recommendations"]


def test_route_weather_endpoint_and_mountain_alert(monkeypatch, client):
    from datetime import datetime, timedelta

    from app.config import get_settings
    from app.services import weather
    from app.services.sun import KG_TZ

    now = datetime.now(KG_TZ).replace(minute=0, second=0, microsecond=0)
    hours = [(now + timedelta(hours=i)).strftime("%Y-%m-%dT%H:00") for i in range(-2, 30)]
    calm = {
        "elevation": 3370, "timezone": "Asia/Bishkek",
        "current": {"temperature_2m": 6.0, "apparent_temperature": 3.0, "precipitation": 0.0, "weather_code": 1,
                    "wind_speed_10m": 18.0, "wind_gusts_10m": 30.0},
        "hourly": {"time": hours, "temperature_2m": [5.0] * len(hours), "precipitation_probability": [10] * len(hours),
                   "wind_speed_10m": [18.0] * len(hours), "weather_code": [1] * len(hours)},
        "daily": {"time": [now.date().isoformat()], "temperature_2m_max": [9.0], "temperature_2m_min": [-2.0],
                  "sunrise": [now.strftime("%Y-%m-%dT07:50")], "sunset": [now.strftime("%Y-%m-%dT17:31")],
                  "wind_gusts_10m_max": [40.0], "precipitation_sum": [0.0]},
    }
    calls = []
    monkeypatch.setattr(get_settings(), "weather_offline", False)
    monkeypatch.setattr(weather, "fetch_open_meteo", lambda *a: calls.append(a) or calm)
    weather.clear_cache()
    w = client.get("/api/routes/ala-archa-ak-sai-waterfall/weather").json()
    assert w["point"]["kind"] == "route_highest_point" and w["point"]["elevation_m"] == 3370
    assert calls[0][2] == 3370  # forecast requested for the route's altitude
    assert w["weather_alert"] is False and w["card"]["sunset_local"] == "17:31"
    assert w["card"]["wind_gusts_ms"] == 8.3 and len(w["hourly"]) == 24 and w["hourly"][0]["time_local"] >= hours[2]
    # stormy and freezing at the hiker's position
    storm = {**calm, "current": {**calm["current"], "temperature_2m": -14.0, "wind_gusts_10m": 72.0, "weather_code": 75}}
    monkeypatch.setattr(weather, "fetch_open_meteo", lambda *a: storm)
    w = client.get("/api/routes/1/weather", params={"lat": 42.55, "lon": 74.5, "elevation": 3000}).json()
    assert w["point"]["kind"] == "custom_point" and w["weather_alert"] is True
    assert {r["code"] for r in w["weather_alert_reasons"]} == {"wind", "cold", "precipitation"}
    assert client.get("/api/routes/1/weather", params={"lat": 42.55}).status_code == 422
    assert client.get("/api/routes/999/weather").status_code == 404
    weather.clear_cache()
    # the offline climate estimate can only warn about cold (it has no wind/precipitation data)
    monkeypatch.setattr(get_settings(), "weather_offline", True)
    est = client.get("/api/routes/1/weather").json()
    assert est["card"]["is_estimate"] and {r["code"] for r in est["weather_alert_reasons"]} <= {"cold"}
    weather.clear_cache()
