"""Offline SOS over SMS: parse the text the app sends from the SIM card when there is no internet.

Format produced by the app (any language, order-tolerant):
    SOS! Aibek (Ala-Archa). Координаты: 42.56123, 74.48211 (https://maps.google.com/?q=42.56123,74.48211).
    Батарея: 37%. Trip: AbCdEf123_-xyz
"""
from __future__ import annotations

import re
from dataclasses import dataclass

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Notification, NotificationStatus, Trip, TripStatus
from app.schemas.trip import LocationIn
from app.services import messages, telegram
from app.services import trips as trip_service
from app.utils import utcnow

TOKEN_RE = re.compile(r"\bTrip\s*[:#]\s*([A-Za-z0-9_-]{6,64})", re.IGNORECASE)
COORD_RE = re.compile(r"(?<![\d.])(-?\d{1,2}\.\d{3,})\s*[,;]\s*(-?\d{1,3}\.\d{3,})(?![\d.])")
BATTERY_RE = re.compile(r"(?:Батарея|Battery|Заряд|Батарейка)\s*[:=]?\s*(\d{1,3})\s*%", re.IGNORECASE)


@dataclass
class ParsedSms:
    token: str | None
    lat: float | None
    lon: float | None
    battery_pct: int | None
    is_sos: bool


def parse(text: str) -> ParsedSms:
    token = (m.group(1) if (m := TOKEN_RE.search(text)) else None)
    lat = lon = None
    for m in COORD_RE.finditer(text):
        la, lo = float(m.group(1)), float(m.group(2))
        if -90 <= la <= 90 and -180 <= lo <= 180 and not (la == 0 and lo == 0):
            lat, lon = la, lo
            break
    battery = None
    if (m := BATTERY_RE.search(text)) is not None:
        battery = max(0, min(100, int(m.group(1))))
    return ParsedSms(token, lat, lon, battery, bool(re.search(r"\bSOS\b", text, re.IGNORECASE)))


def handle_incoming(db: Session, sender: str | None, text: str) -> dict:
    p = parse(text)
    trip = db.scalar(select(Trip).where(Trip.share_token == p.token)) if p.token else None
    if trip is None:
        # Unknown trip (e.g. registered offline and never synced): still forward it to rescuers.
        coords = f"{p.lat:.6f}, {p.lon:.6f}" if p.lat is not None else "no coordinates"
        maps = f"https://maps.google.com/?q={p.lat:.6f},{p.lon:.6f}" if p.lat is not None else "-"
        msg = messages.render("sms_unmatched", "ru", with_disclaimer=True, sender=sender or "?", coords=coords,
                              maps=maps, text=text[:500])
        from app.config import get_settings

        chat = get_settings().telegram_rescue_chat_id or None
        status, error = telegram.send_message(chat, msg)
        db.add(Notification(channel="telegram", recipient_type="rescue_channel", recipient=chat or "rescue (not set)",
                            message=msg, status=status, error=error,
                            sent_at=utcnow() if status == NotificationStatus.SENT else None))
        db.commit()
        return {"ok": True, "matched": False, "token": p.token, "lat": p.lat, "lon": p.lon,
                "forwarded_to_rescue": status in (NotificationStatus.SENT, NotificationStatus.DEMO_LOGGED)}
    loc = None
    if p.lat is not None:
        loc = LocationIn(lat=p.lat, lon=p.lon, battery_pct=p.battery_pct, source="manual")
    note = f"SMS SOS via SIM card from {sender or 'unknown number'}"
    if trip.status in TripStatus.TERMINAL:
        # Finished trips cannot raise a new SOS; keep the position for the record.
        if loc is not None:
            trip_service.add_location(db, trip, loc, source="sms")
        db.commit()
        return {"ok": True, "matched": True, "trip_id": trip.id, "sos": False, "trip_status": trip.status}
    if loc is not None:
        trip_service.add_location(db, trip, loc, source="sms")
    alert = trip_service.sos(db, trip, None, note)
    db.commit()
    return {"ok": True, "matched": True, "trip_id": trip.id, "sos": True, "alert_id": alert.id,
            "trip_status": trip.status, "lat": p.lat, "lon": p.lon, "battery_pct": p.battery_pct}
