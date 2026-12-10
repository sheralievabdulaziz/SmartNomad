"""Deterministic mountain-risk assessment (no AI involved — fully explainable).

Levels: low (green) · moderate (yellow) · high (orange) · not_recommended (red).
Hard rules can force a minimum level ("floor"); points from all factors decide the rest.
"""
from __future__ import annotations

from datetime import datetime, timedelta

from pydantic import BaseModel, Field

from app.schemas.common import Difficulty, ExperienceLevel, FitnessLevel, Lang, UTCDateTime
from app.services.sun import KG_TZ, sun_times

LEVELS = ["low", "moderate", "high", "not_recommended"]
COLORS = {"low": "#22c55e", "moderate": "#eab308", "high": "#f97316", "not_recommended": "#ef4444"}
LABELS = {
    "low": {"ky": "Төмөн тобокел", "ru": "Низкий риск", "en": "Low risk"},
    "moderate": {"ky": "Орточо тобокел", "ru": "Умеренный риск", "en": "Moderate risk"},
    "high": {"ky": "Жогорку тобокел", "ru": "Высокий риск", "en": "High risk"},
    "not_recommended": {"ky": "Сунушталбайт", "ru": "Не рекомендуется", "en": "Not recommended"},
}

# code -> (ky, ru, en). `{x}` placeholders are formatted with factor data.
MSG = {
    "beginner_high_no_acclim": (
        "Жаңы баштоочу акклиматизациясыз 3000 м ашык бийиктикке ({alt} м) чыкпашы керек.",
        "Новичку без акклиматизации нельзя подниматься выше 3000 м (маршрут {alt} м).",
        "Beginners without acclimatization must not go above 3000 m (route reaches {alt} m).",
    ),
    "beginner_high": (
        "Жаңы баштоочу үчүн {alt} м бийиктик — гид менен гана барыңыз.",
        "Для новичка высота {alt} м — идите только с гидом.",
        "At {alt} m this route is serious for a beginner — go only with a guide.",
    ),
    "beginner_hard": (
        "Татаал маршрут жаңы баштоочуларга ылайыктуу эмес.",
        "Сложный маршрут не подходит новичкам.",
        "Hard routes are not suitable for beginners.",
    ),
    "rapid_ascent": (
        "Тез көтөрүлүү: Кыргызстанда {days} күн жана бийиктик тажрыйбасы жок — {alt} м коркунучтуу.",
        "Быстрый набор высоты: {days} дн. в Кыргызстане и нет высотного опыта — {alt} м опасно.",
        "Rapid ascent: {days} day(s) in Kyrgyzstan and no altitude experience — {alt} m is dangerous.",
    ),
    "altitude": (
        "Максималдуу бийиктик {alt} м: тоо оорусунун тобокелдиги.",
        "Максимальная высота {alt} м: риск горной болезни.",
        "Maximum altitude {alt} m: risk of altitude sickness.",
    ),
    "acclimatization": (
        "Акклиматизация жетишсиз ({days} күн). 3000 м жогору чыгуудан мурун 2–3 күн көнүгүңүз.",
        "Недостаточная акклиматизация ({days} дн.). Перед подъёмом выше 3000 м нужно 2–3 дня.",
        "Not enough acclimatization ({days} day(s)). Spend 2–3 days adapting before going above 3000 m.",
    ),
    "difficulty": (
        "Маршруттун татаалдыгы: {difficulty}.",
        "Сложность маршрута: {difficulty}.",
        "Route difficulty: {difficulty}.",
    ),
    "experience": (
        "Тажрыйба деңгээли: {experience}.",
        "Уровень опыта: {experience}.",
        "Experience level: {experience}.",
    ),
    "fitness": (
        "Физикалык даярдык төмөн.",
        "Низкая физическая подготовка.",
        "Low fitness level.",
    ),
    "no_gear": (
        "Түнөө керек, бирок чатыр/жабдык жок.",
        "Нужна ночёвка, но нет палатки/снаряжения.",
        "Overnight stay required but no camping gear.",
    ),
    "solo": (
        "Жалгыз барасыз — кырсыкта жардам бере турган эч ким жок.",
        "Вы идёте один — некому помочь при травме.",
        "Going solo — nobody can help if you get injured.",
    ),
    "wind": (
        "Катуу шамал: {wind} км/саат чейин.",
        "Сильный ветер: до {wind} км/ч.",
        "Strong wind: up to {wind} km/h.",
    ),
    "precip": (
        "Жаан-чачын: {precip} мм чейин.",
        "Осадки: до {precip} мм.",
        "Precipitation: up to {precip} mm.",
    ),
    "cold": (
        "Суук: түнкүсүн {temp}°C чейин.",
        "Холод: ночью до {temp}°C.",
        "Cold: down to {temp}°C at night.",
    ),
    "storm": (
        "Коркунучтуу аба ырайы: {desc}.",
        "Опасная погода: {desc}.",
        "Dangerous weather: {desc}.",
    ),
    "late_start": (
        "Кеч башталат: күн батканга ({sunset}) чейин кайтпай калышыңыз мүмкүн.",
        "Поздний старт: можете не успеть вернуться до заката ({sunset}).",
        "Late start: you may not be back before sunset ({sunset}).",
    ),
    "weather_estimate": (
        "Түз прогноз жок — чыгаар алдында аба ырайын текшериңиз.",
        "Нет актуального прогноза — проверьте погоду перед выходом.",
        "No live forecast — check the weather before you go.",
    ),
}

