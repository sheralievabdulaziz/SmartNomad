"""Trip lifecycle: create -> start -> (check-in / location / sos / extend) -> return | cancel."""
from __future__ import annotations

from datetime import datetime, timedelta

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import AlertStatus, AlertType, LocationUpdate, Route, Trip, TripStatus, User
from app.schemas.trip import AlertOut, ExtendIn, LocationIn, TripCreate, TripOut, TripUpdate
from app.services import checkpoints, safety_engine, telegram
from app.utils import haversine_km, iso_utc, utcnow


def trip_out(trip: Trip) -> TripOut:
    out = TripOut.model_validate(trip)
    out.share_url = f"{get_settings().public_base_url.rstrip('/')}/trip/{trip.share_token}"
    out.route_name = trip.route.name
    out.current_alert_level = safety_engine.current_level(trip)
    sched = safety_engine.escalation_schedule(trip)
    out.escalation = {k: iso_utc(v) for k, v in sched.items()}
    out.escalation["time_scale"] = safety_engine.time_scale(trip)
    out.alerts = [AlertOut.model_validate(a) for a in trip.alerts]
    out.emergency_contact_linked = bool(trip.emergency_telegram_chat_id)
    out.telegram_watch_link = telegram.watch_link(trip.share_token)
    out.share_location_nearby = bool(trip.share_location_nearby)
    out.checkpoints = checkpoints.public_view(trip, trip.user.language)
    return out


def get_user_trip(db: Session, user: User, trip_id: int) -> Trip:
    trip = db.get(Trip, trip_id)
    if trip is None or trip.user_id != user.id:
        raise HTTPException(404, "Trip not found")
    return trip


def create_trip(db: Session, user: User, body: TripCreate) -> Trip:
    route = db.get(Route, body.route_id)
    if route is None:
        raise HTTPException(404, "Route not found")
    now = utcnow()
    start = body.start_time or now
    if body.expected_return_time <= start:
        raise HTTPException(422, "expected_return_time must be after start_time")
    if body.expected_return_time - start > timedelta(days=30):
        raise HTTPException(422, "Trips longer than 30 days are not supported")
    members = [m.model_dump() for m in body.group_members]
    trip = Trip(
        user_id=user.id, route_id=route.id, group_size=max(body.group_size, len(members) or 1),
        group_members=members, start_time=start, expected_return_time=body.expected_return_time,
        notes=body.notes, status=TripStatus.DRAFT, is_demo=user.is_demo,
        emergency_telegram_chat_id=body.emergency_telegram_chat_id,
        telegram_username=body.telegram_username,
        share_location_nearby=body.share_location_nearby,
        checkpoints=checkpoints.init_for_trip(route, body.checkpoints, start, body.expected_return_time),
    )
    token = body.client_share_token
    if token and db.scalar(select(Trip.id).where(Trip.share_token == token)) is None:
        trip.share_token = token  # otherwise the server-generated token is used (the app adopts it)
    db.add(trip)
    db.flush()
    if body.start_now:
        start_trip(db, trip, now)
    db.commit()
    db.refresh(trip)
    return trip


def update_trip(db: Session, trip: Trip, body: TripUpdate) -> Trip:
    """Change the trip's emergency Telegram contact / nearby-hikers settings (any status)."""
    sent = body.model_fields_set
    if "emergency_telegram_chat_id" in sent:
        trip.emergency_telegram_chat_id = body.emergency_telegram_chat_id
    if "telegram_username" in sent:
        trip.telegram_username = body.telegram_username
    if "share_location_nearby" in sent and body.share_location_nearby is not None:
        trip.share_location_nearby = body.share_location_nearby
    return trip


