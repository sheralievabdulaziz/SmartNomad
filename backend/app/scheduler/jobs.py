"""APScheduler (UTC). Jobs:
* safety_check   — every SCHEDULER_INTERVAL_SECONDS (default 60 s): all in-progress trips.
* demo_tick      — every DEMO_TICK_SECONDS (default 5 s): demo trips only (accelerated time).
* telegram_poll  — optional getUpdates polling when TELEGRAM_POLLING=true (no public webhook needed).

Run a single app instance/worker, otherwise each worker starts its own scheduler
(alerts are still de-duplicated in the DB, but messages could race).
"""
from __future__ import annotations

import logging

from apscheduler.schedulers.background import BackgroundScheduler

from app.config import get_settings
from app.database import SessionLocal

log = logging.getLogger("safetrek.scheduler")
_scheduler: BackgroundScheduler | None = None
_tg_offset: int | None = None


def scheduler_running() -> bool:
    return bool(_scheduler and _scheduler.running)


def safety_check_job(demo_only: bool = False) -> None:
    from app.services.safety_engine import run_safety_check

    try:
        with SessionLocal() as db:
            events = run_safety_check(db, demo_only=demo_only)
        if events:
            log.info("safety check fired %d escalation(s): %s", len(events), events)
    except Exception:  # keep the scheduler alive
        log.exception("safety check failed")


def telegram_poll_job() -> None:
    global _tg_offset
    from app.services import telegram
    from app.services.telegram_bot import process_update

    try:
        updates = telegram.get_updates(_tg_offset)
        with SessionLocal() as db:
            for upd in updates:
                _tg_offset = upd["update_id"] + 1
                process_update(db, upd)
    except Exception:
        log.exception("telegram polling failed")


def start_scheduler() -> BackgroundScheduler:
    global _scheduler
    if scheduler_running():
        return _scheduler
    s = get_settings()
    sched = BackgroundScheduler(timezone="UTC", job_defaults={"coalesce": True, "max_instances": 1})
    sched.add_job(safety_check_job, "interval", seconds=max(5, s.scheduler_interval_seconds), id="safety_check")
    if s.demo_mode_enabled:
        sched.add_job(
            safety_check_job, "interval", seconds=max(1, s.demo_tick_seconds), id="demo_tick", kwargs={"demo_only": True}
        )
    if s.telegram_enabled and s.telegram_polling:
        sched.add_job(telegram_poll_job, "interval", seconds=5, id="telegram_poll")
    sched.start()
    _scheduler = sched
    log.info("APScheduler started (UTC): %s", [j.id for j in sched.get_jobs()])
    return sched


def shutdown_scheduler() -> None:
    global _scheduler
    if _scheduler and _scheduler.running:
        _scheduler.shutdown(wait=False)
    _scheduler = None
