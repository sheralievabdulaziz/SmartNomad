from __future__ import annotations

from datetime import datetime

from sqlalchemy import JSON, Boolean, DateTime, Float, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from app.database import Base
from app.utils import utcnow

DEMO_ROUTE_DISCLAIMER = "DEMO ROUTE — NOT FOR REAL NAVIGATION"


class Route(Base):
    __tablename__ = "routes"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    slug: Mapped[str] = mapped_column(String(80), unique=True, index=True)
    # {"ky": "...", "ru": "...", "en": "..."}
    name: Mapped[dict] = mapped_column(JSON)
    description: Mapped[dict] = mapped_column(JSON)
    region: Mapped[dict] = mapped_column(JSON)
    difficulty: Mapped[str] = mapped_column(String(10))  # easy / medium / hard
    max_altitude_m: Mapped[int] = mapped_column(Integer)
    start_altitude_m: Mapped[int] = mapped_column(Integer)
    distance_km: Mapped[float] = mapped_column(Float)
    elevation_gain_m: Mapped[int] = mapped_column(Integer)
    duration_hours_min: Mapped[float] = mapped_column(Float)
    duration_hours_max: Mapped[float] = mapped_column(Float)
    duration_text: Mapped[dict] = mapped_column(JSON)
    requires_overnight: Mapped[bool] = mapped_column(Boolean, default=False)
    best_season: Mapped[dict] = mapped_column(JSON)
    start_point: Mapped[dict] = mapped_column(JSON)  # {"lat","lon","alt"}
    end_point: Mapped[dict] = mapped_column(JSON)
    bbox: Mapped[list] = mapped_column(JSON)  # [min_lon, min_lat, max_lon, max_lat]
    geojson: Mapped[dict] = mapped_column(JSON)  # FeatureCollection (line + points)
    elevation_profile: Mapped[list] = mapped_column(JSON)  # [{"distance_km","altitude_m"}]
    waypoints: Mapped[list] = mapped_column(JSON)  # water / camp / danger / ...
    no_signal_zones: Mapped[list] = mapped_column(JSON)
    # Known points with mobile signal where a tourist is expected to pass (Point B of segment A -> B).
    checkpoints: Mapped[list | None] = mapped_column(JSON, nullable=True)
    hazards: Mapped[dict] = mapped_column(JSON)  # {"ky": [...], "ru": [...], "en": [...]}
    is_demo_route: Mapped[bool] = mapped_column(Boolean, default=True)
    data_source: Mapped[str] = mapped_column(String(255), default=DEMO_ROUTE_DISCLAIMER)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)

    @property
    def disclaimer(self) -> str | None:
        return DEMO_ROUTE_DISCLAIMER if self.is_demo_route else None
