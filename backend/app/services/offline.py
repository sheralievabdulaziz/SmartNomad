"""Offline packages: everything the mobile app needs on a route without signal."""
from __future__ import annotations

import hashlib
import json
import math
from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.ai.phrasebook import PHRASES
from app.models import OfflinePackage, Route
from app.services import weather as weather_service
from app.services.sun import KG_TZ, sun_times
from app.utils import iso_utc, utcnow

MIN_ZOOM, MAX_ZOOM = 10, 14
TILE_SOURCES = [
    {"id": "satellite", "type": "raster", "format": "jpg", "avg_tile_bytes": 25_000,
     "url_template": "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
     "attribution": "Imagery © Esri, Maxar, Earthstar Geographics"},
    {"id": "terrain", "type": "raster-dem", "encoding": "terrarium", "format": "png", "avg_tile_bytes": 70_000,
     "url_template": "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png",
     "attribution": "Terrain: Mapzen / AWS Open Data"},
    {"id": "labels", "type": "raster", "format": "png", "avg_tile_bytes": 6_000,
     "url_template": "https://basemaps.cartocdn.com/rastertiles/voyager_only_labels/{z}/{x}/{y}.png",
     "attribution": "© OpenStreetMap contributors © CARTO"},
]
EMERGENCY = {
    "numbers": [
        {"number": "112", "ky": "Бирдиктүү өзгөчө кырдаал кызматы", "ru": "Единая служба экстренных вызовов",
         "en": "Unified emergency number"},
        {"number": "101", "ky": "Өрт өчүрүү кызматы", "ru": "Пожарная служба", "en": "Fire service"},
        {"number": "102", "ky": "Милиция", "ru": "Милиция", "en": "Police"},
        {"number": "103", "ky": "Тез жардам", "ru": "Скорая помощь", "en": "Ambulance"},
    ],
    "advice": {
        "ky": "Байланыш жок болсо: ордуңузда калыңыз, жылуу болуңуз, бийик ачык жерден SMS жөнөтүп көрүңүз.",
        "ru": "Нет связи: оставайтесь на месте, сохраняйте тепло, попробуйте SMS с открытого возвышенного места.",
        "en": "No signal: stay where you are, keep warm, try sending an SMS from open high ground.",
    },
    "disclaimer": "Safe Trek KG is not an official emergency service.",
}
CHECKLIST = {
    "ky": ["Офлайн картаны жүктөңүз", "Кайтуу убактысын белгилеңиз", "Жакыныңызды Telegram аркылуу туташтырыңыз",
           "Пауэрбанк", "Фонарь", "Дары кутусу", "Жылуу кийим", "2 л суу + чыпка"],
    "ru": ["Скачайте офлайн-карту", "Укажите время возвращения", "Подключите близкого в Telegram",
           "Пауэрбанк", "Фонарик", "Аптечка", "Тёплая одежда", "2 л воды + фильтр"],
    "en": ["Download the offline map", "Set your return time", "Link your emergency contact on Telegram",
           "Power bank", "Headlamp", "First-aid kit", "Warm layers", "2 L water + filter"],
}


def _lon2x(lon, z):
    return int((lon + 180.0) / 360.0 * (1 << z))


def _lat2y(lat, z):
    r = math.radians(lat)
    return int((1.0 - math.asinh(math.tan(r)) / math.pi) / 2.0 * (1 << z))


def tile_ranges(bbox: list[float], min_zoom: int = MIN_ZOOM, max_zoom: int = MAX_ZOOM) -> list[dict]:
    w, s, e, n = bbox
    out = []
    for z in range(min_zoom, max_zoom + 1):
        x0, x1 = _lon2x(w, z), _lon2x(e, z)
        y0, y1 = _lat2y(n, z), _lat2y(s, z)
        out.append({"z": z, "x_min": x0, "x_max": x1, "y_min": y0, "y_max": y1,
                    "count": (x1 - x0 + 1) * (y1 - y0 + 1)})
    return out


