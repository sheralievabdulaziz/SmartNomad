from __future__ import annotations

import re
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.schemas.common import UTCDateTime


class GroupMember(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=32)
    experience_level: str | None = None


# Telegram chat id (numeric, negative for groups) or a public @channel name.
CHAT_ID_RE = re.compile(r"^(-?\d{3,20}|@[A-Za-z0-9_]{5,32})$")
TG_USERNAME_RE = re.compile(r"^[A-Za-z0-9_]{5,32}$")
SHARE_TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{12,64}$")


def clean_chat_id(v: str | None) -> str | None:
    if v is None:
        return None
    v = v.strip().replace(" ", "")
    if not v:
        return None
    if not CHAT_ID_RE.match(v):
        raise ValueError("Telegram chat id must be a number (e.g. 123456789) or @channelname")
    return v


def clean_tg_username(v: str | None) -> str | None:
    if v is None:
        return None
    v = v.strip()
    for prefix in ("https://t.me/", "http://t.me/", "t.me/", "@"):
        if v.lower().startswith(prefix):
            v = v[len(prefix):]
    if not v:
        return None
    if not TG_USERNAME_RE.match(v):
        raise ValueError("Telegram username: 5-32 letters, digits or _")
    return v


class CheckpointIn(BaseModel):
    """A Signal Checkpoint (Point B): a place with mobile signal the tourist should pass by a given time."""
    id: str | None = Field(default=None, max_length=64)
    name: str | dict = Field(default="Checkpoint")
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    expected_minutes_from_start: int = Field(ge=1, le=30 * 24 * 60)
    has_signal: bool = True
    radius_m: float = Field(default=300, ge=30, le=5000)


class TripCreate(BaseModel):
    route_id: int
    group_size: int = Field(default=1, ge=1, le=50)
    group_members: list[GroupMember] = Field(default_factory=list)
    start_time: UTCDateTime | None = None
    expected_return_time: UTCDateTime
    notes: str | None = Field(default=None, max_length=2000)
    start_now: bool = False
    # Optional token generated on the phone, so an offline-created trip can already be referenced
    # in SMS ("Trip: <token>") and in the Telegram invite link before it reaches the server.
    client_share_token: str | None = Field(default=None, max_length=64)
    emergency_telegram_chat_id: str | None = Field(default=None, max_length=64)
    telegram_username: str | None = Field(default=None, max_length=64)
    share_location_nearby: bool = False
    # None => the route's default checkpoints; [] => no checkpoints.
    checkpoints: list[CheckpointIn] | None = Field(default=None, max_length=20)

    _chat = field_validator("emergency_telegram_chat_id")(classmethod(lambda cls, v: clean_chat_id(v)))
    _user = field_validator("telegram_username")(classmethod(lambda cls, v: clean_tg_username(v)))

    @field_validator("client_share_token")
    @classmethod
    def _token(cls, v: str | None) -> str | None:
        if v is not None and not SHARE_TOKEN_RE.match(v):
            raise ValueError("client_share_token: 12-64 characters A-Z a-z 0-9 _ -")
        return v


class TripUpdate(BaseModel):
    """PATCH /api/trips/{id} (and the `update` sync item). Send "" to clear a text field."""
    emergency_telegram_chat_id: str | None = Field(default=None, max_length=64)
    telegram_username: str | None = Field(default=None, max_length=64)
    share_location_nearby: bool | None = None

    _chat = field_validator("emergency_telegram_chat_id")(classmethod(lambda cls, v: clean_chat_id(v)))
    _user = field_validator("telegram_username")(classmethod(lambda cls, v: clean_tg_username(v)))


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
    emergency_telegram_chat_id: str | None = None
    emergency_contact_linked: bool = False
    telegram_watch_link: str = ""
    telegram_username: str | None = None
    share_location_nearby: bool = False
    checkpoints: list[dict] | None = Field(default_factory=list)
    current_alert_level: int = 0
    escalation: dict[str, Any] = Field(default_factory=dict)
    alerts: list[AlertOut] = Field(default_factory=list)
    created_at: UTCDateTime


class SyncItem(BaseModel):
    idempotency_key: str = Field(min_length=8, max_length=128)
    type: Literal["location", "location_batch", "check_in", "sos", "start", "return", "extend", "cancel", "update"]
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
