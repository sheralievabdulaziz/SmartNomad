from datetime import datetime, timedelta

from sqlalchemy import select

from app.models import Alert, Notification, Trip
from app.services.safety_engine import run_safety_check
from app.utils import utcnow
from tests.conftest import make_trip, register


def _expected(db, trip_id) -> datetime:
    db.expire_all()
    return db.get(Trip, trip_id).expected_return_time


def test_trip_lifecycle(client, auth):
    headers, _ = auth
    t = make_trip(client, headers, start_now=False)
    assert t["status"] == "draft"
    assert t["share_url"].endswith(f"/trip/{t['share_token']}")
    assert t["escalation"]["level2_at"] > t["escalation"]["level1_at"]
    r = client.post(f"/api/trips/{t['id']}/start", headers=headers)
    assert r.json()["status"] == "active"
    r = client.post(f"/api/trips/{t['id']}/location", headers=headers, json={"lat": 42.56, "lon": 74.48, "altitude_m": 2200})
    assert r.json()["last_known_location"]["lat"] == 42.56
    r = client.post(f"/api/trips/{t['id']}/check-in", headers=headers, json={"message": "all good"})
    assert r.json()["last_check_in_at"]
    old = r.json()["expected_return_time"]
    r = client.post(f"/api/trips/{t['id']}/extend", headers=headers, json={"minutes": 60})
    assert r.json()["expected_return_time"] > old
    r = client.post(f"/api/trips/{t['id']}/return", headers=headers)
    assert r.json()["status"] == "returned" and r.json()["returned_at"]
    # cannot post location to a finished trip
    assert client.post(f"/api/trips/{t['id']}/location", headers=headers, json={"lat": 1, "lon": 1}).status_code == 409
    assert len(client.get("/api/trips", headers=headers).json()) == 1


def test_trip_validation_and_ownership(client, auth):
    headers, _ = auth
    now = datetime.utcnow()
    r = client.post("/api/trips", headers=headers, json={"route_id": 1, "start_time": now.isoformat(),
                                                          "expected_return_time": (now - timedelta(hours=1)).isoformat()})
    assert r.status_code == 422
    assert client.post("/api/trips", headers=headers, json={"route_id": 99, "expected_return_time": (now + timedelta(hours=2)).isoformat()}).status_code == 404
    t = make_trip(client, headers)
    other = register(client, phone="+996700999999")
    h2 = {"Authorization": f"Bearer {other['access_token']}"}
    assert client.get(f"/api/trips/{t['id']}", headers=h2).status_code == 404
    assert client.post(f"/api/trips/{t['id']}/sos", headers=h2, json={}).status_code == 404


def test_three_level_escalation_no_duplicates_and_cancel(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, hours=4)
    exp = _expected(db, t["id"])
    # not yet overdue
    assert run_safety_check(db, now=exp - timedelta(minutes=1)) == []
    # Level 1 at expected time
    ev = run_safety_check(db, now=exp + timedelta(minutes=1))
    assert [e["level"] for e in ev] == [1]
    assert client.get(f"/api/trips/{t['id']}", headers=headers).json()["status"] == "overdue_user"
    # duplicate check: same moment again -> nothing
    assert run_safety_check(db, now=exp + timedelta(minutes=2)) == []
    # Level 2 after +30 min
    ev = run_safety_check(db, now=exp + timedelta(minutes=31))
    assert [e["level"] for e in ev] == [2]
    trip = client.get(f"/api/trips/{t['id']}", headers=headers).json()
    assert trip["status"] == "overdue_contact" and trip["current_alert_level"] == 2
    # Level 3 after another +30 min
    ev = run_safety_check(db, now=exp + timedelta(minutes=61))
    assert [e["level"] for e in ev] == [3]
    assert run_safety_check(db, now=exp + timedelta(minutes=120)) == []
    db.expire_all()
    alerts = db.scalars(select(Alert).where(Alert.trip_id == t["id"])).all()
    assert sorted(a.level for a in alerts) == [1, 2, 3]
    notes = db.scalars(select(Notification).where(Notification.trip_id == t["id"])).all()
    by_type = {(n.level, n.recipient_type) for n in notes}
    assert (1, "tourist") in by_type and (2, "emergency_contact") in by_type and (3, "rescue_channel") in by_type
    contact_msg = next(n for n in notes if n.level == 2 and n.recipient_type == "emergency_contact")
    assert contact_msg.status == "demo_logged"  # no TELEGRAM_BOT_TOKEN -> DEMO MODE
    assert f"/trip/{t['share_token']}" in contact_msg.message
    # in-app notifications for the tourist
    inbox = client.get("/api/notifications", headers=headers).json()
    assert any(n["level"] == 1 for n in inbox)
    # return cancels everything and informs contact + rescue channel
    r = client.post(f"/api/trips/{t['id']}/return", headers=headers)
    assert r.json()["status"] == "returned" and r.json()["current_alert_level"] == 0
    db.expire_all()
    assert all(a.status == "resolved" and a.resolution == "returned"
               for a in db.scalars(select(Alert).where(Alert.trip_id == t["id"])))
    safe = db.scalars(select(Notification).where(Notification.trip_id == t["id"], Notification.level.is_(None))).all()
    assert {n.recipient_type for n in safe} == {"emergency_contact", "rescue_channel"}
    assert run_safety_check(db, now=exp + timedelta(hours=5)) == []


