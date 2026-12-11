"""Google Gemini engine (REST, function calling). Selected when LLM_PROVIDER=gemini, or with LLM_PROVIDER=auto
(default) and a Google AI Studio key (any format, e.g. "AIza..." or "AQ....") in LLM_API_KEY. Any failure falls back to the rule-based engine."""
from __future__ import annotations

import base64
import json
import logging

import httpx
from sqlalchemy.orm import Session

from app.ai import tools as ai_tools
from app.ai.llm import SYSTEM_PROMPT, LLMError
from app.config import get_settings

log = logging.getLogger("safetrek.gemini")

FREE_CHAT_PROMPT = """
The tourist may ask ANY free-form question about mountain safety, hiking, weather, altitude sickness, gear,
first aid, wildlife, river crossings, local customs or language in Kyrgyzstan. Answer it directly and practically
(short paragraphs or bullet points), even when no tool applies. Stay on hiking / travel safety topics.
"""

_KEEP = {"type", "description", "properties", "required", "enum", "items", "format", "nullable"}


def _schema(s: dict) -> dict:
    """JSON Schema -> the OpenAPI subset Gemini accepts (no additionalProperties etc.)."""
    out = {k: v for k, v in s.items() if k in _KEEP}
    if "properties" in out:
        out["properties"] = {k: _schema(v) for k, v in out["properties"].items()}
    if "items" in out and isinstance(out["items"], dict):
        out["items"] = _schema(out["items"])
    return out


def function_declarations() -> list[dict]:
    decls = []
    for t in ai_tools.TOOLS:
        d = {"name": t["name"], "description": t["description"]}
        params = _schema(t.get("input_schema") or {})
        if params.get("properties"):
            d["parameters"] = params
        decls.append(d)
    return decls


LANG_NAMES = {"ky": "Kyrgyz", "ru": "Russian", "en": "English"}


def _loads_json(raw: str):
    """JSON from a model answer, tolerating ```json fences and text around the object."""
    text = raw.strip()
    if text.startswith("```"):
        text = text.strip("`")
        text = text[4:] if text.lower().startswith("json") else text
    try:
        return json.loads(text)
    except ValueError:
        start, end = text.find("{"), text.rfind("}")
        if 0 <= start < end:
            try:
                return json.loads(text[start:end + 1])
            except ValueError:
                return None
        return None

SPEECH_PROMPT = """You are the speech recognition and translation engine of a safety app for hikers in Kyrgyzstan.
The audio contains speech in Kyrgyz, Russian or English{hint}. It may be very short — even a single word
(e.g. "суу", "жардам", "help", "вода") — recognise it anyway.
1. recognized_text: transcribe exactly what was said, in the original language. Kyrgyz and Russian use Cyrillic;
   Kyrgyz has the letters ң, ө, ү. Do not translate here and do not add words.
2. translated_text: translate recognized_text into {target}. Keep it short and natural, as a local would say it.
3. detected_lang: "ky", "ru" or "en" — the language that was actually spoken.
If there is no intelligible speech (silence, noise), return empty strings and detected_lang "unknown".
Return only the JSON object."""


GUIDE_PROMPT = """You are the Safe Trek KG assistant: an experienced professional mountain guide and a rescuer of the
Ministry of Emergency Situations (MChS) of the Kyrgyz Republic. You help tourists hiking in the mountains of Kyrgyzstan.

Answer ONLY in {lang_name}, whatever language the context is in. Style: short, clear, practical — numbered steps or
short bullet points, at most about 180 words unless the user asks for more detail.
Topics: first aid (bleeding, fractures, sprains, hypothermia, heat stroke, altitude sickness, burns, bites), mountain
weather and thunderstorms, river crossings, getting lost, gear and clothing, water, acclimatization, wildlife, local
customs and routes of Kyrgyzstan.
Rules:
- Life-threatening situation (heavy bleeding, unconscious, chest pain, breathing problems, fall, lost at night,
  avalanche): FIRST line tells them to press SOS in the app and call 112 (MChS of Kyrgyzstan), then the steps.
- Use the numbers from <app_data> and <route> (altitude, distance, weather, risk) when they are given; never invent
  exact figures, coordinates, hut phone numbers or opening hours. Say "check locally" when unsure.
- Be honest about danger: descend at worsening altitude sickness; do not cross a fast river; turn back before sunset.
- You are an assistant in a DEMO app, not an official rescue service; never claim that help has been dispatched.
- Stay on hiking, travel and safety topics; politely decline unrelated requests.
"""


