"""APScheduler wiring (filled in Iteration 2)."""
from __future__ import annotations

_scheduler = None


def scheduler_running() -> bool:
    return bool(_scheduler and _scheduler.running)


def start_scheduler() -> None:
    return None


def shutdown_scheduler() -> None:
    return None