def nearby(db: Session, user: User, lat: float, lon: float, radius_km: float, max_age_hours: float = 12,
           now: datetime | None = None) -> list[dict]:
    """Opt-in community safety: other in-progress trips that chose to share their position with nearby
    hikers. Positions are rounded to ~100 m; no phone numbers or full names are returned."""
    now = now or utcnow()
    q = select(Trip).where(
        Trip.status.in_(TripStatus.IN_PROGRESS),
        Trip.share_location_nearby.is_(True),
        Trip.user_id != user.id,
        Trip.last_location_at.is_not(None),
        Trip.last_location_at >= now - timedelta(hours=max_age_hours),
    )
    out = []
    for t in db.scalars(q):
        loc = t.last_known_location or {}
        if loc.get("lat") is None:
            continue
        d = haversine_km(lat, lon, loc["lat"], loc["lon"])
        if d > radius_km:
            continue
        lang = user.language if user.language in ("ky", "ru", "en") else "en"
        out.append({
            "trip_id": t.id,
            "name": (t.user.name or "Hiker").split()[0],
            "telegram_username": t.telegram_username,
            "telegram_url": f"https://t.me/{t.telegram_username}" if t.telegram_username else None,
            "route_name": t.route.name.get(lang) or t.route.name.get("en"),
            "group_size": t.group_size,
            "lat": round(loc["lat"], 3),
            "lon": round(loc["lon"], 3),
            "altitude_m": loc.get("altitude_m"),
            "distance_km": round(d, 2),
            "last_seen_at": iso_utc(t.last_location_at),
            "needs_help": t.status in TripStatus.OVERDUE,
            "is_demo": t.is_demo,
        })
    out.sort(key=lambda x: x["distance_km"])
    return out[:50]


def hiker_status(trip: Trip) -> str:
    """Map label of a hiker: "sos" (open SOS alert), "overdue" (past the return time) or "active"."""
    if any(a.type == AlertType.SOS and a.status != AlertStatus.RESOLVED for a in trip.alerts):
        return "sos"
    return "overdue" if trip.status in TripStatus.OVERDUE else "active"


def route_hikers(db: Session, user: User, route_id: int, exclude_trip_id: int | None = None,
                 max_age_hours: float = 12, now: datetime | None = None) -> dict:
    """Live positions of the other hikers on a route, for the map (polled every few seconds).

    Visibility: a tourist with a trip in progress on this route sees every other participant of the
    route (precise position) — people on the same trail need to see each other. Anyone else sees only
    hikers who opted in to `share_location_nearby` (position rounded to ~100 m). The requester's own
    trips (same account or same device) are never returned, so the map does not show "you" twice."""
    now = now or utcnow()
    in_progress = Trip.status.in_(TripStatus.IN_PROGRESS)
    participant = db.scalar(select(Trip.id).where(Trip.user_id == user.id, Trip.route_id == route_id, in_progress)) is not None
    mine = {user.id}
    if user.device_id:
        mine |= set(db.scalars(select(User.id).where(User.device_id == user.device_id)))
    q = select(Trip).where(
        Trip.route_id == route_id, in_progress, Trip.user_id.not_in(mine),
        Trip.last_location_at.is_not(None), Trip.last_location_at >= now - timedelta(hours=max_age_hours),
    )
    if exclude_trip_id is not None:
        q = q.where(Trip.id != exclude_trip_id)
    if not participant:
        q = q.where(Trip.share_location_nearby.is_(True))
    digits = 5 if participant else 3
    hikers = []
    for t in db.scalars(q.order_by(Trip.last_location_at.desc()).limit(100)):
        loc = t.last_known_location or {}
        if loc.get("lat") is None or loc.get("lon") is None:
            continue
        hikers.append({
            "trip_id": t.id,
            "name": (t.user.name or "Hiker").split()[0][:40],
            "lat": round(loc["lat"], digits),
            "lon": round(loc["lon"], digits),
            "altitude_m": loc.get("altitude_m"),
            "status": hiker_status(t),
            "last_ping_at": iso_utc(t.last_location_at),
            "seconds_since_ping": max(0, int((now - t.last_location_at).total_seconds())),
            "group_size": t.group_size,
            "telegram_username": t.telegram_username,
            "route_id": t.route_id,
            "is_demo": t.is_demo,
        })
    order = {"sos": 0, "overdue": 1, "active": 2}
    hikers.sort(key=lambda h: (order[h["status"]], h["seconds_since_ping"]))
    return {"route_id": route_id, "participant": participant, "count": len(hikers), "hikers": hikers,
            "poll_seconds": 5, "server_time": iso_utc(now)}


def start_trip(db: Session, trip: Trip, now: datetime | None = None) -> Trip:
    now = now or utcnow()
    if trip.status in TripStatus.IN_PROGRESS:
        return trip  # idempotent
    if trip.status != TripStatus.DRAFT:
        raise HTTPException(409, f"Cannot start a trip in status '{trip.status}'")
    if trip.expected_return_time <= now:
        raise HTTPException(422, "expected_return_time is already in the past — extend it before starting")
    trip.status = TripStatus.ACTIVE
    trip.actual_start_time = now
    return trip


