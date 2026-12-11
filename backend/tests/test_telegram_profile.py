from sqlalchemy import select

from tests.conftest import register


def _start(client, chat_id, code, username=None):
    sender = {"language_code": "ru", **({"username": username} if username else {})}
    return client.post("/api/telegram/webhook", json={"message": {
        "chat": {"id": chat_id}, "from": sender, "text": f"/start {code}"}}).json()


def test_me_reports_live_telegram_links_and_upsert_keeps_them(client, db):
    from app.models import User

    data = register(client, phone="+996 700 123 456", device_id="dev-aaaaaaaaaaaaaaaa")
    headers = {"Authorization": f"Bearer {data['access_token']}"}
    me = client.get("/api/auth/me", headers=headers).json()
    assert me["user_telegram_connected"] is False and me["contact_telegram_connected"] is False

    user = db.scalar(select(User).where(User.id == data["user"]["id"]))
    assert _start(client, 111, user.self_link_code, "aibek_trek")["role"] == "tourist"
    assert _start(client, 222, user.contact_link_code, "mama_aibek")["role"] == "emergency_contact"

    me = client.get("/api/auth/me", headers=headers).json()
    assert me["user_telegram_connected"] is True and me["telegram_username"] == "aibek_trek"
    assert me["telegram_chat_id"] == "111"
    assert me["contact_telegram_connected"] is True and me["emergency_telegram_username"] == "mama_aibek"
    assert me["emergency_telegram_chat_id"] == "222"
    assert me["telegram_linked"] is True and me["emergency_contact_telegram_linked"] is True  # old names

    # Passwordless re-sync (upsert) from the app must not wipe the links.
    r = client.post("/api/auth/register", json={"name": "Aibek 2", "phone": "+996700123456",
                                                "device_id": "dev-aaaaaaaaaaaaaaaa"})
    assert r.status_code == 200, r.text
    again = r.json()
    assert again["user"]["id"] == data["user"]["id"]
    assert again["user"]["user_telegram_connected"] is True and again["user"]["contact_telegram_connected"] is True
    links = client.get("/api/telegram/link", headers=headers).json()
    assert links["self_linked"] and links["contact_linked"] and links["contact_username"] == "mama_aibek"


def test_phone_in_old_format_finds_the_linked_account(client, db):
    from app.models import User

    old = User(name="Old", phone="996555777888", password_hash="x", telegram_chat_id="333")
    db.add(old)
    db.commit()
    r = client.post("/api/auth/register", json={"name": "New", "phone": "+996 555 777 888"})
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["user"]["id"] == old.id and data["user"]["user_telegram_connected"] is True
