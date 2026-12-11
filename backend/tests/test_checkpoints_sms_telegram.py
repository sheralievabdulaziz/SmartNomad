"""Signal checkpoints, SMS SOS webhook, per-trip Telegram emergency contact, nearby hikers, Gemini engine."""
from datetime import timedelta

import httpx
from sqlalchemy import select

from app.models import Alert, Notification, Trip
from app.services import telegram
from app.services.safety_engine import run_safety_check
from tests.conftest import make_trip, register

RESCUE = {"X-Rescue-Password": "test-rescue-pw"}


def _trip(db, trip_id) -> Trip:
    db.expire_all()
    return db.get(Trip, trip_id)


# ------------------------------------------------------------------------------------------ checkpoints
def test_route_checkpoints_copied_and_missed_checkpoint_alerts_early(client, auth, db):
    headers, _ = auth
    route = client.get("/api/routes/1").json()
    assert len(route["checkpoints"]) == 4 and route["checkpoints"][0]["has_signal"] is True
    t = make_trip(client, headers, hours=5, checkpoints=None, emergency_telegram_chat_id="555000111")
    assert [c["status"] for c in t["checkpoints"]] == ["pending"] * 4
    assert t["checkpoints"][0]["expected_at"] and t["emergency_contact_linked"] is True
    trip = _trip(db, t["id"])
    start = trip.actual_start_time
    cp1, cp2 = trip.checkpoints[0], trip.checkpoints[1]
    # before the gate's deadline: nothing; the final return time is hours away
    assert run_safety_check(db, now=start + timedelta(minutes=cp1["expected_minutes_from_start"] + 5)) == []
    # the tourist reports a fix inside gate 1 -> passed
    r = client.post(f"/api/trips/{t['id']}/location", headers=headers, json={"lat": cp1["lat"] + 0.0005, "lon": cp1["lon"]})
    assert r.json()["checkpoints"][0]["status"] == "passed"
    # gate 2 deadline (expected + 15 min grace) passes without any fix -> early segment alert
    db.expire_all()
    ev = run_safety_check(db, now=start + timedelta(minutes=cp2["expected_minutes_from_start"] + 16))
    assert len(ev) == 1 and ev[0]["type"] == "checkpoint" and ev[0]["level"] == 2
    assert run_safety_check(db, now=start + timedelta(minutes=cp2["expected_minutes_from_start"] + 30)) == []  # no dup
    trip = _trip(db, t["id"])
    assert trip.checkpoints[1]["status"] == "missed"
    assert trip.checkpoints[2]["status"] == "pending"  # gate 3 has no signal -> never alerts
    notes = db.scalars(select(Notification).where(Notification.alert_id == ev[0]["alert_id"])).all()
    kinds = {n.recipient_type for n in notes}
    assert {"tourist", "emergency_contact", "rescue_channel", "trip_emergency_contact"} <= kinds
    assert "Missed signal checkpoint" in next(n.message for n in notes if n.recipient_type == "rescue_channel")
    # shown on /rescue
    ov = client.get("/api/rescue/overview", headers=RESCUE).json()
    row = next(x for x in ov["trips"] if x["id"] == t["id"])
    assert row["has_missed_checkpoint"] and row["color"] == "orange" and row["checkpoints"][1]["status"] == "missed"
    assert any(a["type"] == "checkpoint" for a in ov["alerts"])
    # reaching the gate late closes the checkpoint alert
    client.post(f"/api/trips/{t['id']}/location", headers=headers, json={"lat": cp2["lat"], "lon": cp2["lon"]})
    trip = _trip(db, t["id"])
    assert trip.checkpoints[1]["status"] == "passed_late"
    assert db.get(Alert, ev[0]["alert_id"]).status == "resolved"


def test_custom_checkpoints_and_slow_group_scaling(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, hours=3, checkpoints=[
        {"name": "Point B", "lat": 42.5, "lon": 74.5, "expected_minutes_from_start": 45, "has_signal": True}])
    assert [(c["name"], c["expected_minutes_from_start"]) for c in t["checkpoints"]] == [("Point B", 45)]
    # route defaults are calibrated for 8 h; a 16 h plan doubles the gate times
    slow = make_trip(client, headers, hours=16, checkpoints=None)
    assert slow["checkpoints"][0]["expected_minutes_from_start"] == 80