def test_catch_up_fires_all_missing_levels_in_order(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, hours=2)
    exp = _expected(db, t["id"])
    ev = run_safety_check(db, now=exp + timedelta(hours=3))
    assert [e["level"] for e in ev] == [1, 2, 3]


def test_extend_while_overdue_resets_to_active(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers, hours=1)
    exp = _expected(db, t["id"])
    run_safety_check(db, now=exp + timedelta(minutes=40))
    # Pretend the real clock has not passed expected (we simulated `now`): extend from max(expected, now)
    r = client.post(f"/api/trips/{t['id']}/extend", headers=headers, json={"minutes": 120})
    body = r.json()
    assert body["status"] == "active" and body["current_alert_level"] == 0
    assert all(a["status"] == "resolved" and a["resolution"] == "extended" for a in body["alerts"])


def test_sos_is_immediate_level3_and_deduplicated(client, auth, db):
    headers, _ = auth
    t = make_trip(client, headers)
    r = client.post(f"/api/trips/{t['id']}/sos", headers=headers,
                    json={"location": {"lat": 42.55, "lon": 74.49, "altitude_m": 2500}, "message": "twisted ankle"})
    body = r.json()
    assert body["status"] == "alert_rescue" and body["current_alert_level"] == 3
    client.post(f"/api/trips/{t['id']}/sos", headers=headers, json={"location": {"lat": 42.551, "lon": 74.491}})
    db.expire_all()
    sos = db.scalars(select(Alert).where(Alert.trip_id == t["id"], Alert.type == "sos")).all()
    assert len(sos) == 1 and abs(sos[0].lat - 42.551) < 1e-9
    # extending the timer does not cancel an SOS
    r = client.post(f"/api/trips/{t['id']}/extend", headers=headers, json={"minutes": 30})
    assert r.json()["status"] == "alert_rescue"


def test_sync_queue_idempotency(client, auth):
    headers, _ = auth
    t = make_trip(client, headers)
    base = utcnow()
    items = [
        {"idempotency_key": "loc-0001-aaaa", "type": "location", "trip_id": t["id"],
         "payload": {"lat": 42.560, "lon": 74.480, "recorded_at": (base - timedelta(minutes=10)).isoformat() + "Z"}},
        {"idempotency_key": "loc-0002-aaaa", "type": "location_batch", "trip_id": t["id"],
         "payload": {"points": [{"lat": 42.555, "lon": 74.49, "recorded_at": (base - timedelta(minutes=5)).isoformat() + "Z"},
                                {"lat": 42.558, "lon": 74.485, "recorded_at": (base - timedelta(minutes=20)).isoformat() + "Z"}]}},
        {"idempotency_key": "chk-0003-aaaa", "type": "check_in", "trip_id": t["id"], "payload": {}},
        {"idempotency_key": "bad-0004-aaaa", "type": "location", "trip_id": 9999, "payload": {"lat": 1, "lon": 1}},
    ]
    r = client.post("/api/sync", headers=headers, json={"items": items})
    assert r.status_code == 200
    body = r.json()
    assert (body["applied"], body["duplicates"], body["rejected"]) == (3, 0, 1)
    # out-of-order points must not move the "last known" marker backwards
    trip = client.get(f"/api/trips/{t['id']}", headers=headers).json()
    assert trip["last_known_location"]["lat"] == 42.555
    # replaying the queue (e.g. lost HTTP response) is a no-op
    again = client.post("/api/sync", headers=headers, json={"items": items}).json()
    assert (again["applied"], again["duplicates"], again["rejected"]) == (0, 4, 0)
    from app.database import SessionLocal
    from app.models import LocationUpdate

    with SessionLocal() as s:
        assert len(s.scalars(select(LocationUpdate).where(LocationUpdate.trip_id == t["id"])).all()) == 3
    # return via the queue
    r = client.post("/api/sync", headers=headers, json={"items": [
        {"idempotency_key": "ret-0005-aaaa", "type": "return", "trip_id": t["id"]}]}).json()
    assert r["results"][0]["result"]["trip_status"] == "returned"


