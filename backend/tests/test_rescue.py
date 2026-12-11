from tests.conftest import make_trip

BANNER = "DEMO RESCUE DASHBOARD — NOT CONNECTED TO OFFICIAL EMERGENCY SERVICES"


def login(client, pw="test-rescue-pw"):
    return client.post("/rescue/login", data={"password": pw, "name": "Team Alpha"}, follow_redirects=False)


def test_rescue_requires_password(client):
    r = client.get("/rescue", follow_redirects=False)
    assert r.status_code == 303 and r.headers["location"] == "/rescue/login"
    page = client.get("/rescue/login")
    assert BANNER in page.text
    assert client.get("/api/rescue/overview").status_code == 401
    bad = login(client, "wrong")
    assert bad.status_code == 401 and "Invalid password" in bad.text
    ok = login(client)
    assert ok.status_code == 303 and "rescue_session" in ok.cookies
    dash = client.get("/rescue")
    assert dash.status_code == 200
    assert BANNER in dash.text
    for needle in ("maplibre-gl", "pitch: 60", "Acknowledge", "stat-active", "stat-overdue", "stat-sos", "Team Alpha",
                   'data-tab="trips"', 'data-tab="alerts"', 'data-tab="demo"', 'id="demo-badge"', "summary-btn",
                   "/weather"):
        assert needle in dash.text
    js = client.get("/static/js/map3d.js").text
    for needle in ("World_Imagery", "elevation-tiles-prod/terrarium", "terrarium", "tile.opentopomap.org",
                   "exaggeration: 1.0", "Imagery © Esri, Maxar, Earthstar Geographics", "Terrain: Mapzen / AWS Open Data",
                   "maxPitch: 80", "Rotate 360", "Toggle 2D / 3D", "Reset compass", "toggleBasemap"):
        assert needle in js, needle
    assert "API KEY" not in js and "voyager_only_labels" not in js and "bg-red-700" not in dash.text
    out = client.post("/rescue/logout", follow_redirects=False)
    assert out.status_code == 303


def test_rescue_api_header_auth(client):
    assert client.get("/api/rescue/overview", headers={"X-Rescue-Password": "nope"}).status_code == 401
    r = client.get("/api/rescue/overview", headers={"X-Rescue-Password": "test-rescue-pw"})
    assert r.status_code == 200 and r.json()["banner"] == BANNER


def test_rescue_overview_stats_and_acknowledge(client, auth):
    headers, _ = auth
    normal = make_trip(client, headers)  # green
    client.post(f"/api/trips/{normal['id']}/location", headers=headers, json={"lat": 42.56, "lon": 74.48})
    sim = client.post("/api/demo/simulate-overdue", json={"target_level": 3, "route_id": 3}).json()["trip"]
    sos_trip = make_trip(client, headers, route_id=2)
    client.post(f"/api/trips/{sos_trip['id']}/sos", headers=headers, json={"location": {"lat": 42.42, "lon": 78.59}})
    login(client)
    data = client.get("/api/rescue/overview").json()
    assert data["stats"]["active"] == 1
    assert data["stats"]["overdue"] == 1
    assert data["stats"]["sos"] == 1
    assert data["stats"]["level3"] == 2
    colors = {t["id"]: t["color"] for t in data["trips"]}
    assert colors[normal["id"]] == "green" and colors[sim["id"]] == "red" and colors[sos_trip["id"]] == "red"
    t_sos = next(t for t in data["trips"] if t["id"] == sos_trip["id"])
    # the dashboard (authorised) sees medical info and contact for rescue purposes
    assert t_sos["tourist"]["medical_info"] == "Allergic to penicillin"
    assert t_sos["last_known_location"]["lat"] == 42.42 and t_sos["last_location_at"]
    # demo filter
    no_demo = client.get("/api/rescue/overview", params={"include_demo": False}).json()
    assert all(not t["is_demo"] for t in no_demo["trips"])
    # acknowledge
    alert = next(a for a in data["alerts"] if a["trip_id"] == sos_trip["id"])
    r = client.post(f"/api/rescue/alerts/{alert['id']}/acknowledge", json={})
    assert r.status_code == 200
    body = r.json()
    assert body["alert"]["status"] == "acknowledged" and body["alert"]["acknowledged_by"] == "Team Alpha"
    assert body["fly_to"] == {"lat": 42.42, "lon": 78.59}
    again = client.post(f"/api/rescue/alerts/{alert['id']}/acknowledge", json={}).json()
    assert again["alert"]["acknowledged_at"] == body["alert"]["acknowledged_at"]
    assert client.get("/api/rescue/overview").json()["stats"]["unacknowledged"] == 1
    assert client.post("/api/rescue/alerts/9999/acknowledge", json={}).status_code == 404
    routes = client.get("/api/rescue/routes").json()
    assert len(routes) == 12 and all(len(r["line"]) > 5 for r in routes)
    detail = client.get(f"/api/rescue/trips/{sim['id']}").json()
    assert len(detail["all_alerts"]) == 3


def test_empty_or_missing_password_never_grants_access(client, monkeypatch):
    from app.config import get_settings

    s = get_settings()
    assert client.post("/rescue/login", data={"password": ""}).status_code in (401, 422)
    monkeypatch.setattr(s, "rescue_password", "")
    monkeypatch.setattr(s, "environment", "production")
    assert s.effective_rescue_password is None
    assert login(client, "").status_code in (401, 422)
    assert login(client, "rescue-demo").status_code == 401
    assert client.get("/api/rescue/overview", headers={"X-Rescue-Password": ""}).status_code == 401
    monkeypatch.setattr(s, "jwt_secret", "")
    assert s.effective_jwt_secret not in ("", "dev-only-insecure-secret-change-me-in-production")
