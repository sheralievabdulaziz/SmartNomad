from __future__ import annotations

import logging

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.ai.llm import get_llm
from app.ai.rule_engine import RuleBasedEngine
from app.ai.translator import detect_language, translate
from app.database import get_db
from app.models import User
from app.schemas.common import Lang
from app.security.deps import get_optional_user
from app.services import recommend as rec_service

log = logging.getLogger("safetrek.ai")
router = APIRouter(tags=["ai"])
rule_engine = RuleBasedEngine()

PROFILE_FIELDS = ("experience_level", "fitness_level", "days_in_kyrgyzstan", "previous_altitude_experience",
                  "has_camping_gear")


class ChatMessage(BaseModel):
    role: str
    content: str


class ChatIn(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    language: Lang | None = None
    route_id: int | None = None
    profile: dict | None = None
    history: list[ChatMessage] = Field(default_factory=list, max_length=20)


class TranslateIn(BaseModel):
    text: str = Field(min_length=1, max_length=500)
    target_lang: Lang
    source_lang: Lang | None = None


def _profile(user: User | None, override: dict | None) -> dict:
    p = {k: getattr(user, k) for k in PROFILE_FIELDS} if user else {}
    if override:
        p.update({k: v for k, v in override.items() if k in (*PROFILE_FIELDS, "group_size")})
    return p


@router.post("/api/ai/chat")
def chat(body: ChatIn, db: Session = Depends(get_db), user: User | None = Depends(get_optional_user)) -> dict:
    lang = body.language or (user.language if user else None) or detect_language(body.message)
    profile = _profile(user, body.profile)
    llm = get_llm()
    if llm is not None:
        try:
            return llm.chat(db, body.message, lang, profile, body.route_id, [m.model_dump() for m in body.history])
        except Exception as exc:
            log.warning("LLM chat failed, using rule-based fallback: %s", exc)
            res = rule_engine.chat(db, body.message, lang, profile, body.route_id)
            res["fallback_reason"] = f"llm_error: {type(exc).__name__}"
            return res
    res = rule_engine.chat(db, body.message, lang, profile, body.route_id)
    res["fallback_reason"] = "LLM_API_KEY not set"
    return res


@router.post("/api/routes/recommend")
def recommend(
    body: rec_service.RecommendInput, db: Session = Depends(get_db), user: User | None = Depends(get_optional_user)
) -> dict:
    if user is not None:
        # explicit request fields win over the stored profile
        sent = body.model_fields_set
        for k in PROFILE_FIELDS:
            if k not in sent:
                setattr(body, k, getattr(user, k))
        if "language" not in sent:
            body.language = user.language
    recs = rec_service.recommend(db, body)
    out = {"engine": "rule_based", "recommendations": recs, "profile": body.model_dump(exclude={"message"})}
    top = [r for r in recs if r["recommended"]][:2]
    summary = {
        "en": "Best matches: " + ", ".join(r["name"] for r in top) if top else "No route is recommended for this profile yet — acclimatize first or hire a guide.",
        "ru": "Лучше всего подходят: " + ", ".join(r["name"] for r in top) if top else "Пока ни один маршрут не рекомендован — сначала акклиматизация или гид.",
        "ky": "Эң ылайыктуулар: " + ", ".join(r["name"] for r in top) if top else "Азырынча бир да маршрут сунушталбайт — адегенде акклиматизация же гид.",
    }[body.language]
    out["summary"] = summary
    llm = get_llm()
    if llm is not None:
        prompt = (body.message or "Recommend a route for me.") + (
            "\nUse recommend_routes with my profile, then explain the top choices and any not_recommended ones.")
        try:
            res = llm.chat(db, prompt, body.language, body.model_dump(exclude={"message", "language"}))
            out.update(engine="llm", summary=res["reply"], tool_calls=res["tool_calls"])
        except Exception as exc:
            out["fallback_reason"] = f"llm_error: {type(exc).__name__}"
    else:
        out["fallback_reason"] = "LLM_API_KEY not set"
    return out


@router.post("/api/ai/translate")
def translate_endpoint(body: TranslateIn) -> dict:
    return translate(body.text, body.target_lang, body.source_lang, llm=get_llm())
