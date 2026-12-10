"""Tools exposed to the LLM (tool calling) — the rule-based engine calls the very same functions."""
from __future__ import annotations

import json

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.ai.translator import translate
from app.models import Route
from app.services import recommend as rec_service
from app.services import risk as risk_service
from app.services import weather as weather_service

TOOLS: list[dict] = [
    {
        "name": "list_routes",
        "description": "List the hiking routes in Kyrgyzstan known to Safe Trek KG with difficulty, max altitude and duration.",
        "input_schema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "get_route_details",
        "description": "Details of one route: description, hazards, water/camp/danger waypoints and no-signal zones.",
        "input_schema": {"type": "object", "properties": {"route_id": {"type": "integer"}},
                         "required": ["route_id"], "additionalProperties": False},
    },
    {
        "name": "assess_risk",
        "description": "Deterministic mountain-risk assessment (low/moderate/high/not_recommended) for a route and a "
                       "tourist profile. Always use this before saying a route is safe for someone.",
        "input_schema": {
            "type": "object",
            "properties": {
                "route_id": {"type": "integer"},
                "experience_level": {"type": "string", "enum": ["beginner", "intermediate", "experienced"]},
                "fitness_level": {"type": "string", "enum": ["low", "medium", "high"]},
                "days_in_kyrgyzstan": {"type": "integer"},
                "previous_altitude_experience": {"type": "boolean"},
                "has_camping_gear": {"type": "boolean"},
                "group_size": {"type": "integer"},
                "use_weather": {"type": "boolean"},
            },
            "required": ["route_id"],
            "additionalProperties": False,
        },
    },
    {
        "name": "get_weather",
        "description": "Weather forecast (Open-Meteo) for a route: temperature, wind, precipitation, sunrise and sunset.",
        "input_schema": {"type": "object", "properties": {"route_id": {"type": "integer"}},
                         "required": ["route_id"], "additionalProperties": False},
    },
    {
        "name": "recommend_routes",
        "description": "Rank all routes for a tourist profile (uses the risk engine).",
        "input_schema": {
            "type": "object",
            "properties": {
                "experience_level": {"type": "string", "enum": ["beginner", "intermediate", "experienced"]},
                "fitness_level": {"type": "string", "enum": ["low", "medium", "high"]},
                "days_in_kyrgyzstan": {"type": "integer"},
                "previous_altitude_experience": {"type": "boolean"},
                "has_camping_gear": {"type": "boolean"},
                "group_size": {"type": "integer"},
                "days_available": {"type": "number"},
                "interests": {"type": "array", "items": {"type": "string"}},
            },
            "additionalProperties": False,
        },
    },
    {
        "name": "translate_phrase",
        "description": "Translate a short phrase between Kyrgyz (ky), Russian (ru) and English (en) using the "
                       "verified offline phrasebook. Emergency phrases return both Kyrgyz and Russian.",
        "input_schema": {
            "type": "object",
            "properties": {"text": {"type": "string"}, "target_lang": {"type": "string", "enum": ["ky", "ru", "en"]}},
            "required": ["text", "target_lang"],
            "additionalProperties": False,
        },
    },
]


def _route(db: Session, route_id) -> Route:
    r = db.get(Route, int(route_id))
    if r is None:
        raise ValueError(f"route {route_id} not found")
    return r


def execute(db: Session, name: str, args: dict, lang: str = "en", profile: dict | None = None) -> dict:
    profile = profile or {}
    if name == "list_routes":
        return {"routes": [
            {"id": r.id, "name": r.name[lang], "difficulty": r.difficulty, "max_altitude_m": r.max_altitude_m,
             "duration": r.duration_text[lang], "requires_overnight": r.requires_overnight, "disclaimer": r.disclaimer}
            for r in db.scalars(select(Route))
        ]}
    if name == "get_route_details":
        r = _route(db, args["route_id"])
        return {
            "id": r.id, "name": r.name[lang], "description": r.description[lang], "region": r.region[lang],
            "difficulty": r.difficulty, "max_altitude_m": r.max_altitude_m, "distance_km": r.distance_km,
            "duration": r.duration_text[lang], "best_season": r.best_season[lang], "hazards": r.hazards[lang],
            "waypoints": [{"type": w["type"], "name": w["name"][lang], "alt": w.get("alt")} for w in r.waypoints],
            "no_signal_zones": [z["name"][lang] for z in r.no_signal_zones], "disclaimer": r.disclaimer,
        }
    if name == "assess_risk":
        r = _route(db, args["route_id"])
        merged = {**{k: v for k, v in profile.items() if k in risk_service.RiskInput.model_fields}, **args}
        merged["language"] = lang
        inp = risk_service.RiskInput.model_validate(merged)
        wsum = None
        if inp.use_weather:
            wsum = weather_service.get_weather(r.start_point["lat"], r.start_point["lon"], r.max_altitude_m)["summary"]
        res = risk_service.assess(inp, route=r, weather_summary=wsum)
        return {k: res[k] for k in ("level", "label", "color", "score", "reasons", "recommendations")}
    if name == "get_weather":
        r = _route(db, args["route_id"])
        w = weather_service.get_weather(r.start_point["lat"], r.start_point["lon"], r.max_altitude_m)
        return {"route": r.name[lang], "source": w["source"], "current": w["current"], "daily": w["daily"][:3],
                "summary": w["summary"]}
    if name == "recommend_routes":
        merged = {**{k: v for k, v in profile.items() if k in rec_service.RecommendInput.model_fields}, **args}
        merged["language"] = lang
        recs = rec_service.recommend(db, rec_service.RecommendInput.model_validate(merged))
        return {"recommendations": [
            {k: x[k] for k in ("route_id", "name", "difficulty", "max_altitude_m", "duration", "fit_score",
                               "recommended", "why")} | {"risk_level": x["risk"]["level"], "risk_label": x["risk"]["label"]}
            for x in recs
        ]}
    if name == "translate_phrase":
        return translate(args["text"], args["target_lang"])
    raise ValueError(f"unknown tool {name}")


def execute_json(db: Session, name: str, args: dict, lang: str, profile: dict | None) -> tuple[str, bool]:
    try:
        return json.dumps(execute(db, name, args, lang, profile), ensure_ascii=False, default=str), False
    except Exception as exc:  # returned to the model as an error tool_result
        return json.dumps({"error": str(exc)}), True
