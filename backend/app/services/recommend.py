"""Deterministic route recommendation: risk assessment for every route + fit score."""
from __future__ import annotations

import math

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Route
from app.schemas.common import ExperienceLevel, FitnessLevel, Lang
from app.services import risk as risk_service
from app.services import weather as weather_service

_LEVEL_PENALTY = {"low": 0, "moderate": 15, "high": 40, "not_recommended": 100}
_TARGET_DIFF = {"beginner": "easy", "intermediate": "medium", "experienced": "hard"}
_DIFF_I = {"easy": 0, "medium": 1, "hard": 2}

WHY = {
    "fits_time": ("Сиздин убактыңызга туура келет.", "Подходит по времени.", "Fits your available time."),
    "too_long": ("Сиздин убактыңыздан узун.", "Дольше, чем у вас есть времени.", "Longer than the time you have."),
    "matches_level": ("Деңгээлиңизге ылайык.", "Соответствует вашему уровню.", "Matches your level."),
    "below_level": ("Сиз үчүн жеңил — жакшы акклиматизация.", "Для вас лёгкий — хорошая акклиматизация.",
                    "Easy for you — good for acclimatization."),
    "above_level": ("Деңгээлиңизден татаал.", "Сложнее вашего уровня.", "Harder than your level."),
    "lake": ("Кооз тоо көлү.", "Красивое горное озеро.", "Beautiful mountain lake."),
    "hot_springs": ("Ысык булактар.", "Горячие источники.", "Hot springs."),
    "near_bishkek": ("Бишкекке жакын.", "Близко к Бишкеку.", "Close to Bishkek."),
    "yurts": ("Боз үйдө түнөө.", "Ночёвка в юрте.", "Yurt stay."),
}
_FEATURES = {
    "ala-archa-ak-sai-waterfall": ["near_bishkek"],
    "altyn-arashan": ["hot_springs"],
    "son-kul": ["lake", "yurts"],
    "ala-kul-pass-altyn-arashan": ["lake", "hot_springs"],
}
_INTEREST_MAP = {"lake": "lake", "lakes": "lake", "hot_springs": "hot_springs", "springs": "hot_springs",
                 "yurt": "yurts", "yurts": "yurts", "culture": "yurts", "short": "near_bishkek", "city": "near_bishkek"}


class RecommendInput(BaseModel):
    experience_level: ExperienceLevel = "beginner"
    fitness_level: FitnessLevel = "medium"
    days_in_kyrgyzstan: int = Field(default=0, ge=0)
    previous_altitude_experience: bool = False
    has_camping_gear: bool = False
    group_size: int = Field(default=1, ge=1, le=50)
    days_available: float = Field(default=1, gt=0, le=30)
    interests: list[str] = Field(default_factory=list)
    language: Lang = "en"
    use_weather: bool = False
    message: str | None = Field(default=None, max_length=2000, description="Free-text wishes (used by the LLM)")


def recommend(db: Session, inp: RecommendInput) -> list[dict]:
    li = {"ky": 0, "ru": 1, "en": 2}[inp.language]
    out = []
    wanted = {_INTEREST_MAP.get(i.lower().strip(), i.lower().strip()) for i in inp.interests}
    for route in db.scalars(select(Route)):
        wsum = None
        if inp.use_weather:
            sp = route.start_point
            wsum = weather_service.get_weather(sp["lat"], sp["lon"], route.max_altitude_m)["summary"]
        r = risk_service.assess(
            risk_service.RiskInput(
                route_id=route.id, experience_level=inp.experience_level, fitness_level=inp.fitness_level,
                days_in_kyrgyzstan=inp.days_in_kyrgyzstan, previous_altitude_experience=inp.previous_altitude_experience,
                has_camping_gear=inp.has_camping_gear, group_size=inp.group_size, language=inp.language,
                use_weather=inp.use_weather,
            ),
            route=route, weather_summary=wsum,
        )
        score = 100 - _LEVEL_PENALTY[r["level"]]
        why = []
        # conservative: multi-day routes need their full upper estimate (bad weather / slow group)
        need_days = math.ceil(route.duration_hours_max / 24) if route.requires_overnight else 1
        if need_days <= inp.days_available:
            why.append("fits_time")
        else:
            score -= 30
            why.append("too_long")
        gap = _DIFF_I[route.difficulty] - _DIFF_I[_TARGET_DIFF[inp.experience_level]]
        why.append("matches_level" if gap == 0 else "below_level" if gap < 0 else "above_level")
        score -= abs(gap) * 10
        feats = _FEATURES.get(route.slug, [])
        for f in feats:
            if f in wanted:
                score += 10
        why.extend(f for f in feats if f in wanted or not wanted)
        out.append({
            "route_id": route.id, "slug": route.slug, "name": route.name[inp.language], "names": route.name,
            "difficulty": route.difficulty, "max_altitude_m": route.max_altitude_m,
            "duration": route.duration_text[inp.language], "fit_score": max(0, min(100, score)),
            "recommended": r["level"] != "not_recommended",
            "risk": {k: r[k] for k in ("level", "label", "color", "score", "reasons", "recommendations")},
            "why": [WHY[w][li] for w in dict.fromkeys(why)],
            "disclaimer": route.disclaimer,
        })
    out.sort(key=lambda x: (not x["recommended"], -x["fit_score"]))
    return out
