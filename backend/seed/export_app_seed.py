"""Writes the routes bundled with the Flutter app (mobile_app/assets/data/routes_seed.json).

Usage (from backend/):  python -m seed.export_app_seed [output_path]
The JSON is exactly what GET /api/routes/{id} returns, so the app works offline on first launch.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

from app.models import Route  # noqa: F401  (registers the tables)
from app.schemas.route import RouteDetail
from seed.routes_data import all_routes

DEFAULT_OUT = Path(__file__).resolve().parents[2] / "mobile_app" / "assets" / "data" / "routes_seed.json"


def build() -> dict:
    from sqlalchemy import create_engine
    from sqlalchemy.orm import Session

    from app.database import Base
    from seed.seeder import seed_routes

    engine = create_engine("sqlite://")
    Base.metadata.create_all(engine)
    with Session(engine) as db:
        seed_routes(db)
        from sqlalchemy import select

        routes = [RouteDetail.model_validate(r).model_dump(mode="json") for r in db.scalars(select(Route).order_by(Route.id))]
    return {
        "version": 2,
        "note": f"Bundled copy of the {len(routes)} backend seed routes so the app works with no server. "
                "DEMO ROUTES — NOT FOR REAL NAVIGATION.",
        "routes": routes,
    }


def main() -> None:
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_OUT
    data = build()
    out.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"wrote {len(data['routes'])} routes ({len(all_routes())} specs) to {out}")


if __name__ == "__main__":
    main()
