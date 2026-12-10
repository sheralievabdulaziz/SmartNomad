from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy import func, select, text
from sqlalchemy.orm import Session

from app import __version__
from app.config import get_settings
from app.database import get_db
from app.models import Route
from app.utils import iso_utc, utcnow

router = APIRouter(tags=["health"])


@router.get("/health")
def health(db: Session = Depends(get_db)) -> dict:
    s = get_settings()
    db_ok = True
    try:
        db.execute(text("SELECT 1"))
        routes = db.scalar(select(func.count(Route.id))) or 0
    except Exception:  # pragma: no cover - db down
        db_ok, routes = False, 0
    from app.scheduler.jobs import scheduler_running

    return {
        "status": "ok" if db_ok else "degraded",
        "app": s.app_name,
        "version": __version__,
        "time_utc": iso_utc(utcnow()),
        "database": "ok" if db_ok else "error",
        "routes_seeded": routes,
        "scheduler_running": scheduler_running(),
        "telegram_mode": "live" if s.telegram_enabled else "DEMO MODE",
        "ai_engine": "llm" if s.llm_enabled else "rule_based",
        "demo_time_scale": s.demo_time_scale,
    }
