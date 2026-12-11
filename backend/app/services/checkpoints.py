"""Signal Checkpoints — intermediate geofence gates.

A route knows places with mobile signal (Point B) that a tourist passes some time after the start
(Point A). Each trip gets its own copy of these gates. When a location fix arrives inside a gate the
checkpoint is ``passed``. When the expected time of a gate *with signal* (+ grace) passes without any fix
inside it, the checkpoint is ``missed`` and an early "segment overdue" alert (A -> B) fires — hours before
the final return time would trigger the normal Level 1-3 escalation.
"""
from __future__ import annotations

from datetime import datetime, timedelta

from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import Alert, AlertStatus, AlertType, Route, Trip, TripStatus
from app.utils import haversine_km, iso_utc

DEFAULT_RADIUS_M = 300.0
PENDING, PASSED, MISSED, LATE = "pending", "passed", "missed", "passed_late"


def _name(value, lang: str = "en") -> str:
    if isinstance(value, dict):
        return str(value.get(lang) or value.get("en") or next(iter(value.values()), "Checkpoint"))
    return str(value or "Checkpoint")


def init_for_trip(route: Route, custom: list | None, start: datetime, expected_return: datetime) -> list[dict]:
    """Build the trip's checkpoint list. ``custom`` (from the app) wins over the route defaults.

    Route defaults are calibrated for the route's maximum duration; a group that plans more time gets
    proportionally later gates (fewer false alarms for slow groups)."""
    if custom is not None:
        src = [c.model_dump() if hasattr(c, "model_dump") else dict(c) for c in custom]
        factor = 1.0
    else:
        src = [dict(c) for c in (route.checkpoints or [])]
        planned_min = max(1.0, (expected_return - start).total_seconds() / 60)
        route_min = max(1.0, route.duration_hours_max * 60)
        factor = max(1.0, planned_min / route_min)
    out = []
    for i, c in enumerate(src):
        out.append({
            "id": str(c.get("id") or f"cp{i + 1}"),
            "name": c.get("name") or f"Checkpoint {i + 1}",
            "lat": float(c["lat"]),
            "lon": float(c["lon"]),
            "radius_m": float(c.get("radius_m") or DEFAULT_RADIUS_M),
            "expected_minutes_from_start": max(1, round(int(c["expected_minutes_from_start"]) * factor)),
            "has_signal": bool(c.get("has_signal", True)),
            "status": PENDING,
            "passed_at": None,
            "missed_at": None,
            "alert_id": None,
        })
    out.sort(key=lambda c: c["expected_minutes_from_start"])
    return out


def _start(trip: Trip) -> datetime:
    return trip.actual_start_time or trip.start_time


def expected_at(trip: Trip, cp: dict) -> datetime:
    from app.services.safety_engine import time_scale

    return _start(trip) + timedelta(minutes=cp["expected_minutes_from_start"] / time_scale(trip))


def deadline(trip: Trip, cp: dict) -> datetime:
    from app.services.safety_engine import time_scale

    return expected_at(trip, cp) + timedelta(minutes=get_settings().checkpoint_grace_minutes / time_scale(trip))


def public_view(trip: Trip, lang: str | None = None) -> list[dict]:
    """Checkpoints with absolute times, for the app, /rescue and the public page."""
    out = []
    for cp in trip.checkpoints or []:
        d = dict(cp)
        d["expected_at"] = iso_utc(expected_at(trip, cp))
        d["deadline_at"] = iso_utc(deadline(trip, cp))
        if lang:
            d["display_name"] = _name(cp.get("name"), lang)
        out.append(d)
    return out


def on_location(db: Session, trip: Trip, lat: float, lon: float, at: datetime) -> list[dict]:
    """Mark gates reached by this fix. Reaching gate B implies the earlier gates were passed too."""
    cps = [dict(c) for c in (trip.checkpoints or [])]
    if not cps:
        return []
    reached_idx = None
    for i, cp in enumerate(cps):
        if cp["status"] in (PENDING, MISSED) and haversine_km(lat, lon, cp["lat"], cp["lon"]) * 1000 <= cp["radius_m"]:
            reached_idx = i
    if reached_idx is None:
        return []
    changed = []
    for i, cp in enumerate(cps[: reached_idx + 1]):
        if cp["status"] not in (PENDING, MISSED):
            continue
        cp["status"] = LATE if cp["status"] == MISSED else PASSED
        cp["passed_at"] = iso_utc(at)
        changed.append(cp)
        if cp.get("alert_id"):
            alert = db.get(Alert, cp["alert_id"])
            if alert is not None and alert.status != AlertStatus.RESOLVED:
                alert.status, alert.resolved_at, alert.resolution = AlertStatus.RESOLVED, at, "checkpoint_reached"
        cps[i] = cp
    trip.checkpoints = cps  # reassign: JSON columns do not track in-place mutation
    if any(c["status"] == LATE for c in changed):
        from app.services import messages, notifications
        from app.services.safety_engine import _ctx

        ctx = _ctx(trip)
        lang = trip.user.language
        for cp in (c for c in changed if c["status"] == LATE):
            text = messages.render("checkpoint_reached", lang, checkpoint=_name(cp["name"], lang), **ctx)
            notifications.notify_contact(db, trip, text, None)
            notifications.notify_rescue_channel(db, trip, text, None)
            notifications.notify_trip_contact(db, trip, text, None)
    return changed


def check_missed(db: Session, trip: Trip, now: datetime) -> list[Alert]:
    """Fire an early segment-overdue alert for every gate with signal whose deadline has passed."""
    if trip.status not in TripStatus.IN_PROGRESS or trip.actual_start_time is None or not trip.checkpoints:
        return []
    cps = [dict(c) for c in trip.checkpoints]
    fired: list[Alert] = []
    prev_name = None
    for i, cp in enumerate(cps):
        if cp["status"] == PENDING and cp["has_signal"] and now >= deadline(trip, cp):
            fired.append(_fire(db, trip, cp, prev_name, now))
            cps[i] = cp
        prev_name = cp["name"]
    if fired:
        trip.checkpoints = cps
    return fired


def _fire(db: Session, trip: Trip, cp: dict, prev_name, now: datetime) -> Alert:
    from app.services import messages, notifications
    from app.services.safety_engine import _ctx, _new_alert

    ctx = _ctx(trip)
    lang = trip.user.language
    start_label = {"ky": "старт", "ru": "старт", "en": "start"}.get(lang, "start")
    text = messages.render(
        "checkpoint_missed", lang, with_disclaimer=True,
        checkpoint=_name(cp["name"], lang),
        segment=f"{_name(prev_name, lang) if prev_name else start_label} → {_name(cp['name'], lang)}",
        cp_expected=expected_at(trip, cp).strftime("%H:%M"),
        **ctx,
    )
    alert = _new_alert(db, trip, 2, AlertType.CHECKPOINT, now, text)
    cp["status"], cp["missed_at"], cp["alert_id"] = MISSED, iso_utc(now), alert.id
    notifications.notify_tourist(db, trip, messages.render("checkpoint_missed_tourist", lang,
                                                           checkpoint=_name(cp["name"], lang)), 2, alert)
    notifications.notify_contact(db, trip, text, 2, alert)
    notifications.notify_rescue_channel(db, trip, text, 2, alert)
    notifications.notify_trip_contact(db, trip, text, 2, alert)
    return alert