def _require_in_progress(trip: Trip) -> None:
    if trip.status not in TripStatus.IN_PROGRESS:
        raise HTTPException(409, f"Trip is not in progress (status '{trip.status}')")


def return_trip(db: Session, trip: Trip, now: datetime | None = None) -> Trip:
    now = now or utcnow()
    if trip.status == TripStatus.RETURNED:
        return trip  # idempotent
    _require_in_progress(trip)
    trip.status = TripStatus.RETURNED
    trip.returned_at = now
    safety_engine.resolve_trip_alerts(db, trip, "returned", now)
    return trip


def cancel_trip(db: Session, trip: Trip, now: datetime | None = None) -> Trip:
    now = now or utcnow()
    if trip.status == TripStatus.CANCELLED:
        return trip
    if trip.status not in (TripStatus.DRAFT, TripStatus.ACTIVE):
        raise HTTPException(409, "Only draft or active (not overdue) trips can be cancelled; use /return instead")
    trip.status = TripStatus.CANCELLED
    safety_engine.resolve_trip_alerts(db, trip, "cancelled", now)
    return trip


def extend_trip(db: Session, trip: Trip, body: ExtendIn, now: datetime | None = None) -> Trip:
    now = now or utcnow()
    if trip.status not in (*TripStatus.IN_PROGRESS, TripStatus.DRAFT):
        raise HTTPException(409, f"Cannot extend a trip in status '{trip.status}'")
    if body.minutes is not None:
        base = max(trip.expected_return_time, now)
        new_time = base + timedelta(minutes=body.minutes)
    else:
        new_time = body.new_expected_return_time
    if new_time <= now:
        raise HTTPException(422, "New expected return time must be in the future")
    trip.expected_return_time = new_time
    if trip.status in TripStatus.OVERDUE:
        # Extending the timer cancels overdue escalation, but never an open SOS.
        safety_engine.resolve_trip_alerts(db, trip, "extended", now, types=("overdue",))
        has_sos = any(a.type == "sos" and a.status != "resolved" for a in trip.alerts)
        trip.status = TripStatus.ALERT_RESCUE if has_sos else TripStatus.ACTIVE
    return trip


def add_location(db: Session, trip: Trip, loc: LocationIn, source: str | None = None, now: datetime | None = None) -> LocationUpdate:
    now = now or utcnow()
    recorded = loc.recorded_at or now
    if recorded > now + timedelta(minutes=5):
        recorded = now  # clock skew protection
    upd = LocationUpdate(
        trip_id=trip.id, lat=loc.lat, lon=loc.lon, altitude_m=loc.altitude_m, accuracy_m=loc.accuracy_m,
        battery_pct=loc.battery_pct, source=source or loc.source, recorded_at=recorded, received_at=now,
    )
    db.add(upd)
    # Offline-queued points may arrive out of order: only newer fixes move the "last known" marker.
    if trip.last_location_at is None or recorded >= trip.last_location_at:
        trip.last_known_location = {
            "lat": loc.lat, "lon": loc.lon, "altitude_m": loc.altitude_m, "accuracy_m": loc.accuracy_m,
            "battery_pct": loc.battery_pct, "received_at": iso_utc(now), "source": upd.source,
        }
        trip.last_location_at = recorded
    checkpoints.on_location(db, trip, loc.lat, loc.lon, recorded)
    return upd


def check_in(db: Session, trip: Trip, loc: LocationIn | None, now: datetime | None = None) -> Trip:
    now = now or utcnow()
    _require_in_progress(trip)
    trip.last_check_in_at = now
    if loc is not None:
        add_location(db, trip, loc, source="check_in", now=now)
    return trip


def sos(db: Session, trip: Trip, loc: LocationIn | None, note: str | None, now: datetime | None = None):
    now = now or utcnow()
    if trip.status in TripStatus.TERMINAL:
        raise HTTPException(409, f"Trip already {trip.status}")
    if trip.status == TripStatus.DRAFT:
        trip.status = TripStatus.ACTIVE
        trip.actual_start_time = now
    if loc is not None:
        add_location(db, trip, loc, source="sos", now=now)
    return safety_engine.trigger_sos(db, trip, now, note)


def list_user_trips(db: Session, user: User) -> list[Trip]:
    return list(db.scalars(select(Trip).where(Trip.user_id == user.id).order_by(Trip.created_at.desc())))
