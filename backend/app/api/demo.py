from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.database import get_db
from app.models import Notification, Trip
from app.services import demo, safety_engine
from app.services.trips import trip_out
from app.utils import iso_utc, utcnow

router = APIRouter(prefix="/api/demo", tags=["demo"])


def _enabled():
    if not get_settings().demo_mode_enabled:
        raise HTTPException(403, "Demo mode is disabled (DEMO_MODE_ENABLED=false)")


class SimulateOverdueIn(BaseModel):
    route_id: int | None = None
    overdue_minutes: float = Field(default=1.0, ge=0, le=24 * 60, description="Simulated minutes late")
    target_level: int | None = Field(default=None, ge=1, le=3, description="Escalate immediately up to this level")
    group_size: int = Field(default=2, ge=1, le=20)
    tourist_name: str | None = Field(default=None, max_length=80)
    experience_level: str = Field(default="intermediate", pattern="^(beginner|intermediate|experienced)$")


@router.get("/status", dependencies=[Depends(_enabled)])
def status(db: Session = Depends(get_db)) -> dict:
    s = get_settings()
    l1, l2, l3 = safety_engine.level_thresholds()
    scale = max(1.0, s.demo_time_scale)
    trips = list(db.scalars(select(Trip).where(Trip.is_demo.is_(True))))
    return {
        "demo_mode": True,
        "time_scale": scale,
        "explanation": f"Demo trips run {scale:g}x faster: 1 simulated hour = {60 / scale:g} real minutes.",
        "level_thresholds_simulated_minutes": {"level1": l1, "level2": l2, "level3": l3},
        "level_thresholds_real_seconds": {"level1": l1 * 60 / scale, "level2": l2 * 60 / scale, "level3": l3 * 60 / scale},
        "demo_trips": len(trips),
        "server_time": iso_utc(utcnow()),
    }


@router.post("/simulate-overdue", dependencies=[Depends(_enabled)])
def simulate_overdue(body: SimulateOverdueIn, db: Session = Depends(get_db)) -> dict:
    trip = demo.simulate_overdue(db, **body.model_dump())
    out = trip_out(trip).model_dump(mode="json")
    return {"demo": True, "warning": "SYNTHETIC DEMO DATA — no real person is in danger", "trip": out}


@router.post("/tick", dependencies=[Depends(_enabled)])
def tick(db: Session = Depends(get_db)) -> dict:
    """Run the safety engine immediately (only demo trips)."""
    return {"events": safety_engine.run_safety_check(db, demo_only=True)}


@router.get("/notifications", dependencies=[Depends(_enabled)])
def demo_notifications(db: Session = Depends(get_db), limit: int = 50) -> list[dict]:
    """Messages that would have been sent (DEMO MODE log)."""
    rows = db.scalars(
        select(Notification).where(Notification.is_demo.is_(True)).order_by(Notification.id.desc()).limit(min(limit, 200))
    )
    return [
        {"id": n.id, "trip_id": n.trip_id, "level": n.level, "channel": n.channel, "recipient_type": n.recipient_type,
         "status": n.status, "message": n.message, "created_at": iso_utc(n.created_at)}
        for n in rows
    ]


@router.post("/reset", dependencies=[Depends(_enabled)])
def reset(db: Session = Depends(get_db)) -> dict:
    return demo.reset(db)
