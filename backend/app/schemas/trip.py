from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.schemas.common import UTCDateTime


class GroupMember(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=32)
    experience_level: str | None = None


class TripCreate(BaseModel):
    route_id: int
    group_size: int = Field(default=1, ge=1, le=50)
    group_members: list[GroupMember] = Field(default_factory=list)
    start_time: UTCDateTime | None = None
    expected_return_time: UTCDateTime
    notes: str | None = Field(default=None, max_length=2000)
    start_now: bool = False


class LocationIn(BaseModel):
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    altitude_m: float | None = Field(default=None, ge=-500, le=9000)
    accuracy_m: float | None = Field(default=None, ge=0)
    battery_pct: int | None = Field(default=None, ge=0, le=100)
    recorded_at: UTCDateTime | None = None
    source: Literal["gps", "manual", "network"] = "gps"


class LocationBatchIn(BaseModel):
    points: list[LocationIn] = Field(min_length=1, max_length=1000)


class ExtendIn(BaseModel):
    minutes: int | None = Field(default=None, ge=1, le=7 * 24 * 60)
    new_expected_return_time: UTCDateTime | None = None

    @model_validator(mode="after")
    def _one(self):
        if (self.minutes is None) == (self.new_expected_return_time is None):
            raise ValueError("Provide exactly one of `minutes` or `new_expected_return_time`")
        return self


class CheckInIn(BaseModel):
    location: LocationIn | None = None
    message: str | None = Field(default=None, max_length=500)


class SOSIn(BaseModel):
    location: LocationIn | None = None
    message: str | None = Field(default=None, max_length=500)


class AlertOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    trip_id: int
    level: int
    type: str
    status: str
    lat: float | None
    lon: float | None
    location_at: UTCDateTime | None
    created_at: UTCDateTime
    acknowledged_by: str | None
    acknowledged_at: UTCDateTime | None
    resolved_at: UTCDateTime | None
    resolution: str | None


class TripOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    share_token: str
    share_url: str = ""
    user_id: int
    route_id: int
    route_name: dict = Field(default_factory=dict)
    group_size: int
    group_members: list[dict]
    start_time: UTCDateTime
    expected_return_time: UTCDateTime
    actual_start_time: UTCDateTime | None
    returned_at: UTCDateTime | None
    status: str
    notes: str | None
    offline_package_downloaded: bool
    last_known_location: dict | None
    last_location_at: UTCDateTime | None
    last_check_in_at: UTCDateTime | None
    is_demo: bool
    current_alert_level: int = 0
    escalation: dict[str, Any] = Field(default_factory=dict)
    alerts: list[AlertOut] = Field(default_factory=list)
    created_at: UTCDateTime


class SyncItem(BaseModel):
    idempotency_key: str = Field(min_length=8, max_length=128)
    type: Literal["location", "location_batch", "check_in", "sos", "start", "return", "extend", "cancel"]
    trip_id: int
    payload: dict = Field(default_factory=dict)
    client_timestamp: UTCDateTime | None = None


class SyncRequest(BaseModel):
    items: list[SyncItem] = Field(min_length=1, max_length=500)


class SyncResult(BaseModel):
    idempotency_key: str
    type: str
    status: Literal["applied", "duplicate", "rejected"]
    result: dict | None = None
    error: str | None = None


class SyncResponse(BaseModel):
    processed: int
    applied: int
    duplicates: int
    rejected: int
    results: list[SyncResult]
