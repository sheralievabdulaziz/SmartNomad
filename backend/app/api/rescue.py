"""DEMO Rescue Dashboard (/rescue) — password-protected (RESCUE_PASSWORD).

NOT connected to any official emergency service.
"""
from __future__ import annotations

from datetime import timedelta

from fastapi import APIRouter, Depends, Form, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from pydantic import BaseModel, Field
from sqlalchemy import or_, select
from sqlalchemy.orm import Session, selectinload

from app.config import get_settings
from app.database import get_db
from app.models import Alert, AlertStatus, LocationUpdate, Route, Trip, TripStatus
from app.security.rescue_auth import COOKIE_NAME, check_password, current_rescuer, make_session, require_rescuer
from app.services import checkpoints, safety_engine
from app.utils import iso_utc, utcnow

from .templating import templates

BANNER = "DEMO RESCUE DASHBOARD — NOT CONNECTED TO OFFICIAL EMERGENCY SERVICES"
STATUS_COLOR = {
    TripStatus.ACTIVE: "green", TripStatus.DRAFT: "gray", TripStatus.OVERDUE_USER: "yellow",
    TripStatus.OVERDUE_CONTACT: "orange", TripStatus.ALERT_RESCUE: "red", TripStatus.RETURNED: "blue",
    TripStatus.CANCELLED: "gray",
}

pages = APIRouter(tags=["rescue"], include_in_schema=False)
api = APIRouter(prefix="/api/rescue", tags=["rescue"], dependencies=[Depends(require_rescuer)])


# ----------------------------------------------------------------- HTML pages
@pages.get("/rescue/login", response_class=HTMLResponse)
def login_page(request: Request):
    return templates.TemplateResponse(request, "rescue_login.html", {"banner": BANNER, "error": None})


@pages.post("/rescue/login")
def login(request: Request, password: str = Form(...), name: str = Form("rescuer")):
    if not check_password(password):
        return templates.TemplateResponse(
            request, "rescue_login.html", {"banner": BANNER, "error": "Invalid password"}, status_code=401
        )
    resp = RedirectResponse("/rescue", status_code=303)
    resp.set_cookie(
        COOKIE_NAME, make_session(name.strip() or "rescuer"), httponly=True, samesite="lax",
        secure=get_settings().public_base_url.startswith("https"), max_age=get_settings().rescue_session_hours * 3600,
    )
    return resp


@pages.post("/rescue/logout")
def logout():
    resp = RedirectResponse("/rescue/login", status_code=303)
    resp.delete_cookie(COOKIE_NAME)
    return resp


@pages.get("/rescue", response_class=HTMLResponse)
def dashboard(request: Request):
    who = current_rescuer(request)
    if who is None:
        return RedirectResponse("/rescue/login", status_code=303)
    s = get_settings()
    return templates.TemplateResponse(
        request, "rescue.html",
        {"banner": BANNER, "rescuer": who["name"], "demo_enabled": s.demo_mode_enabled,
         "time_scale": s.demo_time_scale},
    )


# ----------------------------------------------------------------- JSON API
def _line(route: Route) -> list:
    for f in route.geojson["features"]:
        if f["geometry"]["type"] == "LineString":
            return [c[:2] for c in f["geometry"]["coordinates"]]
    return []


def _alert_dict(a: Alert) -> dict:
    return {
        "id": a.id, "trip_id": a.trip_id, "level": a.level, "type": a.type, "status": a.status,
        "lat": a.lat, "lon": a.lon, "location_at": iso_utc(a.location_at), "created_at": iso_utc(a.created_at),
        "acknowledged_by": a.acknowledged_by, "acknowledged_at": iso_utc(a.acknowledged_at),
    }


def _trip_dict(db: Session, t: Trip) -> dict:
    u = t.user
    open_alerts = [a for a in t.alerts if a.status != AlertStatus.RESOLVED]
    has_sos = any(a.type == "sos" for a in open_alerts)
    has_checkpoint = any(a.type == "checkpoint" for a in open_alerts)
    track = db.scalars(
        select(LocationUpdate).where(LocationUpdate.trip_id == t.id).order_by(LocationUpdate.recorded_at.desc()).limit(300)
    ).all()
    now = utcnow()
    return {
        "id": t.id,
        "status": t.status,
        "color": "red" if has_sos else (
            "orange" if has_checkpoint and t.status == TripStatus.ACTIVE else STATUS_COLOR.get(t.status, "gray")),
        "is_demo": t.is_demo,
        "has_sos": has_sos,
        "has_missed_checkpoint": has_checkpoint,
        "alert_level": max((a.level for a in open_alerts), default=0),
        "share_token": t.share_token,
        "tourist": {
            "name": u.name, "phone": u.phone, "country": u.country, "language": u.language,
            "experience_level": u.experience_level, "fitness_level": u.fitness_level,
            "days_in_kyrgyzstan": u.days_in_kyrgyzstan, "previous_altitude_experience": u.previous_altitude_experience,
            "has_camping_gear": u.has_camping_gear, "medical_info": u.medical_info,
            "emergency_contact_name": u.emergency_contact_name, "emergency_contact_phone": u.emergency_contact_phone,
        },
        "group_size": t.group_size,
        "group_members": t.group_members,
        "emergency_telegram_linked": bool(t.emergency_telegram_chat_id),
        "telegram_username": t.telegram_username,
        "checkpoints": checkpoints.public_view(t),
        "route": {
            "id": t.route.id, "name": t.route.name, "difficulty": t.route.difficulty,
            "max_altitude_m": t.route.max_altitude_m, "bbox": t.route.bbox, "disclaimer": t.route.disclaimer,
        },
        "start_time": iso_utc(t.actual_start_time or t.start_time),
        "expected_return_time": iso_utc(t.expected_return_time),
        "overdue_minutes": round(max(0.0, (now - t.expected_return_time).total_seconds() / 60), 1),
        "simulated_overdue_minutes": round(max(0.0, safety_engine.simulated_overdue_minutes(t, now)), 1),
        "returned_at": iso_utc(t.returned_at),
        "last_known_location": t.last_known_location,
        "last_location_at": iso_utc(t.last_location_at),
        "last_check_in_at": iso_utc(t.last_check_in_at),
        "offline_package_downloaded": t.offline_package_downloaded,
        "track": [[p.lon, p.lat] for p in reversed(track)],
        "alerts": [_alert_dict(a) for a in open_alerts],
    }