# ------------------------------------------------------------------------------------------ SMS
def test_sms_parser():
    from app.services.sms import parse

    p = parse("SOS! Aibek (Ала-Арча). Координаты: 42.56123, 74.48211 (https://maps.google.com/?q=42.56123,74.48211). "
              "Батарея: 37%. Trip: AbC_def-123456")
    assert (p.token, p.lat, p.lon, p.battery_pct, p.is_sos) == ("AbC_def-123456", 42.56123, 74.48211, 37, True)
    q = parse("SOS! Anna. Coordinates: unknown. Battery: ?%. Trip: tok_without_gps")
    assert q.token == "tok_without_gps" and q.lat is None and q.battery_pct is None


def test_sms_incoming_triggers_sos_and_updates_position(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers)
    token = t["share_token"]
    text = (f"SOS! Aibek Test (Ala-Archa). Координаты: 42.55012, 74.49533 "
            f"(https://maps.google.com/?q=42.55012,74.49533). Батарея: 18%. Trip: {token}")
    r = client.post("/api/sms/incoming", json={"from": "+996700000001", "text": text})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["matched"] and body["sos"] and body["trip_status"] == "alert_rescue"
    trip = _trip(db, t["id"])
    assert trip.last_known_location["lat"] == 42.55012 and trip.last_known_location["battery_pct"] == 18
    assert trip.last_known_location["source"] == "sms"
    notes = db.scalars(select(Notification).where(Notification.alert_id == body["alert_id"])).all()
    assert any(n.recipient_type == "rescue_channel" for n in notes)
    ov = client.get("/api/rescue/overview", headers=RESCUE).json()
    assert next(x for x in ov["trips"] if x["id"] == t["id"])["has_sos"] is True
    # repeated SMS: same open SOS alert, newer position
    r2 = client.post("/api/sms/incoming", json={"from": "+996700000001",
                                                "text": text.replace("42.55012", "42.54990")}).json()
    assert r2["alert_id"] == body["alert_id"]
    # Twilio-style form post gets TwiML back
    tw = client.post("/api/sms/incoming", data={"From": "+1555", "Body": text})
    assert tw.status_code == 200 and "<Response/>" in tw.text


def test_sms_unknown_trip_is_forwarded_and_secret(client, db, monkeypatch):
    r = client.post("/api/sms/incoming", json={"from": "+99655", "text": "SOS! X. Координаты: 42.1, 74.2. Trip: nope_nope_nope"})
    assert r.status_code == 200 and r.json()["matched"] is False and r.json()["forwarded_to_rescue"] is True
    assert client.post("/api/sms/incoming", json={"from": "x"}).status_code == 422
    from app.config import get_settings

    monkeypatch.setattr(get_settings(), "sms_webhook_secret", "s3cret")
    assert client.post("/api/sms/incoming", json={"text": "SOS"}).status_code == 403
    ok = client.post("/api/sms/incoming?secret=s3cret", json={"text": "SOS no token"})
    assert ok.status_code == 200


# ------------------------------------------------------------------------------------------ Telegram
def test_watch_deep_link_links_trip_contact_and_sos_goes_to_both(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, client_share_token="ClientTok_12345-")
    assert t["share_token"] == "ClientTok_12345-"
    assert t["telegram_watch_link"].endswith("?start=watch_ClientTok_12345-")
    assert t["emergency_contact_linked"] is False
    upd = {"update_id": 1, "message": {"chat": {"id": 987654321}, "from": {"language_code": "ru"},
                                       "text": f"/start watch_{t['share_token']}"}}
    r = client.post("/api/telegram/webhook", json=upd).json()
    assert r == {"handled": True, "role": "trip_emergency_contact", "trip_id": t["id"]}
    assert _trip(db, t["id"]).emergency_telegram_chat_id == "987654321"
    bad = client.post("/api/telegram/webhook", json={"message": {"chat": {"id": 1}, "text": "/start watch_unknown"}}).json()
    assert bad["handled"] is False
    # SOS -> rescue channel AND the linked relative
    client.post(f"/api/trips/{t['id']}/sos", headers=headers, json={"location": {"lat": 42.55, "lon": 74.49}})
    notes = db.scalars(select(Notification).where(Notification.trip_id == t["id"], Notification.level == 3)).all()
    by_type = {n.recipient_type: n for n in notes}
    # The relative is notified once: the first trip watcher also became the profile's emergency contact.
    relative = by_type.get("trip_emergency_contact") or by_type.get("emergency_contact")
    assert "rescue_channel" in by_type and relative is not None and relative.recipient == "987654321"
    me = client.get("/api/auth/me", headers=headers).json()
    assert me["contact_telegram_connected"] is True and me["emergency_telegram_chat_id"] == "987654321"
    assert f"http://testserver/trip/{t['share_token']}" in by_type["rescue_channel"].message


