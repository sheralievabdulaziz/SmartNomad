from __future__ import annotations

from datetime import datetime
from typing import Annotated, Literal

from pydantic import AfterValidator, PlainSerializer

from app.utils import iso_utc, to_utc_naive

# Accept any ISO datetime (aware or naive=UTC), store naive UTC, always serialise with "Z".
UTCDateTime = Annotated[datetime, AfterValidator(to_utc_naive), PlainSerializer(iso_utc, return_type=str)]

Lang = Literal["ky", "ru", "en"]
ExperienceLevel = Literal["beginner", "intermediate", "experienced"]
FitnessLevel = Literal["low", "medium", "high"]
Difficulty = Literal["easy", "medium", "hard"]