@api.get("/overview")
def overview(
    include_demo: bool = Query(default=True),
    include_finished_hours: int = Query(default=24, ge=0, le=24 * 30),
    db: Session = Depends(get_db),
) -> dict:
    now = utcnow()
    q = (
        select(Trip)
        .options(selectinload(Trip.alerts), selectinload(Trip.user), selectinload(Trip.route))
        .where(
            or_(
                Trip.status.in_(TripStatus.IN_PROGRESS),
                (Trip.status == TripStatus.RETURNED) & (Trip.returned_at >= now - timedelta(hours=include_finished_hours)),
            )
        )
    )
    if not include_demo:
        q = q.where(Trip.is_demo.is_(False))
    trips = [_trip_dict(db, t) for t in db.scalars(q).all()]
    alerts = sorted(
        (dict(a, trip_status=t["status"], tourist_name=t["tourist"]["name"], route_name=t["route"]["name"],
              is_demo=t["is_demo"])
         for t in trips for a in t["alerts"]),
        key=lambda a: (a["status"] != "open", -a["level"], a["created_at"]),
    )
    stats = {
        "active": sum(t["status"] == TripStatus.ACTIVE and not t["has_sos"] for t in trips),
        "overdue": sum((t["status"] in TripStatus.OVERDUE or t["has_missed_checkpoint"]) and not t["has_sos"]
                       for t in trips),
        "sos": sum(t["has_sos"] for t in trips),
        "level3": sum(t["alert_level"] >= 3 for t in trips),
        "unacknowledged": sum(a["status"] == AlertStatus.OPEN and a["level"] >= 3 for a in alerts),
        "returned_recent": sum(t["status"] == TripStatus.RETURNED for t in trips),
    }
    return {"banner": BANNER, "server_time": iso_utc(now), "stats": stats, "trips": trips, "alerts": alerts}


@api.get("/routes")
def routes(db: Session = Depends(get_db)) -> list[dict]:
    return [
        {"id": r.id, "name": r.name, "difficulty": r.difficulty, "bbox": r.bbox, "line": _line(r)}
        for r in db.scalars(select(Route))
    ]


@api.get("/trips/{trip_id}")
def trip_detail(trip_id: int, db: Session = Depends(get_db)) -> dict:
    t = db.get(Trip, trip_id)
    if t is None:
        raise HTTPException(404, "Trip not found")
    d = _trip_dict(db, t)
    d["all_alerts"] = [_alert_dict(a) for a in t.alerts]
    return d


class AckIn(BaseModel):
    rescuer_name: str | None = Field(default=None, max_length=120)
    note: str | None = Field(default=None, max_length=500)


@api.post("/alerts/{alert_id}/acknowledge")
def acknowledge(
    alert_id: int, request: Request, body: AckIn | None = None, db: Session = Depends(get_db)
) -> dict:
    alert = db.get(Alert, alert_id)
    if alert is None:
        raise HTTPException(404, "Alert not found")
    if alert.status == AlertStatus.RESOLVED:
        raise HTTPException(409, "Alert already resolved")
    who = (body.rescuer_name if body and body.rescuer_name else None) or require_rescuer(request)["name"]
    if alert.status == AlertStatus.OPEN:
        now = utcnow()
        # the acknowledged alert plus lower-level open alerts of the same trip (superseded by it)
        for a in alert.trip.alerts:
            if a.status == AlertStatus.OPEN and (a.id == alert.id or a.level < alert.level):
                a.status, a.acknowledged_by, a.acknowledged_at = AlertStatus.ACKNOWLEDGED, who, now
        db.commit()
    trip = alert.trip
    loc = trip.last_known_location or {}
    fly = (
        {"lat": loc["lat"], "lon": loc["lon"]} if loc.get("lat") is not None
        else {"lat": alert.lat or trip.route.start_point["lat"], "lon": alert.lon or trip.route.start_point["lon"]}
    )
    return {"alert": _alert_dict(alert), "fly_to": fly}