def test_manual_chat_id_patch_and_validation(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers)
    r = client.patch(f"/api/trips/{t['id']}", headers=headers,
                     json={"emergency_telegram_chat_id": "123456789", "telegram_username": "@trek_buddy",
                           "share_location_nearby": True})
    assert r.status_code == 200 and r.json()["emergency_contact_linked"] and r.json()["telegram_username"] == "trek_buddy"
    assert client.patch(f"/api/trips/{t['id']}", headers=headers, json={"emergency_telegram_chat_id": "abc"}).status_code == 422
    r = client.patch(f"/api/trips/{t['id']}", headers=headers, json={"emergency_telegram_chat_id": ""})
    assert r.json()["emergency_contact_linked"] is False
    # also through the offline queue
    s = client.post("/api/sync", headers=headers, json={"items": [
        {"idempotency_key": "upd-0001-aaaa", "type": "update", "trip_id": t["id"],
         "payload": {"emergency_telegram_chat_id": "-100200300"}}]}).json()
    assert s["applied"] == 1 and _trip(db, t["id"]).emergency_telegram_chat_id == "-100200300"


def test_level3_goes_to_trip_contact(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, emergency_telegram_chat_id="42424242")
    exp = _trip(db, t["id"]).expected_return_time
    db.expire_all()
    run_safety_check(db, now=exp + timedelta(minutes=61))
    notes = db.scalars(select(Notification).where(Notification.trip_id == t["id"], Notification.level == 3)).all()
    assert {"rescue_channel", "trip_emergency_contact"} <= {n.recipient_type for n in notes}


def test_telegram_html_links():
    html = telegram.to_html("SOS <b> & Trip: https://safetrek-kg-api.onrender.com/trip/ab_C-d_- . Map: https://maps.google.com/?q=1,2)")
    assert '<a href="https://safetrek-kg-api.onrender.com/trip/ab_C-d_-">https://safetrek-kg-api.onrender.com/trip/ab_C-d_-</a>' in html
    assert "&lt;b&gt; &amp;" in html
    assert '<a href="https://maps.google.com/?q=1,2">' in html and html.endswith("</a>)")


def test_send_message_uses_html_parse_mode(monkeypatch):
    from app.config import get_settings

    seen = {}

    def fake_post(url, json, timeout):
        seen.update(json)
        return httpx.Response(200, json={"ok": True}, headers={"content-type": "application/json"})

    monkeypatch.setattr(get_settings(), "telegram_bot_token", "123:abc")
    monkeypatch.setattr(telegram.httpx, "post", fake_post)
    status, _ = telegram.send_message("1", "Trip: https://x.example/trip/a_b_")
    assert status == "sent" and seen["parse_mode"] == "HTML" and 'href="https://x.example/trip/a_b_"' in seen["text"]


