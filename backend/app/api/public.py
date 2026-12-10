"""Public, read-only trip page for family & friends: /trip/{share_token}.

Never exposes phone numbers, medical info, emergency contacts or the user id.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import HTMLResponse
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import LocationUpdate, Trip
from app.services import safety_engine
from app.utils import iso_utc, utcnow

from .templating import templates

router = APIRouter(tags=["public"])


def _trip_by_token(db: Session, token: str) -> Trip:
    trip = db.scalar(select(Trip).where(Trip.share_token == token))
    if trip is None:
        raise HTTPException(404, "Trip not found")
    return trip


def public_trip_payload(db: Session, trip: Trip) -> dict:
    route = trip.route
    loc = trip.last_known_location or None
    track = db.scalars(
        select(LocationUpdate).where(LocationUpdate.trip_id == trip.id).order_by(LocationUpdate.recorded_at.desc()).limit(300)
    ).all()
    now = utcnow()
    first_name = (trip.user.name or "Traveller").split()[0]
    if trip.is_demo:
        first_name = trip.user.name
    return {
        "share_token": trip.share_token,
        "tourist_name": first_name,
        "status": trip.status,
        "is_demo": trip.is_demo,
        "group_size": trip.group_size,
        "start_time": iso_utc(trip.actual_start_time or trip.start_time),
        "expected_return_time": iso_utc(trip.expected_return_time),
        "returned_at": iso_utc(trip.returned_at),
        "server_time": iso_utc(now),
        "seconds_until_expected_return": int((trip.expected_return_time - now).total_seconds()),
        "time_scale": safety_engine.time_scale(trip),
        "alert_level": safety_engine.current_level(trip),
        "last_known_location": (
            {"lat": loc["lat"], "lon": loc["lon"], "altitude_m": loc.get("altitude_m"),
             "accuracy_m": loc.get("accuracy_m"), "received_at": loc.get("received_at")}
            if loc else None
        ),
        "last_location_at": iso_utc(trip.last_location_at),
        "track": [[p.lon, p.lat] for p in reversed(track)],
        "route": {
            "id": route.id, "slug": route.slug, "name": route.name, "difficulty": route.difficulty,
            "max_altitude_m": route.max_altitude_m, "distance_km": route.distance_km, "bbox": route.bbox,
            "geojson": route.geojson, "disclaimer": route.disclaimer, "duration_text": route.duration_text,
        },
    }


@router.get("/api/public/trips/{share_token}")
def public_trip(share_token: str, db: Session = Depends(get_db)) -> dict:
    return public_trip_payload(db, _trip_by_token(db, share_token))


@router.get("/trip/{share_token}", response_class=HTMLResponse)
def public_trip_page(share_token: str, request: Request, db: Session = Depends(get_db)):
    trip = _trip_by_token(db, share_token)
    return templates.TemplateResponse(
        request, "trip_public.html", {"token": trip.share_token, "is_demo": trip.is_demo,
                                      "route_disclaimer": trip.route.disclaimer},
    )
