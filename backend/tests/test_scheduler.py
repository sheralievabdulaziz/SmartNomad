from datetime import timedelta

from app.models import Trip
from app.scheduler import jobs


def test_scheduler_jobs_registered_in_utc(client):
    sched = jobs.start_scheduler()
    try:
        ids = {j.id for j in sched.get_jobs()}
        assert {"safety_check", "demo_tick"} <= ids
        assert str(sched.timezone) == "UTC"
        assert client.get("/health").json()["scheduler_running"] is True
    finally:
        jobs.shutdown_scheduler()
    assert jobs.scheduler_running() is False


def test_safety_job_escalates_demo_trip(client, db):
    trip = client.post("/api/demo/simulate-overdue", json={"route_id": 2, "overdue_minutes": 100}).json()["trip"]
    jobs.safety_check_job(demo_only=True)  # what APScheduler runs every DEMO_TICK_SECONDS
    db.expire_all()
    t = db.get(Trip, trip["id"])
    assert t.status == "alert_rescue"  # 100 simulated minutes late -> all 3 levels
    assert sorted(a.level for a in t.alerts if a.type == "overdue") == [1, 2, 3]
    assert t.expected_return_time < t.created_at + timedelta(seconds=5)