# ------------------------------------------------------------------------------------------ nearby
def test_nearby_hikers_opt_in(client, auth, db):
    headers, _ = auth
    mine = make_trip(client, headers)
    other = register(client, phone="+996700777777", name="Bakyt Nearby")
    h2 = {"Authorization": f"Bearer {other['access_token']}"}
    shared = make_trip(client, h2, share_location_nearby=True, telegram_username="bakyt_trek")
    hidden = make_trip(client, h2, route_id=2)
    for tid, h in ((shared["id"], h2), (hidden["id"], h2), (mine["id"], headers)):
        client.post(f"/api/trips/{tid}/location", headers=h, json={"lat": 42.5601, "lon": 74.4855})
    r = client.get("/api/trips/nearby", headers=headers, params={"lat": 42.56, "lon": 74.48, "radius_km": 5})
    assert r.status_code == 200
    hikers = r.json()["hikers"]
    assert [x["trip_id"] for x in hikers] == [shared["id"]]
    h = hikers[0]
    assert h["name"] == "Bakyt" and h["telegram_url"] == "https://t.me/bakyt_trek" and h["distance_km"] < 1
    assert "phone" not in h and h["lat"] == 42.56  # rounded
    far = client.get("/api/trips/nearby", headers=headers, params={"lat": 41.0, "lon": 75.0}).json()
    assert far["count"] == 0
    assert client.get("/api/trips/nearby", params={"lat": 1, "lon": 1}).status_code == 401


# ------------------------------------------------------------------------------------------ Gemini
class FakeHttp:
    def __init__(self):
        self.calls = []

    def post(self, url, json, headers):
        self.calls.append(json)
        if len(self.calls) == 1:
            parts = [{"functionCall": {"name": "list_routes", "args": {}}, "thoughtSignature": "sig"}]
        else:
            parts = [{"text": "Carry 2 L of water and turn back by 14:00."}]
        return httpx.Response(200, json={"candidates": [{"content": {"role": "model", "parts": parts}}],
                                         "modelVersion": "gemini-test"})


def test_gemini_engine_function_calling(client, monkeypatch):
    from app.ai import gemini
    from app.api import ai as ai_api
    from app.config import get_settings

    monkeypatch.setattr(get_settings(), "llm_api_key", "AIzaFAKE")
    assert get_settings().effective_llm_provider == "gemini"
    fake = FakeHttp()
    engine = gemini.GeminiEngine(http=fake)
    monkeypatch.setattr(ai_api, "get_llm", lambda: engine)
    r = client.post("/api/ai/chat", json={"message": "Can I cross a glacier river in the afternoon?", "language": "en"}).json()
    assert r["engine"] == "llm" and r["provider"] == "gemini" and "water" in r["reply"]
    assert r["tool_calls"][0]["name"] == "list_routes"
    second = fake.calls[1]["contents"]
    assert second[-2]["parts"][0]["thoughtSignature"] == "sig"
    assert "functionResponse" in second[-1]["parts"][0]
    decls = gemini.function_declarations()
    assert all("additionalProperties" not in str(d) for d in decls)


def test_add_missing_columns(client):
    from sqlalchemy import create_engine, inspect, text

    from app.database.session import add_missing_columns

    eng = create_engine("sqlite://")
    with eng.begin() as c:
        c.execute(text("CREATE TABLE trips (id INTEGER PRIMARY KEY, share_token VARCHAR(64))"))
    added = add_missing_columns(eng)
    assert "trips.emergency_telegram_chat_id" in added and "trips.checkpoints" in added
    cols = {c["name"] for c in inspect(eng).get_columns("trips")}
    assert {"share_location_nearby", "telegram_username"} <= cols


def test_llm_provider_auto_uses_gemini_for_any_real_key(monkeypatch):
    from app.ai import llm
    from app.config import get_settings

    s = get_settings()
    monkeypatch.setattr(s, "llm_provider", "auto")
    for key in ("AIzaFAKE", "AQ.Ab8RN6FAKE", "some-other-key"):
        monkeypatch.setattr(s, "llm_api_key", key)
        assert s.llm_enabled and s.effective_llm_provider == "gemini"
    for key in ("", "  ", "dummy", "DUMMY"):
        monkeypatch.setattr(s, "llm_api_key", key)
        assert not s.llm_enabled
        monkeypatch.setattr(llm, "_engine", None)
        assert llm.get_llm() is None
    monkeypatch.setattr(s, "llm_api_key", "AQ.Ab8RN6FAKE")
    monkeypatch.setattr(s, "llm_provider", "anthropic")
    assert s.effective_llm_provider == "anthropic"
