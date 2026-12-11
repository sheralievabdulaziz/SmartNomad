from __future__ import annotations

from pydantic import BaseModel, ConfigDict

from app.schemas.common import Difficulty


class RouteSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    slug: str
    name: dict
    region: dict
    difficulty: Difficulty
    max_altitude_m: int
    distance_km: float
    elevation_gain_m: int
    duration_hours_min: float
    duration_hours_max: float
    duration_text: dict
    requires_overnight: bool
    start_point: dict
    bbox: list
    is_demo_route: bool
    disclaimer: str | None


class RouteDetail(RouteSummary):
    description: dict
    start_altitude_m: int
    best_season: dict
    end_point: dict
    geojson: dict
    elevation_profile: list
    waypoints: list
    no_signal_zones: list
    checkpoints: list | None = None
    hazards: dict
    data_source: str