def test_demo_simulate_overdue_accelerated(client, db):
    st = client.get("/api/demo/status").json()
    assert st["time_scale"] == 60
    r = client.post("/api/demo/simulate-overdue", json={"route_id": 4, "overdue_minutes": 1})
    assert r.status_code == 200
    trip = r.json()["trip"]
    assert trip["is_demo"] and trip["status"] == "active" and trip["last_known_location"]
    exp = _expected(db, trip["id"])
    # accelerated: 30 simulated minutes == 30 real seconds when scale=60
    # (demo trips also carry the route's signal checkpoints; their alerts are typed "checkpoint")
    ev = run_safety_check(db, now=exp + timedelta(seconds=31), demo_only=True)
    assert [e["level"] for e in ev if e.get("type") != "checkpoint"] == [1, 2]
    ev = run_safety_check(db, now=exp + timedelta(seconds=61), demo_only=True)
    assert [e["level"] for e in ev if e.get("type") != "checkpoint"] == [3]
    logs = client.get("/api/demo/notifications").json()
    assert logs and all(n["status"] == "demo_logged" for n in logs if n["channel"] == "telegram")
    # isolation: demo trips are not visible to real users, and reset removes only demo data
    real = register(client, phone="+996700123123")
    assert client.get("/api/trips", headers={"Authorization": f"Bearer {real['access_token']}"}).json() == []
    out = client.post("/api/demo/reset").json()
    assert out["deleted_trips"] == 1 and out["deleted_users"] == 1
    db.expire_all()
    assert db.get(Trip, trip["id"]) is None


def test_demo_target_level(client):
    r = client.post("/api/demo/simulate-overdue", json={"target_level": 3, "route_id": 1})
    trip = r.json()["trip"]
    assert trip["status"] == "alert_rescue" and trip["current_alert_level"] == 3
    assert len(trip["alerts"]) == 3


def test_public_trip_page_hides_private_data(client, auth):
    headers, user = auth
    t = make_trip(client, headers)
    client.post(f"/api/trips/{t['id']}/location", headers=headers, json={"lat": 42.56, "lon": 74.48})
    r = client.get(f"/api/public/trips/{t['share_token']}")
    assert r.status_code == 200
    text = r.text
    assert user["phone"] not in text and "penicillin" not in text and "+996555123456" not in text and "Mom" not in text
    data = r.json()
    assert data["tourist_name"] == "Aibek"
    assert data["last_known_location"]["lat"] == 42.56 and data["last_known_location"]["received_at"]
    assert data["route"]["disclaimer"] == "DEMO ROUTE — NOT FOR REAL NAVIGATION"
    page = client.get(f"/trip/{t['share_token']}")
    assert page.status_code == 200 and "maplibre-gl" in page.text and "DEMO ROUTE" in page.text
    assert "penicillin" not in page.text
    assert client.get("/trip/nonexistent").status_code == 404


def test_telegram_linking_via_start(client, auth, db):
    headers, user = auth
    links = client.get("/api/telegram/link", headers=headers).json()
    assert links["mode"] == "DEMO MODE" and "?start=c_" in links["contact_link"]
    code = links["contact_link"].split("start=")[1]
    r = client.post("/api/telegram/webhook", json={"update_id": 1, "message": {"text": f"/start {code}", "chat": {"id": 555}}})
    assert r.json() == {"handled": True, "role": "emergency_contact", "user_id": user["id"]}
    me = client.get("/api/auth/me", headers=headers).json()
    assert me["emergency_contact_telegram_linked"] is True
    r = client.post("/api/telegram/webhook", json={"update_id": 2, "message": {"text": "/start bogus", "chat": {"id": 1}}})
    assert r.json()["handled"] is False


def test_telegram_live_send_uses_api(monkeypatch, client, auth, db):
    """With a token configured, Level 2 goes through the Telegram Bot API to the linked contact chat."""
    from app.config import get_settings
    from app.services import telegram

    headers, user = auth
    code = client.get("/api/telegram/link", headers=headers).json()["contact_link"].split("start=")[1]
    client.post("/api/telegram/webhook", json={"message": {"text": f"/start {code}", "chat": {"id": 777}}})
    sent = []

    class Resp:
        status_code = 200
        headers = {"content-type": "application/json"}

        def json(self):
            return {"ok": True}

    monkeypatch.setattr(get_settings(), "telegram_bot_token", "123:fake")
    monkeypatch.setattr(telegram.httpx, "post", lambda url, json, timeout: sent.append(json) or Resp())
    t = make_trip(client, headers, hours=1)
    exp = _expected(db, t["id"])
    run_safety_check(db, now=exp + timedelta(minutes=31))
    assert any(m["chat_id"] == "777" and "Live trip page" in m["text"] for m in sent)
    db.expire_all()
    n = db.scalars(select(Notification).where(Notification.trip_id == t["id"], Notification.recipient_type == "emergency_contact")).one()
    assert n.status == "sent"
