from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import Route
from app.schemas.route import RouteDetail, RouteSummary

router = APIRouter(prefix="/api/routes", tags=["routes"])

_DIFF_ORDER = {"easy": 0, "medium": 1, "hard": 2}


def get_route_or_404(db: Session, route_id: str | int) -> Route:
    route = None
    if str(route_id).isdigit():
        route = db.get(Route, int(route_id))
    if route is None:
        route = db.scalar(select(Route).where(Route.slug == str(route_id)))
    if route is None:
        raise HTTPException(404, "Route not found")
    return route


@router.get("", response_model=list[RouteSummary])
def list_routes(
    difficulty: str | None = Query(default=None, pattern="^(easy|medium|hard)$"),
    max_altitude: int | None = Query(default=None, ge=0),
    db: Session = Depends(get_db),
) -> list[Route]:
    q = select(Route)
    if difficulty:
        q = q.where(Route.difficulty == difficulty)
    if max_altitude is not None:
        q = q.where(Route.max_altitude_m <= max_altitude)
    routes = list(db.scalars(q))
    routes.sort(key=lambda r: (_DIFF_ORDER.get(r.difficulty, 9), r.max_altitude_m))
    return routes


@router.get("/{route_id}", response_model=RouteDetail)
def get_route(route_id: str, db: Session = Depends(get_db)) -> Route:
    """`route_id` may be the numeric id or the slug."""
    return get_route_or_404(db, route_id)
