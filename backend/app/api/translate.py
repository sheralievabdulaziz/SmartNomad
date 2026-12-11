"""Translator: voice (audio -> Gemini speech recognition + translation) and text."""
from __future__ import annotations

import logging

from fastapi import APIRouter, File, Form, HTTPException, UploadFile
from pydantic import BaseModel, Field

from app.ai.llm import LLMError, get_llm, get_speech_engine
from app.ai.translator import LANGS, emergency_phrases, is_emergency, match_phrase, translate
from app.schemas.common import Lang

log = logging.getLogger("safetrek.translate")
router = APIRouter(prefix="/api/translate", tags=["ai"])

MAX_AUDIO_BYTES = 10 * 1024 * 1024
MIME_BY_EXT = {
    "wav": "audio/wav", "m4a": "audio/mp4", "mp4": "audio/mp4", "aac": "audio/aac", "webm": "audio/webm",
    "ogg": "audio/ogg", "oga": "audio/ogg", "opus": "audio/ogg", "mp3": "audio/mp3", "flac": "audio/flac",
}
_MIME_ALIASES = {"audio/x-wav": "audio/wav", "audio/wave": "audio/wav", "audio/m4a": "audio/mp4",
                 "audio/x-m4a": "audio/mp4", "audio/mpeg": "audio/mp3"}


def audio_mime(filename: str | None, content_type: str | None) -> str | None:
    ct = (content_type or "").split(";")[0].strip().lower()
    ct = _MIME_ALIASES.get(ct, ct)
    if ct in MIME_BY_EXT.values():
        return ct
    ext = (filename or "").rsplit(".", 1)[-1].lower() if filename and "." in filename else ""
    return MIME_BY_EXT.get(ext)


def _with_phrasebook(result: dict, target_lang: str) -> dict:
    """A recognised emergency phrase uses the verified phrasebook translation (safer than free MT)."""
    text = result["recognized_text"]
    phrase, conf, lang = match_phrase(text) if text else (None, 0.0, None)
    if phrase:
        result.update(translated_text=phrase[target_lang], matched_phrase_id=phrase["id"],
                      phrasebook={k: phrase[k] for k in LANGS})
        if result["detected_lang"] not in LANGS and lang:
            result["detected_lang"] = lang
    important = bool(phrase and phrase["important"]) or (bool(text) and is_emergency(text))
    result["important"] = important
    if important:
        result["emergency_number"] = "112"
        if not phrase:
            result["emergency_phrases"] = emergency_phrases()
    return result


@router.post("/audio")
async def translate_audio(
    audio: UploadFile = File(..., description="Recorded speech: .wav / .m4a / .webm / .ogg / .mp3"),
    target_lang: Lang = Form(...),
    source_lang: str | None = Form(default=None, description="ky / ru / en, or empty/auto to detect"),
) -> dict:
    mime = audio_mime(audio.filename, audio.content_type)
    if mime is None:
        raise HTTPException(415, "Unsupported audio format: send .wav, .m4a, .webm, .ogg or .mp3")
    data = await audio.read(MAX_AUDIO_BYTES + 1)
    if len(data) > MAX_AUDIO_BYTES:
        raise HTTPException(413, "Audio is too long (max 10 MB)")
    if len(data) < 200:
        raise HTTPException(422, "Audio is empty")
    src = source_lang if source_lang in LANGS else None
    engine = get_speech_engine()
    if engine is None:
        raise HTTPException(503, {"code": "speech_unavailable",
                                  "message": "Voice translation needs a Gemini key in LLM_API_KEY."})
    try:
        res = engine.speech_translate(data, mime, target_lang, src)
    except LLMError as exc:
        log.warning("speech translate failed: %s", exc)
        raise HTTPException(502, {"code": "speech_failed", "message": "Speech service is unavailable, try again."}) from None
    res = {**res, "source_lang": src or res["detected_lang"], "target_lang": target_lang, "engine": "gemini",
           "no_speech": not res["recognized_text"]}
    if res["detected_lang"] == target_lang and res["recognized_text"] and not res["translated_text"]:
        res["translated_text"] = res["recognized_text"]
    return _with_phrasebook(res, target_lang)


class TextTranslateIn(BaseModel):
    text: str = Field(min_length=1, max_length=500)
    target_lang: Lang
    source_lang: Lang | None = None


@router.post("/text")
def translate_text(body: TextTranslateIn) -> dict:
    """Manual input: phrasebook first, Gemini/Claude next, offline glossary last."""
    res = translate(body.text, body.target_lang, body.source_lang, llm=get_llm())
    return {**res, "recognized_text": body.text, "translated_text": res.get("translation"),
            "detected_lang": res.get("source_lang")}
