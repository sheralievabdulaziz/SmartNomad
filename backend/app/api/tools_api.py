"""Weather, risk assessment and offline packages."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import Route
from app.services import offline as offline_service
from app.services import risk as risk_service
from app.services import weather as weather_service

from .routes import get_route_or_404

router = APIRouter(tags=["weather", "risk", "offline"])


@router.get("/api/weather")
def weather(
    lat: float | None = Query(default=None, ge=-90, le=90),
    lon: float | None = Query(default=None, ge=-180, le=180),
    elevation: float | None = Query(default=None, ge=-500, le=9000),
    route_id: int | None = None,
    days: int = Query(default=3, ge=1, le=7),
    db: Session = Depends(get_db),
) -> dict:
    if route_id is not None:
        route = get_route_or_404(db, route_id)
        sp = route.start_point
        w = weather_service.get_weather(sp["lat"], sp["lon"], elevation or route.max_altitude_m, days)
        return {**w, "route_id": route.id, "note": "Forecast at the route's highest altitude band."}
    if lat is None or lon is None:
        raise HTTPException(422, "Provide lat & lon, or route_id")
    return weather_service.get_weather(lat, lon, elevation, days)


def highest_point(route: Route) -> dict:
    line = next((f for f in route.geojson["features"] if f["geometry"]["type"] == "LineString"), None)
    coords = [c for c in (line["geometry"]["coordinates"] if line else []) if len(c) > 2 and c[2] is not None]
    if not coords:
        sp = route.start_point
        return {"lat": sp["lat"], "lon": sp["lon"], "elevation_m": route.max_altitude_m}
    lon, lat, alt = max(coords, key=lambda c: c[2])[:3]
    return {"lat": lat, "lon": lon, "elevation_m": alt}


@router.get("/api/routes/{route_id}/weather")
def route_weather(
    route_id: str,
    lat: float | None = Query(default=None, ge=-90, le=90),
    lon: float | None = Query(default=None, ge=-180, le=180),
    elevation: float | None = Query(default=None, ge=-500, le=9000),
    days: int = Query(default=3, ge=1, le=7),
    db: Session = Depends(get_db),
) -> dict:
    """Mountain forecast (Open-Meteo, cached 30 min) at the route's highest point, or at ?lat&lon (e.g. the hiker's
    last fix). weather_alert is true for gusts > 15 m/s, temperature < -10 °C or heavy precipitation."""
    route = get_route_or_404(db, route_id)
    if (lat is None) != (lon is None):
        raise HTTPException(422, "Provide both lat and lon")
    point = highest_point(route)
    where = "route_highest_point"
    if lat is not None:
        # without an explicit elevation Open-Meteo uses its own terrain model for that exact point
        point = {"lat": lat, "lon": lon, "elevation_m": elevation}
        where = "custom_point"
    elif elevation is not None:
        point["elevation_m"] = elevation
    w = weather_service.get_weather(point["lat"], point["lon"], point["elevation_m"], days)
    return {**w, "route_id": route.id, "route_slug": route.slug, "point": {**point, "kind": where},
            "card": weather_service.card(w)}


@router.post("/api/risk/assessment")
def risk_assessment(body: risk_service.RiskInput, db: Session = Depends(get_db)) -> dict:
    route = None
    if body.route_id is not None:
        route = db.get(Route, body.route_id)
        if route is None:
            raise HTTPException(404, "Route not found")
    elif body.max_altitude_m is None or body.difficulty is None:
        raise HTTPException(422, "Provide route_id, or max_altitude_m and difficulty")
    wsum = None
    if body.use_weather and body.weather is None and route is not None:
        sp = route.start_point
        wsum = weather_service.get_weather(sp["lat"], sp["lon"], route.max_altitude_m)["summary"]
    return risk_service.assess(body, route=route, weather_summary=wsum)


@router.get("/api/offline/packages")
def offline_packages(db: Session = Depends(get_db)) -> list[dict]:
    out = []
    for route in db.scalars(select(Route).order_by(Route.id)):
        pkg = offline_service.ensure_package(db, route)
        out.append(offline_service.package_summary(pkg, route))
    return out


@router.get("/api/offline/packages/{route_id}")
def offline_package(route_id: str, db: Session = Depends(get_db)) -> dict:
    return offline_service.build_package(db, get_route_or_404(db, route_id))
