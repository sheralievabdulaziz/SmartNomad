def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["routes_seeded"] == 4
    assert body["telegram_mode"] == "DEMO MODE"
    assert body["ai_engine"] == "rule_based"


def test_register_login_me(client):
    from tests.conftest import register

    data = register(client, phone="+996 700 111 222")
    assert data["user"]["phone"] == "+996700111222"
    assert data["user"]["pledge_accepted_at"].endswith("Z")
    r = client.post("/api/auth/register", json={"name": "x", "phone": "+996700111222", "password": "secret123"})
    assert r.status_code == 409
    r = client.post("/api/auth/login", json={"phone": "+996700111222", "password": "wrong!"})
    assert r.status_code == 401
    r = client.post("/api/auth/login", json={"phone": "+996700111222", "password": "secret123"})
    assert r.status_code == 200
    token = r.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200 and me.json()["name"] == "Aibek Test"
    assert client.get("/api/auth/me").status_code == 401
    assert client.get("/api/auth/me", headers={"Authorization": "Bearer junk"}).status_code == 401
    upd = client.patch("/api/auth/me", json={"language": "ky"}, headers={"Authorization": f"Bearer {token}"})
    assert upd.json()["language"] == "ky"


def test_routes_list_and_detail(client):
    r = client.get("/api/routes")
    assert r.status_code == 200
    routes = r.json()
    assert len(routes) == 4
    assert [x["difficulty"] for x in routes] == ["easy", "medium", "medium", "hard"]
    for route in routes:
        assert set(route["name"]) == {"ky", "ru", "en"}
        assert route["disclaimer"] == "DEMO ROUTE — NOT FOR REAL NAVIGATION"
    hard = routes[-1]
    assert 3800 <= hard["max_altitude_m"] <= 4000
    d = client.get(f"/api/routes/{hard['id']}").json()
    assert d["geojson"]["type"] == "FeatureCollection"
    kinds = {f["properties"]["kind"] for f in d["geojson"]["features"]}
    assert {"route", "waypoint", "no_signal"} <= kinds
    assert len(d["elevation_profile"]) > 10
    types = {w["type"] for w in d["waypoints"]}
    assert {"water", "camp", "danger"} <= types
    assert d["no_signal_zones"]
    assert client.get(f"/api/routes/{d['slug']}").json()["id"] == d["id"]
    assert client.get("/api/routes/999").status_code == 404
    easy = client.get("/api/routes", params={"difficulty": "easy"}).json()
    assert len(easy) == 1 and 2600 <= easy[0]["max_altitude_m"] <= 2800
