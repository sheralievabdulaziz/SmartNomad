"""Offline queue synchronisation with exactly-once semantics per (user, idempotency_key)."""
from __future__ import annotations

from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import SyncOperation, User
from app.schemas.trip import (
    CheckInIn,
    ExtendIn,
    LocationBatchIn,
    LocationIn,
    SOSIn,
    SyncItem,
    SyncResult,
    TripUpdate,
)
from app.services import trips as trip_service


def _apply(db: Session, user: User, item: SyncItem) -> dict:
    trip = trip_service.get_user_trip(db, user, item.trip_id)
    p = item.payload
    if item.type == "location":
        loc = LocationIn.model_validate({**p, "recorded_at": p.get("recorded_at") or item.client_timestamp})
        upd = trip_service.add_location(db, trip, loc)
        db.flush()
        return {"location_id": upd.id}
    if item.type == "location_batch":
        batch = LocationBatchIn.model_validate(p)
        for pt in batch.points:
            trip_service.add_location(db, trip, pt)
        return {"points": len(batch.points)}
    if item.type == "check_in":
        body = CheckInIn.model_validate(p)
        trip_service.check_in(db, trip, body.location)
        if item.client_timestamp:
            trip.last_check_in_at = item.client_timestamp
    elif item.type == "sos":
        body = SOSIn.model_validate(p)
        alert = trip_service.sos(db, trip, body.location, body.message)
        db.flush()
        return {"alert_id": alert.id, "trip_status": trip.status}
    elif item.type == "start":
        trip_service.start_trip(db, trip)
    elif item.type == "return":
        trip_service.return_trip(db, trip, now=None)
        if item.client_timestamp:
            trip.returned_at = item.client_timestamp
    elif item.type == "extend":
        trip_service.extend_trip(db, trip, ExtendIn.model_validate(p))
    elif item.type == "cancel":
        trip_service.cancel_trip(db, trip)
    elif item.type == "update":
        trip_service.update_trip(db, trip, TripUpdate.model_validate(p))
    return {"trip_status": trip.status}


def process(db: Session, user: User, items: list[SyncItem]) -> list[SyncResult]:
    results: list[SyncResult] = []
    for item in items:
        prev = db.scalar(
            select(SyncOperation).where(
                SyncOperation.user_id == user.id, SyncOperation.idempotency_key == item.idempotency_key
            )
        )
        if prev is not None:
            results.append(
                SyncResult(idempotency_key=item.idempotency_key, type=prev.op_type, status="duplicate",
                           result=prev.result, error=(prev.result or {}).get("error"))
            )
            continue
        sp = db.begin_nested()
        try:
            result = _apply(db, user, item)
            sp.commit()
            status, error = "applied", None
        except (HTTPException, ValidationError, ValueError) as exc:
            sp.rollback()
            status = "rejected"
            error = exc.detail if isinstance(exc, HTTPException) else str(exc)[:500]
            result = {"error": error}
        op = SyncOperation(
            idempotency_key=item.idempotency_key, user_id=user.id, op_type=item.type, trip_id=item.trip_id,
            status=status, result=result,
        )
        db.add(op)
        try:
            db.commit()
        except IntegrityError:  # concurrent duplicate submission
            db.rollback()
            status, error = "duplicate", None
        results.append(
            SyncResult(idempotency_key=item.idempotency_key, type=item.type, status=status, result=result, error=error)
        )
    return results
