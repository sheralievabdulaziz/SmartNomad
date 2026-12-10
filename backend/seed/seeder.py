"""Idempotent seeding of the 4 Kyrgyzstan routes (upsert by slug)."""
from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Route
from seed.routes_data import all_routes


def seed_routes(db: Session) -> int:
    count = 0
    for data in all_routes():
        route = db.scalar(select(Route).where(Route.slug == data["slug"]))
        if route is None:
            route = Route(**data)
            db.add(route)
        else:
            for k, v in data.items():
                setattr(route, k, v)
        count += 1
    db.commit()
    return count


if __name__ == "__main__":  # pragma: no cover - manual use: python -m seed.seeder
    from app.config import get_settings
    from app.database import SessionLocal, create_all, init_engine

    init_engine(get_settings().sqlalchemy_url)
    create_all()
    with SessionLocal() as s:
        print(f"seeded {seed_routes(s)} routes")