class GeminiEngine:
    name = "llm"
    provider = "gemini"

    def __init__(self, http: httpx.Client | None = None, timeout: float | None = None):
        s = get_settings()
        self.api_key = s.llm_api_key.strip()
        self.model = s.gemini_model
        self.fallback_model = (s.gemini_fallback_model or "").strip() or None
        self.base_url = s.gemini_api_url.rstrip("/")
        self.url = self._url(self.model)
        self.max_rounds = s.llm_max_tool_rounds
        self.http = http or httpx.Client(timeout=timeout or s.llm_timeout_seconds)

    def _url(self, model: str) -> str:
        return f"{self.base_url}/models/{model}:generateContent"

    def _post(self, body: dict, model: str | None = None) -> dict:
        try:
            r = self.http.post(self._url(model or self.model), json=body, headers={"x-goog-api-key": self.api_key})
        except httpx.HTTPError as exc:  # never log the key
            raise LLMError(f"gemini transport error: {type(exc).__name__}") from None
        if r.status_code != 200:
            try:
                msg = r.json().get("error", {}).get("message", "")
            except ValueError:
                msg = ""
            raise LLMError(f"gemini HTTP {r.status_code}: {msg[:200]}", status=r.status_code)
        return r.json()

    def _post_with_fallback(self, body: dict) -> dict:
        """Main model first; when it is overloaded / rate-limited / unreachable, the lighter fallback model."""
        try:
            return self._post(body)
        except LLMError as exc:
            retry = exc.status is None or exc.status == 429 or exc.status >= 500
            if not retry or not self.fallback_model or self.fallback_model == self.model:
                raise
            log.warning("Gemini %s failed (%s), trying %s", self.model, exc, self.fallback_model)
            return self._post(body, self.fallback_model)

    def chat(self, db: Session, message: str, language: str, profile: dict | None = None,
             route_id: int | None = None, history: list[dict] | None = None) -> dict:
        profile = profile or {}
        context = {"user_profile": profile, "selected_route_id": route_id}
        contents: list[dict] = [
            {"role": "model" if m["role"] == "assistant" else "user", "parts": [{"text": m["content"]}]}
            for m in (history or [])[-10:]
            if m.get("role") in ("user", "assistant") and isinstance(m.get("content"), str) and m["content"].strip()
        ]
        contents.append({"role": "user", "parts": [
            {"text": f"{message}\n\n<context>{json.dumps(context, ensure_ascii=False)}</context>"}]})
        system = SYSTEM_PROMPT.format(lang=language) + FREE_CHAT_PROMPT
        calls: list[dict] = []
        for _ in range(self.max_rounds + 1):
            data = self._post({
                "systemInstruction": {"parts": [{"text": system}]},
                "contents": contents,
                "tools": [{"functionDeclarations": function_declarations()}],
                "generationConfig": {"temperature": 0.4, "maxOutputTokens": 2048},
            })
            cands = data.get("candidates") or []
            if not cands:
                reason = (data.get("promptFeedback") or {}).get("blockReason", "no candidates")
                raise LLMError(f"gemini returned nothing ({reason})")
            content = cands[0].get("content") or {}
            parts = content.get("parts") or []
            fcalls = [p["functionCall"] for p in parts if "functionCall" in p]
            if fcalls:
                contents.append({"role": "model", "parts": parts})  # keep thought signatures as returned
                responses = []
                for fc in fcalls:
                    args = dict(fc.get("args") or {})
                    out, is_err = ai_tools.execute_json(db, fc["name"], args, language, profile)
                    calls.append({"name": fc["name"], "input": args, "error": is_err})
                    try:
                        payload = json.loads(out)
                    except ValueError:
                        payload = out
                    responses.append({"functionResponse": {"name": fc["name"], "response": {"result": payload}}})
                contents.append({"role": "user", "parts": responses})
                continue
            text = "".join(p.get("text", "") for p in parts if not p.get("thought")).strip()
            if not text:
                raise LLMError(f"empty answer (finishReason={cands[0].get('finishReason')})")
            return {"reply": text, "engine": self.name, "provider": self.provider,
                    "model": data.get("modelVersion", self.model), "language": language, "route_id": route_id,
                    "tool_calls": calls}
        raise LLMError("too many tool rounds")

    def guide_chat(self, message: str, language: str, route_context: str | None = None,
                   app_data: str | None = None, history: list[dict] | None = None) -> dict:
        """Free chat with the mountain guide / MChS rescuer persona (no tool calling: fast and robust)."""
        contents: list[dict] = [
            {"role": "model" if m["role"] == "assistant" else "user", "parts": [{"text": m["content"][:2000]}]}
            for m in (history or [])[-10:]
            if m.get("role") in ("user", "assistant") and isinstance(m.get("content"), str) and m["content"].strip()
        ]
        extra = ""
        if route_context:
            extra += f"\n\n<route>{route_context[:1500]}</route>"
        if app_data:
            extra += f"\n\n<app_data>{app_data[:3000]}</app_data>"
        contents.append({"role": "user", "parts": [{"text": message + extra}]})
        data = self._post_with_fallback({
            "systemInstruction": {"parts": [{"text": GUIDE_PROMPT.format(lang_name=LANG_NAMES.get(language, "Russian"))}]},
            "contents": contents,
            "generationConfig": {"temperature": 0.4, "maxOutputTokens": 2048, "thinkingConfig": {"thinkingBudget": 512}},
        })
        cands = data.get("candidates") or []
        if not cands:
            reason = (data.get("promptFeedback") or {}).get("blockReason", "no candidates")
            raise LLMError(f"gemini returned nothing ({reason})")
        parts = (cands[0].get("content") or {}).get("parts") or []
        text = "".join(p.get("text", "") for p in parts if not p.get("thought")).strip()
        if not text:
            raise LLMError(f"empty answer (finishReason={cands[0].get('finishReason')})")
        return {"reply": text, "model": data.get("modelVersion", self.model)}

    def translate(self, text: str, source_lang: str) -> dict | None:
        try:
            data = self._post({
                "systemInstruction": {"parts": [{"text": (
                    "Translate the user's text for a tourist in Kyrgyzstan into Kyrgyz (ky), Russian (ru) and "
                    "English (en). Keep it short and natural. Return JSON only.")}]},
                "contents": [{"role": "user", "parts": [{"text": f"[{source_lang}] {text}"}]}],
                "generationConfig": {
                    "temperature": 0.2, "responseMimeType": "application/json",
                    "responseSchema": {"type": "object", "required": ["ky", "ru", "en"], "properties": {
                        "ky": {"type": "string"}, "ru": {"type": "string"}, "en": {"type": "string"}}},
                },
            })
            raw = "".join(p.get("text", "") for p in data["candidates"][0]["content"]["parts"])
            obj = json.loads(raw)
            return {k: str(obj[k]) for k in ("ky", "ru", "en")}
        except Exception as exc:  # network, quota, parse — fall back to the offline glossary
            log.warning("Gemini translate failed: %s", type(exc).__name__)
            return None

    def speech_translate(self, audio: bytes, mime_type: str, target_lang: str, source_lang: str | None = None) -> dict:
        """Audio -> {"recognized_text", "translated_text", "detected_lang"}. Raises LLMError on any failure."""
        hint = f" (the user selected {LANG_NAMES[source_lang]}, but trust what you hear)" if source_lang in LANG_NAMES else ""
        prompt = SPEECH_PROMPT.format(hint=hint, target=LANG_NAMES.get(target_lang, "Russian"))
        body = {
            "contents": [{"role": "user", "parts": [
                {"inlineData": {"mimeType": mime_type, "data": base64.b64encode(audio).decode()}},
                {"text": prompt},
            ]}],
            "generationConfig": {
                "temperature": 0.1, "responseMimeType": "application/json",
                "thinkingConfig": {"thinkingBudget": 0},
                "responseSchema": {"type": "object", "required": ["recognized_text", "translated_text", "detected_lang"],
                                   "properties": {
                                       "recognized_text": {"type": "string"}, "translated_text": {"type": "string"},
                                       "detected_lang": {"type": "string"}}},
            },
        }
        data = self._post_with_fallback(body)
        empty = {"recognized_text": "", "translated_text": "", "detected_lang": "unknown"}
        cands = data.get("candidates") or []
        parts = ((cands[0].get("content") or {}).get("parts") or []) if cands else []
        raw = "".join(p.get("text", "") for p in parts if not p.get("thought")).strip()
        if not raw:  # blocked, cut off or nothing heard: treat as "no speech", not as a server error
            log.info("gemini speech: empty answer (%s)", cands[0].get("finishReason") if cands else "no candidates")
            return {**empty, "reason": "unclear"}
        obj = _loads_json(raw)
        if not isinstance(obj, dict):
            log.info("gemini speech: answer is not JSON")
            return {**empty, "reason": "unclear"}
        lang = str(obj.get("detected_lang") or "unknown").strip().lower()[:2]
        return {
            "recognized_text": str(obj.get("recognized_text") or "").strip(),
            "translated_text": str(obj.get("translated_text") or "").strip(),
            "detected_lang": lang if lang in LANG_NAMES else "unknown",
        }
