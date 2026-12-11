from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import Notification, Route, User
from app.schemas.trip import (
    CheckInIn,
    ExtendIn,
    LocationBatchIn,
    LocationIn,
    SOSIn,
    SyncRequest,
    SyncResponse,
    TripCreate,
    TripOut,
    TripUpdate,
)
from app.security.deps import get_current_user
from app.services import sync as sync_service
from app.services import trips as svc
from app.utils import iso_utc, utcnow

router = APIRouter(prefix="/api", tags=["trips"])


def _done(db: Session, trip) -> TripOut:
    db.commit()
    db.refresh(trip)
    return svc.trip_out(trip)


@router.post("/trips", response_model=TripOut, status_code=status.HTTP_201_CREATED)
def create_trip(body: TripCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return svc.trip_out(svc.create_trip(db, user, body))


@router.get("/trips", response_model=list[TripOut])
def my_trips(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return [svc.trip_out(t) for t in svc.list_user_trips(db, user)]


@router.get("/trips/nearby")
def nearby_hikers(
    lat: float = Query(ge=-90, le=90),
    lon: float = Query(ge=-180, le=180),
    radius_km: float = Query(default=10, gt=0, le=50),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Opt-in community safety: active hikers within `radius_km` who enabled `share_location_nearby`."""
    hikers = svc.nearby(db, user, lat, lon, radius_km)
    return {"count": len(hikers), "radius_km": radius_km, "hikers": hikers}


@router.get("/routes/{route_id}/active-hikers")
def route_active_hikers(
    route_id: int,
    exclude_trip_id: int | None = Query(default=None, description="Your own trip (never returned anyway)"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Live map: the other hikers in progress on this route — name, lat/lon, status active / overdue / sos,
    last ping. Participants of the route see each other; others see only hikers sharing their location."""
    if db.get(Route, route_id) is None:
        raise HTTPException(404, "Route not found")
    return svc.route_hikers(db, user, route_id, exclude_trip_id)


@router.get("/trips/active")
def active_hikers(
    route_id: int = Query(description="Route whose hikers to return"),
    exclude_trip_id: int | None = Query(default=None),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Same as GET /api/routes/{route_id}/active-hikers."""
    return route_active_hikers(route_id, exclude_trip_id, user, db)


@router.get("/trips/{trip_id}", response_model=TripOut)
def get_trip(trip_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return svc.trip_out(svc.get_user_trip(db, user, trip_id))


@router.patch("/trips/{trip_id}", response_model=TripOut)
def update(trip_id: int, body: TripUpdate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Set / clear the trip's emergency Telegram chat id, Telegram username and nearby-hikers opt-in."""
    trip = svc.get_user_trip(db, user, trip_id)
    svc.update_trip(db, trip, body)
    return _done(db, trip)


@router.post("/trips/{trip_id}/start", response_model=TripOut)
def start(trip_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.start_trip(db, trip)
    return _done(db, trip)


@router.post("/trips/{trip_id}/return", response_model=TripOut)
def return_(trip_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.return_trip(db, trip)
    return _done(db, trip)


@router.post("/trips/{trip_id}/cancel", response_model=TripOut)
def cancel(trip_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.cancel_trip(db, trip)
    return _done(db, trip)


@router.post("/trips/{trip_id}/extend", response_model=TripOut)
def extend(trip_id: int, body: ExtendIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.extend_trip(db, trip, body)
    return _done(db, trip)


@router.post("/trips/{trip_id}/check-in", response_model=TripOut)
def check_in(trip_id: int, body: CheckInIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.check_in(db, trip, body.location)
    return _done(db, trip)


@router.post("/trips/{trip_id}/location", response_model=TripOut)
def location(
    trip_id: int, body: LocationIn | LocationBatchIn, user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Accepts a single fix or `{"points": [...]}` (batched track upload)."""
    trip = svc.get_user_trip(db, user, trip_id)
    svc._require_in_progress(trip)
    points = body.points if isinstance(body, LocationBatchIn) else [body]
    for p in points:
        svc.add_location(db, trip, p)
    return _done(db, trip)


@router.post("/trips/{trip_id}/sos", response_model=TripOut)
def sos(trip_id: int, body: SOSIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    svc.sos(db, trip, body.location, body.message)
    return _done(db, trip)


@router.post("/trips/{trip_id}/offline-package", response_model=TripOut)
def mark_offline_downloaded(trip_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    trip = svc.get_user_trip(db, user, trip_id)
    trip.offline_package_downloaded = True
    return _done(db, trip)


@router.post("/sync", response_model=SyncResponse)
def sync(body: SyncRequest, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Replay the mobile offline queue. Every item carries an `idempotency_key`; re-sending is safe."""
    results = sync_service.process(db, user, body.items)
    return SyncResponse(
        processed=len(results),
        applied=sum(r.status == "applied" for r in results),
        duplicates=sum(r.status == "duplicate" for r in results),
        rejected=sum(r.status == "rejected" for r in results),
        results=results,
    )


@router.get("/notifications")
def my_notifications(
    unread_only: bool = False, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    q = select(Notification).where(
        Notification.user_id == user.id, Notification.recipient_type == "tourist", Notification.channel == "in_app"
    )
    if unread_only:
        q = q.where(Notification.read_at.is_(None))
    rows = db.scalars(q.order_by(Notification.created_at.desc()).limit(100))
    return [
        {"id": n.id, "trip_id": n.trip_id, "level": n.level, "message": n.message,
         "created_at": iso_utc(n.created_at), "read_at": iso_utc(n.read_at)}
        for n in rows
    ]


@router.post("/notifications/{notification_id}/read")
def mark_read(notification_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> dict:
    n = db.get(Notification, notification_id)
    if n is None or n.user_id != user.id:
        from fastapi import HTTPException

        raise HTTPException(404, "Notification not found")
    n.read_at = n.read_at or utcnow()
    db.commit()
    return {"ok": True}
