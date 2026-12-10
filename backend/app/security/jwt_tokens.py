from __future__ import annotations

from datetime import UTC, datetime, timedelta

import jwt

from app.config import get_settings


def create_access_token(user_id: int) -> tuple[str, int]:
    s = get_settings()
    expires_in = s.jwt_expire_minutes * 60
    now = datetime.now(UTC)
    payload = {"sub": str(user_id), "iat": now, "exp": now + timedelta(seconds=expires_in), "typ": "access"}
    return jwt.encode(payload, s.effective_jwt_secret, algorithm=s.jwt_algorithm), expires_in


def decode_access_token(token: str) -> int | None:
    s = get_settings()
    try:
        payload = jwt.decode(token, s.effective_jwt_secret, algorithms=[s.jwt_algorithm])
        if payload.get("typ") != "access":
            return None
        return int(payload["sub"])
    except (jwt.PyJWTError, KeyError, ValueError):
        return None
