"""Claude (Anthropic API) engine with tool calling. Used only when LLM_API_KEY is set; any failure
falls back to the rule-based engine, so the assistant always answers."""
from __future__ import annotations

import json
import logging

from sqlalchemy.orm import Session

from app.ai import tools as ai_tools
from app.config import get_settings

log = logging.getLogger("safetrek.llm")

SYSTEM_PROMPT = """You are the Safe Trek KG assistant — a safety-first hiking assistant for tourists in the mountains \
of Kyrgyzstan. Slogan: "Explore Kyrgyzstan. Stay Safe. Stay Connected."

How you work:
- Ground every factual answer about routes, risk, weather, sunset and translations in the tools; do not guess numbers.
- Before calling a route suitable or safe for someone, call assess_risk with their profile and repeat its level honestly.
  Never soften a "not_recommended" result. Beginners without acclimatization must not go above 3000 m.
- Routes in this app are DEMO ROUTES — NOT FOR REAL NAVIGATION; never present their coordinates as a verified track.
- For emergencies: tell the user to press SOS in the app and call 112, stay put and keep warm, and give the key phrase
  in Kyrgyz and Russian (use translate_phrase).
- You are not connected to official rescue services; never claim that help has been dispatched.
- Answer in the user's language ({lang}: ky = Kyrgyz, ru = Russian, en = English). Be concise and practical.
"""

FALLBACK_BETA = "server-side-fallback-2026-07-01"


class LLMError(RuntimeError):
    def __init__(self, message: str = "", status: int | None = None):
        super().__init__(message)
        self.status = status  # upstream HTTP status (None: transport error / bad answer)


class ClaudeEngine:
    name = "llm"

    def __init__(self, client=None):
        s = get_settings()
        if client is None:
            import anthropic

            client = anthropic.Anthropic(api_key=s.llm_api_key, timeout=s.llm_timeout_seconds, max_retries=1)
        self.client = client
        self.model = s.llm_model
        self.max_rounds = s.llm_max_tool_rounds

    def _create(self, **kw):
        # Server-side fallbacks re-run a declined request on a fallback model inside the same call.
        return self.client.beta.messages.create(
            model=self.model, max_tokens=4096, betas=[FALLBACK_BETA], fallbacks="default",
            output_config={"effort": "low"}, **kw,
        )

    def chat(self, db: Session, message: str, language: str, profile: dict | None = None,
             route_id: int | None = None, history: list[dict] | None = None) -> dict:
        profile = profile or {}
        context = {"user_profile": profile, "selected_route_id": route_id}
        messages: list[dict] = [
            {"role": m["role"], "content": m["content"]}
            for m in (history or [])[-10:]
            if m.get("role") in ("user", "assistant") and isinstance(m.get("content"), str) and m["content"].strip()
        ]
        messages.append({"role": "user", "content": f"{message}\n\n<context>{json.dumps(context, ensure_ascii=False)}</context>"})
        calls: list[dict] = []
        for _ in range(self.max_rounds + 1):
            resp = self._create(system=SYSTEM_PROMPT.format(lang=language), tools=ai_tools.TOOLS, messages=messages)
            if resp.stop_reason == "refusal":
                raise LLMError("model declined the request")
            if resp.stop_reason == "tool_use":
                messages.append({"role": "assistant", "content": resp.content})
                results = []
                for block in resp.content:
                    if block.type != "tool_use":
                        continue
                    out, is_err = ai_tools.execute_json(db, block.name, dict(block.input or {}), language, profile)
                    calls.append({"name": block.name, "input": dict(block.input or {}), "error": is_err})
                    results.append({"type": "tool_result", "tool_use_id": block.id, "content": out, "is_error": is_err})
                messages.append({"role": "user", "content": results})
                continue
            if resp.stop_reason == "pause_turn":
                messages.append({"role": "assistant", "content": resp.content})
                continue
            text = "".join(getattr(b, "text", "") for b in resp.content if b.type == "text").strip()
            if not text:
                raise LLMError(f"empty answer (stop_reason={resp.stop_reason})")
            return {"reply": text, "engine": self.name, "provider": "anthropic",
                    "model": getattr(resp, "model", self.model),
                    "language": language, "route_id": route_id, "tool_calls": calls}
        raise LLMError("too many tool rounds")

    def translate(self, text: str, source_lang: str) -> dict | None:
        try:
            resp = self.client.messages.create(
                model=self.model, max_tokens=1024, output_config={
                    "effort": "low",
                    "format": {"type": "json_schema", "schema": {
                        "type": "object", "additionalProperties": False, "required": ["ky", "ru", "en"],
                        "properties": {"ky": {"type": "string"}, "ru": {"type": "string"}, "en": {"type": "string"}},
                    }},
                },
                system="Translate the user's text for a tourist in Kyrgyzstan into Kyrgyz (ky), Russian (ru) and "
                       "English (en). Keep it short and natural. Return JSON only.",
                messages=[{"role": "user", "content": f"[{source_lang}] {text}"}],
            )
            if resp.stop_reason == "refusal":
                return None
            raw = "".join(getattr(b, "text", "") for b in resp.content if b.type == "text")
            data = json.loads(raw)
            return {k: str(data[k]) for k in ("ky", "ru", "en")}
        except Exception as exc:  # network, auth, parse — fall back to offline glossary
            log.warning("LLM translate failed: %s", type(exc).__name__)
            return None


_engine = None


def get_llm():
    """Returns the LLM engine (Claude or Gemini) or None when no key is configured (rule-based mode)."""
    global _engine
    s = get_settings()
    provider = s.effective_llm_provider
    if not s.llm_enabled or provider not in ("anthropic", "gemini"):
        return None
    if _engine is None:
        try:
            if provider == "gemini":
                from app.ai.gemini import GeminiEngine

                _engine = GeminiEngine()
            else:
                _engine = ClaudeEngine()
        except Exception as exc:  # SDK missing / bad config
            log.warning("LLM unavailable: %s", exc)
            return None
    return _engine


_speech_engine = None


def get_speech_engine():
    """Gemini engine for audio (speech -> text -> translation), or None when Gemini is not configured.
    Claude does not take audio input, so LLM_PROVIDER=anthropic disables voice translation on the server."""
    global _speech_engine
    s = get_settings()
    if not s.llm_enabled or s.effective_llm_provider != "gemini":
        return None
    if _speech_engine is None:
        from app.ai.gemini import GeminiEngine

        _speech_engine = GeminiEngine(timeout=max(60.0, float(s.llm_timeout_seconds)))
    return _speech_engine


def get_gemini_engine():
    """The Gemini engine used for the guide chat and voice translation (None without a Gemini key)."""
    return get_speech_engine()


def set_speech_engine(engine) -> None:
    """Test hook."""
    global _speech_engine
    _speech_engine = engine


def set_llm(engine) -> None:
    """Test hook."""
    global _engine
    _engine = engine
