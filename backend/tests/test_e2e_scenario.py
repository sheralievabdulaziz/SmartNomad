"""Full story, as it will be shown at the defence: register -> AI picks a route -> risk -> trip ->
offline queue sync -> tourist is late -> 3 alert levels -> rescuers acknowledge -> tourist returns."""
from datetime import UTC, datetime, timedelta

from app.models import Trip
from app.services.safety_engine import run_safety_check
from tests.conftest import register


def test_full_safety_story(client, db):
    # 1. startup
    assert client.get("/health").json()["status"] == "ok"
    # 2. tourist registers (beginner, just arrived)
    data = register(client, phone="+33612345678", name="Claire Martin", language="en", experience_level="beginner",
                    days_in_kyrgyzstan=1, previous_altitude_experience=False, has_camping_gear=False)
    h = {"Authorization": f"Bearer {data['access_token']}"}
    # 3. AI picks a route for her profile (rule-based fallback, no LLM key)
    rec = client.post("/api/routes/recommend", headers=h, json={"days_available": 1}).json()
    best = rec["recommendations"][0]
    assert best["recommended"] and best["difficulty"] == "easy"
    # 4. risk check for a dangerous wish is explicit
    risky = client.post("/api/risk/assessment", json={"route_id": 4, "experience_level": "beginner",
                                                       "days_in_kyrgyzstan": 1, "use_weather": False}).json()
    assert risky["level"] == "not_recommended"
    # 5. offline package + trip
    pkg = client.get(f"/api/offline/packages/{best['route_id']}").json()
    assert len(pkg["phrasebook"]) >= 20
    trip = client.post("/api/trips", headers=h, json={
        "route_id": best["route_id"], "group_size": 1, "start_now": True, "checkpoints": [],
        "expected_return_time": (datetime.now(UTC) + timedelta(hours=5)).isoformat()}).json()
    client.post(f"/api/trips/{trip['id']}/offline-package", headers=h)
    # 6. no signal -> phone queues points, then syncs twice (retry) — exactly once
    q = {"items": [{"idempotency_key": f"q-{i:04d}-claire", "type": "location", "trip_id": trip["id"],
                    "payload": {"lat": 42.56 - i * 0.003, "lon": 74.48 + i * 0.003, "altitude_m": 2200 + i * 80}}
                   for i in range(5)]}
    assert client.post("/api/sync", headers=h, json=q).json()["applied"] == 5
    assert client.post("/api/sync", headers=h, json=q).json()["duplicates"] == 5
    # 7. she is late: scheduler escalates 1 -> 2 -> 3
    db.expire_all()
    exp = db.get(Trip, trip["id"]).expected_return_time
    for minutes, level in ((1, 1), (31, 2), (61, 3)):
        ev = run_safety_check(db, now=exp + timedelta(minutes=minutes))
        assert [e["level"] for e in ev] == [level]
    # 8. family sees the public page without private data
    pub = client.get(f"/api/public/trips/{trip['share_token']}").json()
    assert pub["status"] == "alert_rescue" and pub["tourist_name"] == "Claire" and "+336" not in str(pub)
    # 9. rescuers log in, see the alert with medical info, acknowledge and fly to her last position
    client.post("/rescue/login", data={"password": "test-rescue-pw", "name": "KG Rescue Volunteer"})
    ov = client.get("/api/rescue/overview").json()
    alert = next(a for a in ov["alerts"] if a["trip_id"] == trip["id"] and a["level"] == 3)
    ack = client.post(f"/api/rescue/alerts/{alert['id']}/acknowledge", json={}).json()
    assert ack["alert"]["acknowledged_by"] == "KG Rescue Volunteer"
    assert abs(ack["fly_to"]["lat"] - (42.56 - 4 * 0.003)) < 1e-9
    # 10. she walks out: everything is cancelled, contact + rescue channel are told
    done = client.post(f"/api/trips/{trip['id']}/return", headers=h).json()
    assert done["status"] == "returned" and done["current_alert_level"] == 0
    assert client.get("/api/rescue/overview").json()["stats"]["level3"] == 0
