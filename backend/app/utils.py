"""Small shared helpers (time handling is always UTC)."""
from __future__ import annotations

import math
import secrets
from datetime import datetime, timezone


def utcnow() -> datetime:
    """Naive UTC datetime — the only representation stored in the database."""
    return datetime.now(timezone.utc).replace(tzinfo=None)


def to_utc_naive(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    if dt.tzinfo is not None:
        dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
    return dt


def iso_utc(dt: datetime | None) -> str | None:
    if dt is None:
        return None
    return to_utc_naive(dt).replace(tzinfo=timezone.utc).isoformat().replace("+00:00", "Z")


def new_token(nbytes: int = 16) -> str:
    return secrets.token_urlsafe(nbytes)


def haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371.0088
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def mask_phone(phone: str | None) -> str | None:
    if not phone:
        return None
    digits = phone.strip()
    if len(digits) <= 4:
        return "****"
    return digits[:4] + "*" * (len(digits) - 6) + digits[-2:]
