"""ky / ru / en translation: offline phrasebook first, LLM (if configured) second, glossary last."""
from __future__ import annotations

import difflib
import re

from app.ai.phrasebook import EMERGENCY_KEYWORDS, GLOSSARY, PHRASES

LANGS = ("ky", "ru", "en")
_KY_LETTERS = set("ңөүҢӨҮ")


def detect_language(text: str) -> str:
    if any(ch in _KY_LETTERS for ch in text):
        return "ky"
    if re.search(r"[а-яёА-ЯЁ]", text):
        ky_words = {"мен", "сиз", "кайда", "жок", "барбы", "рахмат", "жардам", "керек", "суу", "жол", "болобу"}
        words = set(re.findall(r"[а-яё]+", text.lower()))
        return "ky" if words & ky_words else "ru"
    return "en"


def _norm(s: str) -> str:
    return re.sub(r"[^\w\s]", "", s.lower()).strip()


def is_emergency(text: str) -> bool:
    t = text.lower()
    return any(k in t for k in EMERGENCY_KEYWORDS)


def match_phrase(text: str) -> tuple[dict | None, float, str | None]:
    n = _norm(text)
    best, best_score, best_lang = None, 0.0, None
    for p in PHRASES:
        for lang in LANGS:
            cand = _norm(p[lang])
            if cand == n:
                return p, 1.0, lang
            score = difflib.SequenceMatcher(None, n, cand).ratio()
            if score > best_score:
                best, best_score, best_lang = p, score, lang
    return (best, best_score, best_lang) if best_score >= 0.8 else (None, best_score, None)


def _glossary(text: str, src: str, tgt: str) -> str:
    idx = {"ky": 0, "ru": 1, "en": 2}
    out = text.lower()
    for entry in sorted(GLOSSARY, key=lambda e: -len(e[idx[src]])):
        out = re.sub(rf"\b{re.escape(entry[idx[src]])}\b", entry[idx[tgt]], out)
    return out


_SUGGEST = [
    (("friend", "друг", "дос"), "friend_help"),
    (("lost", "заблуд", "адаш"), "lost"),
    (("doctor", "врач", "дарыгер", "ambulance", "скорая", "тез жардам"), "need_doctor"),
    (("altitude", "горная", "тоо оору"), "altitude_sickness"),
    (("broken", "injur", "hurt", "bleed", "сломал", "травм", "кровь", "жаракат", "сынды"), "injured"),
    (("police", "полиц", "милиция"), "call_police"),
    (("rescue", "спасат", "куткар"), "call_rescue"),
]


def suggest_emergency_phrase(text: str) -> dict:
    t = text.lower()
    for keys, pid in _SUGGEST:
        if any(k in t for k in keys):
            return next(p for p in PHRASES if p["id"] == pid)
    return PHRASES[0]  # "Help!"


def emergency_phrases() -> list[dict]:
    return [p for p in PHRASES if p["important"]][:6]


def translate(text: str, target_lang: str, source_lang: str | None = None, llm=None) -> dict:
    src = source_lang or detect_language(text)
    phrase, conf, matched_lang = match_phrase(text)
    important = bool(phrase and phrase["important"]) or is_emergency(text)
    result: dict = {
        "text": text, "source_lang": matched_lang or src, "target_lang": target_lang, "important": important,
    }
    if phrase:
        result.update({
            "translation": phrase[target_lang], "engine": "phrasebook", "confidence": round(conf, 2),
            "matched_phrase_id": phrase["id"], "ky": phrase["ky"], "ru": phrase["ru"], "en": phrase["en"],
        })
    else:
        translated = None
        if llm is not None:
            translated = llm.translate(text, src)
        if translated:
            result.update({"engine": "llm", "confidence": None, **{k: translated.get(k) for k in LANGS}})
            result["translation"] = translated.get(target_lang)
        else:
            out = {lang: (text if lang == src else _glossary(text, src, lang)) for lang in LANGS}
            changed = any(out[lang] != text.lower() for lang in LANGS if lang != src)
            result.update({
                "engine": "glossary", "approximate": True, "confidence": round(conf, 2),
                "translation": out[target_lang] if (changed or src == target_lang) else None,
                "ky": out["ky"] if (changed or src == "ky") else None,
                "ru": out["ru"] if (changed or src == "ru") else None,
                "note": "Approximate word-by-word translation (offline). Use the phrasebook for critical phrases."
                if changed else "No offline translation available for this text.",
            })
    if important:
        # Always give both local languages for critical messages.
        if not phrase and result["engine"] != "llm":
            # A half-translated emergency message is dangerous: use the closest verified phrase instead.
            sug = suggest_emergency_phrase(text)
            result["suggested_phrase"] = sug
            result["approximate_word_by_word"] = result.get("translation")
            result["translation"] = text if src == target_lang else sug[target_lang]
            result["ky"] = text if src == "ky" else sug["ky"]
            result["ru"] = text if src == "ru" else sug["ru"]
            result["both_local"] = {"ky": result["ky"], "ru": result["ru"]}
            result["note"] = "No exact offline translation — showing the closest verified emergency phrase."
        else:
            result["both_local"] = {"ky": result.get("ky"), "ru": result.get("ru")}
        if not phrase:
            result["emergency_phrases"] = emergency_phrases()
        result["emergency_number"] = "112"
    return result
