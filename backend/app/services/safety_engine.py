"""Deterministic escalation engine.

Timeline (all UTC, intervals from .env):
    expected_return_time + OVERDUE_GRACE_MINUTES  -> Level 1: tourist is notified        (status overdue_user)
    ... + LEVEL2_DELAY_MINUTES (30)               -> Level 2: emergency contact Telegram  (status overdue_contact)
    ... + LEVEL3_DELAY_MINUTES (30)               -> Level 3: rescue dashboard + channel  (status alert_rescue)

Demo trips run on accelerated time: real elapsed time is multiplied by DEMO_TIME_SCALE.
Alerts are never duplicated (one open alert per trip/level/type) and are resolved on return/extend.
"""
from __future__ import annotations

import logging
import threading
from datetime import datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import Alert, AlertStatus, AlertType, Trip, TripStatus
from app.services import checkpoints, messages, notifications
from app.utils import utcnow

log = logging.getLogger("safetrek.safety")
_lock = threading.Lock()

LEVEL_STATUS = {1: TripStatus.OVERDUE_USER, 2: TripStatus.OVERDUE_CONTACT, 3: TripStatus.ALERT_RESCUE}
STATUS_LEVEL = {v: k for k, v in LEVEL_STATUS.items()}


def time_scale(trip: Trip) -> float:
    s = get_settings()
    return max(1.0, s.demo_time_scale) if trip.is_demo else 1.0


def level_thresholds() -> tuple[float, float, float]:
    """Overdue minutes (simulated) at which levels 1, 2, 3 fire."""
    s = get_settings()
    l1 = float(s.overdue_grace_minutes)
    l2 = l1 + s.level2_delay_minutes
    return l1, l2, l2 + s.level3_delay_minutes


def simulated_overdue_minutes(trip: Trip, now: datetime) -> float:
    return (now - trip.expected_return_time).total_seconds() / 60.0 * time_scale(trip)


def due_level(trip: Trip, now: datetime) -> int:
    m = simulated_overdue_minutes(trip, now)
    lvl = 0
    for i, threshold in enumerate(level_thresholds(), start=1):
        if m >= threshold:
            lvl = i
    return lvl


def escalation_schedule(trip: Trip) -> dict[str, datetime]:
    """Real UTC instants at which each level fires for this trip."""
    k = time_scale(trip)
    return {
        f"level{i}_at": trip.expected_return_time + timedelta(minutes=t / k)
        for i, t in enumerate(level_thresholds(), start=1)
    }


def current_level(trip: Trip) -> int:
    open_levels = [a.level for a in trip.alerts if a.status != AlertStatus.RESOLVED]
    return max(open_levels, default=0)


def _has_open_alert(db: Session, trip: Trip, level: int, type_: str) -> bool:
    return (
        db.scalar(
            select(Alert.id).where(
                Alert.trip_id == trip.id, Alert.level == level, Alert.type == type_,
                Alert.status != AlertStatus.RESOLVED,
            )
        )
        is not None
    )


def maps_url(lat: float, lon: float) -> str:
    return f"https://maps.google.com/?q={lat:.6f},{lon:.6f}"


def public_trip_url(trip: Trip) -> str:
    return f"{get_settings().public_base_url.rstrip('/')}/trip/{trip.share_token}"


def _ctx(trip: Trip) -> dict:
    s = get_settings()
    loc = trip.last_known_location or {}
    if loc.get("lat") is not None:
        coords = f"{loc['lat']:.5f}, {loc['lon']:.5f}"
        maps = maps_url(loc["lat"], loc["lon"])
        loc_time = (trip.last_location_at.strftime("%Y-%m-%d %H:%M UTC") if trip.last_location_at else "?")
    else:
        sp = trip.route.start_point
        coords = f"{sp['lat']:.5f}, {sp['lon']:.5f} (trailhead — no GPS fix received)"
        maps = maps_url(sp["lat"], sp["lon"])
        loc_time = "no GPS"
    lang = trip.user.language
    return {
        "name": trip.user.name,
        "contact": trip.user.emergency_contact_name or "",
        "route": trip.route.name.get(lang) or trip.route.name["en"],
        "expected": trip.expected_return_time.strftime("%Y-%m-%d %H:%M"),
        "coords": coords,
        "maps": maps,
        "loc_time": loc_time,
        "link": public_trip_url(trip),
        "dashboard": f"{s.public_base_url.rstrip('/')}/rescue",
        "group": trip.group_size,
        "minutes": s.level2_delay_minutes,
    }


def _new_alert(db: Session, trip: Trip, level: int, type_: str, now: datetime, message: str) -> Alert:
    loc = trip.last_known_location or {}
    alert = Alert(
        trip_id=trip.id, level=level, type=type_, status=AlertStatus.OPEN, message=message,
        lat=loc.get("lat"), lon=loc.get("lon"), location_at=trip.last_location_at, created_at=now,
    )
    db.add(alert)
    db.flush()
    return alert


