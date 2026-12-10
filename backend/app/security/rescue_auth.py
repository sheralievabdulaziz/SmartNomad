"""Rescue dashboard authentication: shared password from RESCUE_PASSWORD -> signed session cookie."""
from __future__ import annotations

import hmac

from fastapi import HTTPException, Request, status
from itsdangerous import BadSignature, SignatureExpired, URLSafeTimedSerializer

from app.config import get_settings

COOKIE_NAME = "rescue_session"


def _serializer() -> URLSafeTimedSerializer:
    s = get_settings()
    # Bind the session to the current password: changing RESCUE_PASSWORD logs everyone out.
    return URLSafeTimedSerializer(
        s.effective_jwt_secret + "|" + (s.effective_rescue_password or ""), salt="rescue-dashboard"
    )


def check_password(password: str | None) -> bool:
    expected = get_settings().effective_rescue_password
    if not expected or not password:
        return False  # empty passwords never grant access
    return hmac.compare_digest(password.encode(), expected.encode())


def make_session(rescuer_name: str) -> str:
    return _serializer().dumps({"name": rescuer_name[:120] or "rescuer"})


def read_session(token: str | None) -> dict | None:
    if not token or not get_settings().effective_rescue_password:
        return None
    try:
        return _serializer().loads(token, max_age=get_settings().rescue_session_hours * 3600)
    except (BadSignature, SignatureExpired):
        return None


def current_rescuer(request: Request) -> dict | None:
    sess = read_session(request.cookies.get(COOKIE_NAME))
    if sess:
        return sess
    header_pw = request.headers.get("X-Rescue-Password")
    if header_pw and check_password(header_pw):
        return {"name": request.headers.get("X-Rescuer-Name", "api-client")}
    return None


def require_rescuer(request: Request) -> dict:
    who = current_rescuer(request)
    if who is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Rescue dashboard login required")
    return who