def tile_manifest(route: Route) -> dict:
    ranges = tile_ranges(route.bbox)
    per_source = sum(r["count"] for r in ranges)
    tiles = [[r["z"], x, y] for r in ranges for x in range(r["x_min"], r["x_max"] + 1)
             for y in range(r["y_min"], r["y_max"] + 1)]
    sources = [
        {**{k: v for k, v in src.items() if k != "avg_tile_bytes"}, "tile_count": per_source,
         "estimated_bytes": per_source * src["avg_tile_bytes"]}
        for src in TILE_SOURCES
    ]
    return {
        "bbox": route.bbox, "min_zoom": MIN_ZOOM, "max_zoom": MAX_ZOOM, "zoom_ranges": ranges,
        "tile_count_per_source": per_source, "total_tiles": per_source * len(TILE_SOURCES),
        "estimated_size_bytes": sum(s["estimated_bytes"] for s in sources),
        "sources": sources, "tiles": tiles,
        "note": "Download tiles respecting each provider's terms of use; cache only for personal offline use.",
    }


def _static_checksum(route: Route) -> str:
    payload = json.dumps(
        {"route": [route.slug, route.geojson, route.elevation_profile, route.waypoints, route.no_signal_zones,
                   route.hazards], "phrases": PHRASES, "zooms": [MIN_ZOOM, MAX_ZOOM]},
        sort_keys=True, ensure_ascii=False, default=str,
    )
    return hashlib.sha256(payload.encode()).hexdigest()


def ensure_package(db: Session, route: Route) -> OfflinePackage:
    checksum = _static_checksum(route)
    manifest = tile_manifest(route)
    pkg = db.scalar(select(OfflinePackage).where(OfflinePackage.route_id == route.id))
    if pkg is None:
        pkg = OfflinePackage(route_id=route.id, version=1, checksum=checksum)
        db.add(pkg)
    elif pkg.checksum != checksum:
        pkg.version += 1
        pkg.checksum = checksum
    pkg.tile_count = manifest["total_tiles"]
    pkg.estimated_size_bytes = manifest["estimated_size_bytes"]
    pkg.min_zoom, pkg.max_zoom = MIN_ZOOM, MAX_ZOOM
    db.commit()
    return pkg


def package_summary(pkg: OfflinePackage, route: Route) -> dict:
    return {
        "route_id": route.id, "slug": route.slug, "name": route.name, "difficulty": route.difficulty,
        "version": pkg.version, "checksum": pkg.checksum, "tile_count": pkg.tile_count,
        "estimated_size_bytes": pkg.estimated_size_bytes, "estimated_size_mb": round(pkg.estimated_size_bytes / 1e6, 1),
        "min_zoom": pkg.min_zoom, "max_zoom": pkg.max_zoom, "updated_at": iso_utc(pkg.updated_at),
        "url": f"/api/offline/packages/{route.id}", "disclaimer": route.disclaimer,
    }


def build_package(db: Session, route: Route) -> dict:
    pkg = ensure_package(db, route)
    sp = route.start_point
    weather = weather_service.get_weather(sp["lat"], sp["lon"], route.max_altitude_m, days=3)
    pkg.weather_snapshot = weather
    pkg.weather_fetched_at = utcnow()
    db.commit()
    today = utcnow().replace(tzinfo=None) + timedelta(hours=6)
    sun = [sun_times(sp["lat"], sp["lon"], (today + timedelta(days=i)).date(), sp.get("alt", 0)) for i in range(7)]
    return {
        **package_summary(pkg, route),
        "generated_at": iso_utc(utcnow()),
        "timezone": str(KG_TZ),
        "route": {
            "id": route.id, "slug": route.slug, "name": route.name, "description": route.description,
            "region": route.region, "difficulty": route.difficulty, "max_altitude_m": route.max_altitude_m,
            "distance_km": route.distance_km, "duration_text": route.duration_text, "start_point": route.start_point,
            "end_point": route.end_point, "bbox": route.bbox, "hazards": route.hazards, "disclaimer": route.disclaimer,
        },
        "geojson": route.geojson,
        "elevation_profile": route.elevation_profile,
        "waypoints": route.waypoints,
        "no_signal_zones": route.no_signal_zones,
        "checkpoints": route.checkpoints or [],
        "tiles": tile_manifest(route),
        "weather": weather,
        "sun": sun,
        "phrasebook": PHRASES,
        "emergency": EMERGENCY,
        "checklist": CHECKLIST,
    }