def escalate(db: Session, trip: Trip, level: int, now: datetime | None = None) -> Alert | None:
    """Fire exactly one escalation level for a trip (idempotent)."""
    now = now or utcnow()
    if trip.status not in TripStatus.IN_PROGRESS:
        return None
    if _has_open_alert(db, trip, level, AlertType.OVERDUE):
        return None
    ctx = _ctx(trip)
    lang = trip.user.language
    if level == 1:
        text = messages.render("level1", lang, **ctx)
        alert = _new_alert(db, trip, 1, AlertType.OVERDUE, now, text)
        notifications.notify_tourist(db, trip, text, 1, alert)
    elif level == 2:
        text = messages.render("level2", lang, with_disclaimer=True, **ctx)
        alert = _new_alert(db, trip, 2, AlertType.OVERDUE, now, text)
        notifications.notify_contact(db, trip, text, 2, alert)
        notifications.notify_trip_contact(db, trip, text, 2, alert)
        notifications.notify_tourist(db, trip, messages.render("level2_tourist", lang, **ctx), 2, alert)
    elif level == 3:
        text = messages.render("level3", lang, with_disclaimer=True, **ctx)
        alert = _new_alert(db, trip, 3, AlertType.OVERDUE, now, text)
        notifications.notify_rescue_channel(db, trip, text, 3, alert)
        notifications.notify_trip_contact(db, trip, text, 3, alert)
    else:
        raise ValueError(f"invalid level {level}")
    # never downgrade (an SOS may already have put the trip at alert_rescue)
    if STATUS_LEVEL.get(trip.status, 0) < level:
        trip.status = LEVEL_STATUS[level]
    log.info("trip %s escalated to level %s%s", trip.id, level, " [demo]" if trip.is_demo else "")
    return alert


def run_safety_check(db: Session, now: datetime | None = None, demo_only: bool = False) -> list[dict]:
    """Scan in-progress trips and fire every level that is due. Safe to call concurrently."""
    now = now or utcnow()
    events: list[dict] = []
    with _lock:
        q = select(Trip).where(Trip.status.in_(TripStatus.IN_PROGRESS))
        if demo_only:
            q = q.where(Trip.is_demo.is_(True))
        for trip in db.scalars(q).all():
            for alert in checkpoints.check_missed(db, trip, now):
                events.append({"trip_id": trip.id, "level": alert.level, "alert_id": alert.id,
                               "is_demo": trip.is_demo, "type": AlertType.CHECKPOINT})
            target = due_level(trip, now)
            for level in range(1, target + 1):  # fire missing levels in order, never skip one
                alert = escalate(db, trip, level, now)
                if alert is not None:
                    events.append({"trip_id": trip.id, "level": level, "alert_id": alert.id, "is_demo": trip.is_demo})
        db.commit()
    return events


def resolve_trip_alerts(
    db: Session, trip: Trip, resolution: str, now: datetime | None = None, types: tuple[str, ...] | None = None
) -> int:
    """Close open alerts of a trip (optionally only some types) and tell whoever was already alarmed."""
    now = now or utcnow()
    open_alerts = [
        a for a in trip.alerts if a.status != AlertStatus.RESOLVED and (types is None or a.type in types)
    ]
    if not open_alerts:
        return 0
    max_level = max(a.level for a in open_alerts)
    rescue_was_alerted = max_level >= 3 or any(a.type == AlertType.CHECKPOINT for a in open_alerts)
    for a in open_alerts:
        a.status = AlertStatus.RESOLVED
        a.resolved_at = now
        a.resolution = resolution
    ctx = _ctx(trip)
    lang = trip.user.language
    key = "safe" if resolution == "returned" else "extended"
    ctx["expected"] = trip.expected_return_time.strftime("%Y-%m-%d %H:%M")
    if max_level >= 2:
        notifications.notify_contact(db, trip, messages.render(key, lang, **ctx), None)
        notifications.notify_trip_contact(db, trip, messages.render(key, lang, **ctx), None)
    if rescue_was_alerted:
        notifications.notify_rescue_channel(
            db, trip, messages.render("rescue_resolved", lang, reason=resolution, **ctx), None
        )
    return len(open_alerts)


def trigger_sos(db: Session, trip: Trip, now: datetime | None = None, note: str | None = None) -> Alert:
    """Immediate Level-3 SOS. Repeated SOS presses update the open SOS alert instead of duplicating it."""
    now = now or utcnow()
    existing = db.scalar(
        select(Alert).where(Alert.trip_id == trip.id, Alert.type == AlertType.SOS, Alert.status != AlertStatus.RESOLVED)
    )
    loc = trip.last_known_location or {}
    if existing is not None:
        existing.lat, existing.lon, existing.location_at = loc.get("lat"), loc.get("lon"), trip.last_location_at
        return existing
    ctx = _ctx(trip)
    lang = trip.user.language
    text = messages.render("sos", lang, with_disclaimer=True, **ctx)
    if note:
        text += f"\n\n💬 {note[:500]}"
    alert = _new_alert(db, trip, 3, AlertType.SOS, now, text)
    notifications.notify_contact(db, trip, text, 3, alert)
    notifications.notify_rescue_channel(db, trip, text, 3, alert)
    notifications.notify_trip_contact(db, trip, text, 3, alert)
    notifications.notify_tourist(db, trip, messages.render("sos_tourist", lang), 3, alert)
    trip.status = TripStatus.ALERT_RESCUE
    return alert
