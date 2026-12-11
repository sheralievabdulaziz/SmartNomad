def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["routes_seeded"] == 12
    assert body["telegram_mode"] == "DEMO MODE"
    assert body["ai_engine"] == "rule_based"


def test_register_login_me(client):
    from tests.conftest import register

    data = register(client, phone="+996 700 111 222")
    assert data["user"]["phone"] == "+996700111222"
    assert data["user"]["pledge_accepted_at"].endswith("Z")
    # passwordless upsert: registering the same phone again updates the account instead of a 409
    r = client.post("/api/auth/register", json={"name": "Aibek Updated", "phone": "+996700111222"})
    assert r.status_code == 200 and r.json()["user"]["id"] == data["user"]["id"]
    assert r.json()["user"]["name"] == "Aibek Updated"
    assert r.json()["user"]["medical_info"] == "Allergic to penicillin"  # fields not sent are kept
    # login needs no (correct) password
    r = client.post("/api/auth/login", json={"phone": "+996700111222", "password": "wrong!"})
    assert r.status_code == 200
    token = r.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200 and me.json()["name"] == "Aibek Updated"
    assert client.get("/api/auth/me").status_code == 401
    assert client.get("/api/auth/me", headers={"Authorization": "Bearer junk"}).status_code == 401
    upd = client.patch("/api/auth/me", json={"language": "ky"}, headers={"Authorization": f"Bearer {token}"})
    assert upd.json()["language"] == "ky"


def test_routes_list_and_detail(client):
    r = client.get("/api/routes")
    assert r.status_code == 200
    routes = r.json()
    assert len(routes) == 12
    assert [x["difficulty"] for x in routes] == ["easy"] * 4 + ["medium"] * 5 + ["hard"] * 3
    assert len({x["slug"] for x in routes}) == 12
    for route in routes:
        assert set(route["name"]) == {"ky", "ru", "en"}
        assert route["disclaimer"] == "DEMO ROUTE — NOT FOR REAL NAVIGATION"
    assert all(3800 <= x["max_altitude_m"] <= 4000 for x in routes if x["difficulty"] == "hard")
    hard = next(x for x in routes if x["slug"] == "ala-kul-pass-altyn-arashan")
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
    assert len(easy) == 4 and all(x["max_altitude_m"] <= 2800 for x in easy)


def test_passwordless_device_upsert(client):
    first = client.post("/api/auth/register", json={"name": "Aida", "device_id": "dev-1234567890ab"})
    assert first.status_code == 201 and first.json()["user"]["phone"] == ""
    again = client.post("/api/auth/register", json={"name": "Aida K", "device_id": "dev-1234567890ab",
                                                    "phone": "+996 555 000 111"})
    assert again.status_code == 200
    user = again.json()["user"]
    assert user["id"] == first.json()["user"]["id"] and user["phone"] == "+996555000111" and user["name"] == "Aida K"
    # login by device or phone finds the same account; an unknown phone creates one
    assert client.post("/api/auth/login", json={"device_id": "dev-1234567890ab"}).json()["user"]["id"] == user["id"]
    assert client.post("/api/auth/login", json={"phone": "+996555000111"}).json()["user"]["id"] == user["id"]
    new = client.post("/api/auth/login", json={"phone": "+996700999888", "name": "Bek"})
    assert new.status_code == 200 and new.json()["user"]["name"] == "Bek" and new.json()["user"]["id"] != user["id"]
    assert client.post("/api/auth/login", json={}).status_code == 422
    assert client.post("/api/auth/register", json={"name": "x"}).status_code == 422
