"""AI assistant chat: Gemini as a mountain guide / MChS rescuer, with the rule-based answer as fallback."""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.ai.llm import LLMError, get_gemini_engine
from app.ai.rule_engine import RuleBasedEngine
from app.ai.translator import detect_language
from app.api.ai import ChatMessage, _profile
from app.database import get_db
from app.models import Route, User
from app.schemas.common import Lang
from app.security.deps import get_optional_user

log = logging.getLogger("safetrek.assistant")
router = APIRouter(prefix="/api/assistant", tags=["ai"])
rule_engine = RuleBasedEngine()

# Structured parts of the rule-based answer the app renders as cards (route recommendation, risk, SOS button).
CARD_KEYS = ("recommendations", "risk", "show_sos_button", "translation")


class AssistantChatIn(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    lang: Lang | None = None
    # Free text such as the selected route's name, or an object {"name": ..., "route_id": ...}.
    route_context: str | dict | None = None
    route_id: int | None = None
    history: list[ChatMessage] = Field(default_factory=list, max_length=20)
    profile: dict | None = None


def _route_context(db: Session, body: AssistantChatIn) -> tuple[int | None, str | None]:
    ctx = body.route_context
    route_id = body.route_id
    text = None
    if isinstance(ctx, dict):
        route_id = route_id or (ctx.get("route_id") if isinstance(ctx.get("route_id"), int) else None)
        text = str(ctx.get("name") or "").strip() or None
    elif isinstance(ctx, str):
        text = ctx.strip()[:300] or None
    route = db.get(Route, route_id) if route_id else None
    if route is not None:
        name = route.name.get(body.lang or "ru") if isinstance(route.name, dict) else str(route.name)
        text = (f"{name or text}: difficulty {route.difficulty}, max altitude {route.max_altitude_m} m, "
                f"distance {route.distance_km} km, {route.duration_hours_min:g}–{route.duration_hours_max:g} h")
    return (route.id if route is not None else None), text


@router.post("/chat")
def assistant_chat(body: AssistantChatIn, db: Session = Depends(get_db),
                   user: User | None = Depends(get_optional_user)) -> dict:
    lang = body.lang or (user.language if user else None) or detect_language(body.message)
    route_id, route_text = _route_context(db, body)
    profile = _profile(user, body.profile)
    # Facts from the app's own data (weather, risk, recommendations) ground the model's answer.
    rule = rule_engine.chat(db, body.message, lang, profile, route_id)
    cards = {k: rule[k] for k in CARD_KEYS if k in rule}
    base = {"language": lang, "route_id": rule.get("route_id") or route_id, "route_context": route_text,
            "intent": rule.get("intent"), **cards}
    engine = get_gemini_engine()
    if engine is not None:
        try:
            res = engine.guide_chat(body.message, lang, route_text, rule.get("reply"),
                                    [m.model_dump() for m in body.history])
            return {**base, "reply": res["reply"], "engine": "gemini", "provider": "gemini",
                    "model": res["model"], "source": "Gemini AI"}
        except LLMError as exc:
            log.warning("assistant: Gemini failed, using the offline knowledge base: %s", exc)
            reason = f"llm_error: {exc}"[:200]
    else:
        reason = "LLM_API_KEY not set"
    return {**base, "reply": rule["reply"], "engine": "rule_based", "source": "offline_kb", "fallback_reason": reason}
