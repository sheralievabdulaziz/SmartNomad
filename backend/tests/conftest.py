"""Test fixtures: isolated SQLite DB per test, scheduler off, Telegram/LLM/weather offline."""
from __future__ import annotations

import os

# Set TEST_DATABASE_URL (e.g. postgresql://user:pw@localhost/db) to run the suite on PostgreSQL.
TEST_DB = os.environ.get("TEST_DATABASE_URL", "sqlite://")
os.environ.update(
    {
        "DATABASE_URL": TEST_DB,
        "SCHEDULER_ENABLED": "false",
        "TELEGRAM_BOT_TOKEN": "",
        "TELEGRAM_RESCUE_CHAT_ID": "",
        "LLM_API_KEY": "",
        "WEATHER_OFFLINE": "true",
        "RESCUE_PASSWORD": "test-rescue-pw",
        "JWT_SECRET": "test-secret-key-for-pytest-only-0123456789",
        "PUBLIC_BASE_URL": "http://testserver",
    }
)

from datetime import UTC  # noqa: E402

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app.config import get_settings  # noqa: E402

get_settings.cache_clear()


@pytest.fixture()
def client():
    from app.main import app

    if not TEST_DB.startswith("sqlite"):
        # persistent server DB: start every test from an empty schema
        from app import models  # noqa: F401
        from app.database import Base, init_engine

        Base.metadata.drop_all(bind=init_engine(get_settings().sqlalchemy_url))
    with TestClient(app) as c:
        yield c


@pytest.fixture()
def db(client):
    from app.database import SessionLocal

    s = SessionLocal()
    try:
        yield s
    finally:
        s.close()


def register(client, phone="+996700000001", **extra) -> dict:
    body = {
        "name": "Aibek Test",
        "phone": phone,
        "password": "secret123",
        "language": "en",
        "experience_level": "intermediate",
        "fitness_level": "medium",
        "days_in_kyrgyzstan": 5,
        "previous_altitude_experience": True,
        "has_camping_gear": True,
        "emergency_contact_name": "Mom",
        "emergency_contact_phone": "+996555123456",
        "medical_info": "Allergic to penicillin",
        "pledge_accepted": True,
    }
    body.update(extra)
    r = client.post("/api/auth/register", json=body)
    assert r.status_code == 201, r.text
    return r.json()


@pytest.fixture()
def auth(client):
    data = register(client)
    return {"Authorization": f"Bearer {data['access_token']}"}, data["user"]


def make_trip(client, headers, route_id=1, hours=6, start_now=True, **extra) -> dict:
    from datetime import datetime, timedelta

    now = datetime.now(UTC)
    body = {
        "route_id": route_id,
        "group_size": 2,
        "group_members": [{"name": "Friend"}],
        "expected_return_time": (now + timedelta(hours=hours)).isoformat(),
        "start_now": start_now,
        # Signal checkpoints are tested in test_checkpoints_sms_telegram.py; other tests focus on the timer.
        "checkpoints": [],
    }
    body.update(extra)
    r = client.post("/api/trips", json=body, headers=headers)
    assert r.status_code == 201, r.text
    return r.json()
