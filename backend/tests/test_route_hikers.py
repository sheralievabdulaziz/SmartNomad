"""Live map: hikers on the same route see each other (GET /api/routes/{id}/active-hikers)."""
from tests.conftest import make_trip, register


def _hdr(data):
    return {"Authorization": f"Bearer {data['access_token']}"}


def _ping(client, headers, trip_id, lat, lon):
    r = client.post(f"/api/trips/{trip_id}/location", headers=headers, json={"lat": lat, "lon": lon, "altitude_m": 2100})
    assert r.status_code == 200, r.text


def test_first_hiker_sees_people_who_joined_later(client):
    first = register(client, phone="+996700100001", name="Aibek First")
    h1 = _hdr(first)
    t1 = make_trip(client, h1)
    _ping(client, h1, t1["id"], 42.5601, 74.4855)
    r = client.get("/api/routes/1/active-hikers", headers=h1)
    assert r.status_code == 200 and r.json()["participant"] is True and r.json()["hikers"] == []

    # Two people join the same route later (no "share with nearby" opt-in), one on another route.
    later = register(client, phone="+996700100002", name="Aida Later")
    t2 = make_trip(client, _hdr(later))
    _ping(client, _hdr(later), t2["id"], 42.551234, 74.491234)
    sos = register(client, phone="+996700100003", name="Bakyt Sos")
    t3 = make_trip(client, _hdr(sos))
    _ping(client, _hdr(sos), t3["id"], 42.545, 74.5)
    client.post(f"/api/trips/{t3['id']}/sos", headers=_hdr(sos), json={"location": {"lat": 42.545, "lon": 74.5}})
    other_route = register(client, phone="+996700100004", name="Other Route")
    t4 = make_trip(client, _hdr(other_route), route_id=2)
    _ping(client, _hdr(other_route), t4["id"], 42.0, 75.0)

    j = client.get("/api/routes/1/active-hikers", headers=h1).json()
    by_id = {h["trip_id"]: h for h in j["hikers"]}
    assert set(by_id) == {t2["id"], t3["id"]}  # never yourself, never another route
    assert j["hikers"][0]["trip_id"] == t3["id"] and by_id[t3["id"]]["status"] == "sos"  # SOS first
    h = by_id[t2["id"]]
    assert h["name"] == "Aida" and h["status"] == "active" and h["lat"] == 42.55123 and h["lon"] == 74.49123
    assert h["last_ping_at"] and h["seconds_since_ping"] >= 0 and h["altitude_m"] == 2100
    assert "phone" not in h
    assert j["poll_seconds"] == 5

    # The later hiker sees the first one too (mutual), and the alias endpoint works.
    j2 = client.get("/api/trips/active", headers=_hdr(later), params={"route_id": 1}).json()
    assert {h["trip_id"] for h in j2["hikers"]} == {t1["id"], t3["id"]}
    # Explicit exclusion and finished trips
    client.post(f"/api/trips/{t2['id']}/return", headers=_hdr(later))
    j = client.get("/api/routes/1/active-hikers", headers=h1, params={"exclude_trip_id": t3["id"]}).json()
    assert j["hikers"] == []


def test_non_participant_sees_only_opt_in_hikers_rounded(client):
    viewer = register(client, phone="+996700200001", name="Viewer")
    hidden = register(client, phone="+996700200002", name="Hidden")
    th = make_trip(client, _hdr(hidden))
    _ping(client, _hdr(hidden), th["id"], 42.5601, 74.4855)
    shared = register(client, phone="+996700200003", name="Shared")
    ts = make_trip(client, _hdr(shared), share_location_nearby=True)
    _ping(client, _hdr(shared), ts["id"], 42.551234, 74.491234)
    j = client.get("/api/routes/1/active-hikers", headers=_hdr(viewer)).json()
    assert j["participant"] is False
    assert [h["trip_id"] for h in j["hikers"]] == [ts["id"]] and j["hikers"][0]["lat"] == 42.551
    assert client.get("/api/routes/1/active-hikers").status_code == 401
    assert client.get("/api/routes/999/active-hikers", headers=_hdr(viewer)).status_code == 404


def test_same_device_is_not_shown_twice(client):
    a = register(client, phone="+996700300001", name="Me Phone", device_id="dev-samedevice0001")
    ta = make_trip(client, _hdr(a))
    _ping(client, _hdr(a), ta["id"], 42.56, 74.48)
    # The same phone signed in again without a number (device-only account) and started a trip.
    r = client.post("/api/auth/login", json={"device_id": "dev-samedevice0001"})
    assert r.status_code == 200
    j = client.get("/api/routes/1/active-hikers", headers=_hdr(r.json())).json()
    assert j["hikers"] == []
