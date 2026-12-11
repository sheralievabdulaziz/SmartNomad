from __future__ import annotations

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.common import ExperienceLevel, FitnessLevel, Lang, UTCDateTime


class UserBase(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    country: str | None = Field(default=None, max_length=80)
    language: Lang = "en"
    experience_level: ExperienceLevel = "beginner"
    fitness_level: FitnessLevel = "medium"
    days_in_kyrgyzstan: int = Field(default=0, ge=0, le=3650)
    previous_altitude_experience: bool = False
    has_camping_gear: bool = False
    emergency_contact_name: str | None = Field(default=None, max_length=120)
    emergency_contact_phone: str | None = Field(default=None, max_length=32)
    medical_info: str | None = Field(default=None, max_length=2000)


PHONE_PATTERN = r"^\+?[0-9 ()-]{5,32}$"
DEVICE_PATTERN = r"^[A-Za-z0-9_.:-]{8,64}$"


class RegisterRequest(UserBase):
    """Passwordless upsert: an existing account with this phone (or device_id) is updated, never a 409."""

    phone: str | None = Field(default=None, min_length=5, max_length=32, pattern=PHONE_PATTERN)
    device_id: str | None = Field(default=None, pattern=DEVICE_PATTERN)
    # Accepted for old app versions and ignored for sign-in.
    password: str | None = Field(default=None, max_length=128)
    pledge_accepted: bool = False


class LoginRequest(BaseModel):
    """Passwordless sign-in by phone or device_id; creates the account when it does not exist yet."""

    phone: str | None = Field(default=None, max_length=32)
    device_id: str | None = Field(default=None, pattern=DEVICE_PATTERN)
    name: str | None = Field(default=None, min_length=1, max_length=120)
    language: Lang | None = None
    password: str | None = Field(default=None, max_length=128)


class UserUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    country: str | None = None
    language: Lang | None = None
    experience_level: ExperienceLevel | None = None
    fitness_level: FitnessLevel | None = None
    days_in_kyrgyzstan: int | None = Field(default=None, ge=0, le=3650)
    previous_altitude_experience: bool | None = None
    has_camping_gear: bool | None = None
    emergency_contact_name: str | None = None
    emergency_contact_phone: str | None = None
    medical_info: str | None = None
    pledge_accepted: bool | None = None


class UserOut(UserBase):
    model_config = ConfigDict(from_attributes=True)

    id: int
    phone: str
    emergency_contact_telegram_linked: bool = False
    telegram_linked: bool = False
    pledge_accepted_at: UTCDateTime | None = None
    created_at: UTCDateTime

    @classmethod
    def from_user(cls, user) -> UserOut:
        out = cls.model_validate(user)
        out.emergency_contact_telegram_linked = bool(user.emergency_contact_telegram_chat_id)
        out.telegram_linked = bool(user.telegram_chat_id)
        if out.phone.startswith("dev:"):  # device-only account: no phone number entered yet
            out.phone = ""
        return out


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user: UserOut