RECS = {
    "acclimatize": ("3000 м жогору чыкканга чейин 2–3 күн акклиматизациялаңыз.",
                    "Проведите 2–3 дня акклиматизации перед подъёмом выше 3000 м.",
                    "Acclimatize for 2–3 days before going above 3000 m."),
    "guide": ("Жергиликтүү гид жалдаңыз.", "Наймите местного гида.", "Hire a local guide."),
    "easier_route": ("Жеңилирээк маршрутту тандаңыз (мисалы, Ала-Арча шаркыратмасы).",
                     "Выберите маршрут попроще (например, водопад Ала-Арча).",
                     "Choose an easier route (e.g. Ala-Archa waterfall)."),
    "gear": ("Чатыр, жылуу уктоочу кап алыңыз же боз үйдү алдын ала брондоңуз.",
             "Возьмите палатку, тёплый спальник или забронируйте юрту.",
             "Bring a tent and warm sleeping bag, or book a yurt in advance."),
    "partner": ("Жалгыз барбаңыз — шерик табыңыз.", "Не ходите в одиночку — найдите напарника.",
                "Do not go alone — find a partner."),
    "early_start": ("Эртең менен эрте (08:00гө чейин) чыгыңыз.", "Выходите рано утром (до 08:00).",
                    "Start early in the morning (before 08:00)."),
    "postpone": ("Аба ырайы жакшырганча сапарды кийинкиге калтырыңыз.",
                 "Перенесите поход до улучшения погоды.", "Postpone the trip until the weather improves."),
    "warm": ("Жылуу кийим, шапка жана кол кап алыңыз.", "Возьмите тёплую одежду, шапку и перчатки.",
             "Bring warm layers, a hat and gloves."),
    "offline": ("Офлайн картаны жүктөп алыңыз жана кайтуу убактысын белгилеңиз.",
                "Скачайте офлайн-карту и укажите время возвращения в приложении.",
                "Download the offline map and set your return time in the app."),
    "altitude_signs": ("Баш оору, жүрөк айлануу болсо — дароо ылдый түшүңүз.",
                       "При головной боли и тошноте — сразу спускайтесь.",
                       "Headache or nausea? Descend immediately."),
}

DIFF_NAMES = {"easy": ("жеңил", "лёгкая", "easy"), "medium": ("орточо", "средняя", "medium"),
              "hard": ("татаал", "сложная", "hard")}
EXP_NAMES = {"beginner": ("жаңы баштоочу", "новичок", "beginner"),
             "intermediate": ("орто", "средний", "intermediate"),
             "experienced": ("тажрыйбалуу", "опытный", "experienced")}
