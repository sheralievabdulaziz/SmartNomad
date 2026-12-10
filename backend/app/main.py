"""Safe Trek KG — FastAPI application entry point.

Explore Kyrgyzstan. Stay Safe. Stay Connected.
"""
from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from app import __version__
from app.api import ROUTERS
from app.config import get_settings
from app.database import SessionLocal, create_all, init_engine
from app.scheduler.jobs import shutdown_scheduler, start_scheduler

BASE_DIR = Path(__file__).resolve().parent
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("safetrek")


def init_database() -> None:
    s = get_settings()
    init_engine(s.sqlalchemy_url)
    create_all()
    if s.seed_on_startup:
        from seed.seeder import seed_routes

        with SessionLocal() as db:
            n = seed_routes(db)
        log.info("Seeded %d routes", n)


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_database()
    if get_settings().scheduler_enabled:
        start_scheduler()
    try:
        yield
    finally:
        shutdown_scheduler()


def create_app() -> FastAPI:
    s = get_settings()
    app = FastAPI(
        title="Safe Trek KG API",
        version=__version__,
        description="Explore Kyrgyzstan. Stay Safe. Stay Connected. — tourist safety platform (hackathon demo).",
        lifespan=lifespan,
    )
    app.add_middleware(
        CORSMiddleware, allow_origins=s.cors_origins, allow_methods=["*"], allow_headers=["*"], allow_credentials=False
    )
    app.mount("/static", StaticFiles(directory=BASE_DIR / "static"), name="static")
    for r in ROUTERS:
        app.include_router(r)
    return app


app = create_app()