_LI = {"ky": 0, "ru": 1, "en": 2}


class RiskInput(BaseModel):
    route_id: int | None = None
    max_altitude_m: int | None = Field(default=None, ge=0, le=8000)
    difficulty: Difficulty | None = None
    duration_hours: float | None = Field(default=None, gt=0)
    requires_overnight: bool | None = None
    experience_level: ExperienceLevel = "beginner"
    fitness_level: FitnessLevel = "medium"
    days_in_kyrgyzstan: int = Field(default=0, ge=0)
    previous_altitude_experience: bool = False
    has_camping_gear: bool = False
    group_size: int = Field(default=1, ge=1, le=50)
    start_time: UTCDateTime | None = None
    language: Lang = "en"
    use_weather: bool = True
    weather: dict | None = Field(default=None, description="Override: max_wind_kmh, max_precipitation_mm, min_temp_c, worst_weather_code")


def _m(code: str, lang: str, **kw) -> str:
    return MSG[code][_LI[lang]].format(**kw)


def assess(inp: RiskInput, route=None, weather_summary: dict | None = None) -> dict:
    lang = inp.language
    li = _LI[lang]
    alt = inp.max_altitude_m or (route.max_altitude_m if route else 0)
    difficulty = inp.difficulty or (route.difficulty if route else "medium")
    overnight = inp.requires_overnight if inp.requires_overnight is not None else (route.requires_overnight if route else False)
    duration = inp.duration_hours or (route.duration_hours_min if route else 6)
    days = inp.days_in_kyrgyzstan
    exp = inp.experience_level
    acclimatized = days >= 3

    score = 0
    floor = "low"
    reasons: list[dict] = []
    recs: list[str] = []

    def add(code, points, severity, **kw):
        nonlocal score
        score += points
        reasons.append({"code": code, "severity": severity, "points": points, "message": _m(code, lang, **kw)})

    def raise_floor(level):
        nonlocal floor
        if LEVELS.index(level) > LEVELS.index(floor):
            floor = level

    def rec(code):
        if code not in recs:
            recs.append(code)

    # --- hard rules --------------------------------------------------------------------------
    if exp == "beginner" and alt > 3000 and not acclimatized:
        add("beginner_high_no_acclim", 4, "critical", alt=alt)
        raise_floor("not_recommended")
        rec("acclimatize")
        rec("easier_route")
    elif exp == "beginner" and alt > 3000:
        add("beginner_high", 2, "high", alt=alt)
        raise_floor("high" if not inp.previous_altitude_experience else "moderate")
        rec("guide")
    if exp == "beginner" and difficulty == "hard":
        add("beginner_hard", 4, "critical")
        raise_floor("not_recommended")
        rec("easier_route")
    if alt > 3500 and days < 2 and not inp.previous_altitude_experience:
        add("rapid_ascent", 3, "critical", alt=alt, days=days)
        raise_floor("not_recommended")
        rec("acclimatize")
    if overnight and not inp.has_camping_gear:
        add("no_gear", 2, "high")
        raise_floor("not_recommended" if difficulty == "hard" else "high")
        rec("gear")

    # --- scored factors ----------------------------------------------------------------------
    if alt > 3500:
        add("altitude", 3, "high", alt=alt)
    elif alt > 3000:
        add("altitude", 2, "medium", alt=alt)
    elif alt > 2500:
        add("altitude", 1, "low", alt=alt)
    if alt > 3000:
        rec("altitude_signs")
        if not acclimatized and exp != "beginner":
            add("acclimatization", 2, "medium", days=days)
            rec("acclimatize")
    d_pts = {"easy": 0, "medium": 1, "hard": 3}[difficulty]
    if d_pts:
        add("difficulty", d_pts, "medium" if d_pts < 3 else "high", difficulty=DIFF_NAMES[difficulty][li])
    e_pts = {"beginner": 2, "intermediate": 1 if difficulty == "hard" else 0, "experienced": 0}[exp]
    if e_pts:
        add("experience", e_pts, "medium", experience=EXP_NAMES[exp][li])
    if inp.fitness_level == "low":
        add("fitness", 3 if difficulty == "hard" else 2 if difficulty == "medium" else 1, "medium")
    if inp.group_size == 1:
        add("solo", 2 if difficulty == "hard" else 1, "medium")
        rec("partner")
        if difficulty == "hard":
            raise_floor("high")

    # --- weather -------------------------------------------------------------------------------
    w = inp.weather or weather_summary or {}
    if w:
        wind = w.get("max_wind_kmh")
        precip = w.get("max_precipitation_mm")
        tmin = w.get("min_temp_c")
        code = w.get("worst_weather_code")
        if code is not None and code >= 95:
            from app.services.weather import describe

            add("storm", 4, "critical", desc=describe(code)[lang])
            raise_floor("not_recommended")
            rec("postpone")
        elif code is not None and code in (75, 86) and alt > 2500:
            from app.services.weather import describe

            add("storm", 3, "high", desc=describe(code)[lang])
            raise_floor("high")
            rec("postpone")
        if wind is not None:
            if wind >= 70:
                add("wind", 4, "critical", wind=round(wind))
                raise_floor("not_recommended")
                rec("postpone")
            elif wind >= 55:
                add("wind", 2, "high", wind=round(wind))
            elif wind >= 40:
                add("wind", 1, "medium", wind=round(wind))
        if precip is not None:
            if precip >= 15:
                add("precip", 2, "high", precip=round(precip, 1))
            elif precip >= 5:
                add("precip", 1, "medium", precip=round(precip, 1))
        if tmin is not None and (overnight or alt > 3000):
            if tmin <= -15:
                add("cold", 2, "high", temp=round(tmin))
                rec("warm")
            elif tmin <= -5:
                add("cold", 1, "medium", temp=round(tmin))
                rec("warm")
        if w.get("is_estimate"):
            reasons.append({"code": "weather_estimate", "severity": "info", "points": 0,
                            "message": _m("weather_estimate", lang)})

    # --- late start on day hikes ----------------------------------------------------------------
    if inp.start_time and not overnight and route is not None:
        start: datetime = inp.start_time
        sp = route.start_point
        st = sun_times(sp["lat"], sp["lon"], (start + timedelta(hours=6)).date(), sp.get("alt", 0))
        if st["sunset_utc"]:
            sunset = datetime.fromisoformat(st["sunset_utc"].replace("Z", "+00:00")).replace(tzinfo=None)
            if start + timedelta(hours=route.duration_hours_max) > sunset:
                add("late_start", 2, "medium", sunset=st["sunset_local"])
                rec("early_start")

    rec("offline")
    level = "low" if score <= 2 else "moderate" if score <= 5 else "high" if score <= 8 else "not_recommended"
    if LEVELS.index(floor) > LEVELS.index(level):
        level = floor
    reasons.sort(key=lambda r: -r["points"])
    return {
        "level": level,
        "label": LABELS[level][lang],
        "labels": LABELS[level],
        "color": COLORS[level],
        "score": score,
        "reasons": reasons,
        "recommendations": [RECS[c][li] for c in recs],
        "inputs": {
            "route_id": route.id if route else inp.route_id, "max_altitude_m": alt, "difficulty": difficulty,
            "requires_overnight": overnight, "duration_hours": duration, "experience_level": exp,
            "fitness_level": inp.fitness_level, "days_in_kyrgyzstan": days, "acclimatized": acclimatized,
            "group_size": inp.group_size,
        },
        "weather_used": w or None,
        "engine": "deterministic_rules_v1",
        "disclaimer": {
            "ky": "Бул автоматтык баа. Акыркы чечимди өзүңүз кабыл аласыз; гиддер жана жергиликтүү кызматтар менен кеңешиңиз.",
            "ru": "Это автоматическая оценка. Окончательное решение за вами; советуйтесь с гидами и местными службами.",
            "en": "Automated estimate. The final decision is yours; consult guides and local services.",
        }[lang],
    }
