"""Seed data: 12 hiking routes across Kyrgyzstan (ky / ru / en).

IMPORTANT: The geometry below is an APPROXIMATE, hand-drawn sketch built from a
few key points (trailhead, camps, passes, lakes). It is NOT a surveyed GPX track.
Every route is therefore flagged ``is_demo_route=True`` and carries the
disclaimer ``DEMO ROUTE — NOT FOR REAL NAVIGATION``. Replace ``vertices`` with a
verified GPX track before using the app for real navigation.
"""
from __future__ import annotations

import math

from app.utils import haversine_km

DISCLAIMER = "DEMO ROUTE — NOT FOR REAL NAVIGATION"


def _t(ky: str, ru: str, en: str) -> dict:
    return {"ky": ky, "ru": ru, "en": en}


def _circle(lat: float, lon: float, radius_km: float, n: int = 16) -> list[list[float]]:
    pts = []
    for i in range(n + 1):
        a = 2 * math.pi * i / n
        dlat = (radius_km / 111.0) * math.cos(a)
        dlon = (radius_km / (111.0 * math.cos(math.radians(lat)))) * math.sin(a)
        pts.append([round(lon + dlon, 6), round(lat + dlat, 6)])
    return pts


def _densify(vertices: list[tuple], step_km: float = 0.25) -> list[tuple[float, float, float]]:
    """Linear interpolation between key vertices -> smoother line and profile."""
    out: list[tuple[float, float, float]] = []
    for (la1, lo1, al1, *_), (la2, lo2, al2, *_) in zip(vertices, vertices[1:], strict=False):
        d = haversine_km(la1, lo1, la2, lo2)
        n = max(1, int(d / step_km))
        for i in range(n):
            f = i / n
            out.append((la1 + (la2 - la1) * f, lo1 + (lo2 - lo1) * f, al1 + (al2 - al1) * f))
    la, lo, al, *_ = vertices[-1]
    out.append((la, lo, al))
    return out


def build_route(spec: dict) -> dict:
    v = spec["vertices"]
    one_way = sum(haversine_km(a[0], a[1], b[0], b[1]) for a, b in zip(v, v[1:], strict=False))
    # short walks get a finer step so the line and the elevation profile stay smooth (>= ~20 points)
    pts = _densify(v, step_km=max(0.05, min(0.25, one_way / 20)))
    coords = [[round(lo, 6), round(la, 6), round(al)] for la, lo, al in pts]
    profile, dist, gain = [], 0.0, 0.0
    for i, (la, lo, al) in enumerate(pts):
        if i:
            pla, plo, pal = pts[i - 1]
            dist += haversine_km(pla, plo, la, lo)
            gain += max(0.0, al - pal)
        profile.append({"distance_km": round(dist, 3), "altitude_m": round(al)})
    lons = [c[0] for c in coords]
    lats = [c[1] for c in coords]
    bbox = [min(lons) - 0.01, min(lats) - 0.01, max(lons) + 0.01, max(lats) + 0.01]

    waypoints = []
    for i, wp in enumerate(spec["waypoints"]):
        waypoints.append({"id": f"{spec['slug']}-wp{i + 1}", **wp})
    zones = []
    for i, z in enumerate(spec["no_signal_zones"]):
        zones.append(
            {
                "id": f"{spec['slug']}-ns{i + 1}",
                "name": z["name"],
                "note": z.get("note"),
                "center": {"lat": z["lat"], "lon": z["lon"]},
                "radius_km": z["radius_km"],
                "polygon": _circle(z["lat"], z["lon"], z["radius_km"]),
            }
        )

    features = [
        {
            "type": "Feature",
            "properties": {"kind": "route", "slug": spec["slug"], "disclaimer": DISCLAIMER},
            "geometry": {"type": "LineString", "coordinates": coords},
        }
    ]
    for wp in waypoints:
        features.append(
            {
                "type": "Feature",
                "properties": {"kind": "waypoint", "id": wp["id"], "type": wp["type"], "name": wp["name"]},
                "geometry": {"type": "Point", "coordinates": [wp["lon"], wp["lat"], wp.get("alt")]},
            }
        )
    for z in zones:
        features.append(
            {
                "type": "Feature",
                "properties": {"kind": "no_signal", "id": z["id"], "name": z["name"]},
                "geometry": {"type": "Polygon", "coordinates": [z["polygon"]]},
            }
        )

    checkpoints = [
        {"id": f"{spec['slug']}-cp{i + 1}", "radius_m": 300, "status": "pending", **cp}
        for i, cp in enumerate(spec.get("checkpoints", []))
    ]
    first, last = spec["vertices"][0], spec["vertices"][-1]
    altitudes = [p[2] for p in pts]
    return {
        "slug": spec["slug"],
        "name": spec["name"],
        "description": spec["description"],
        "region": spec["region"],
        "difficulty": spec["difficulty"],
        "max_altitude_m": int(max(altitudes)),
        "start_altitude_m": int(first[2]),
        "distance_km": round(dist * (2 if spec.get("out_and_back") else 1), 1),
        "elevation_gain_m": int(gain),
        "duration_hours_min": spec["duration_hours"][0],
        "duration_hours_max": spec["duration_hours"][1],
        "duration_text": spec["duration_text"],
        "requires_overnight": spec["requires_overnight"],
        "best_season": spec["best_season"],
        "start_point": {"lat": first[0], "lon": first[1], "alt": first[2]},
        "end_point": {"lat": last[0], "lon": last[1], "alt": last[2]},
        "bbox": [round(b, 5) for b in bbox],
        "geojson": {"type": "FeatureCollection", "features": features},
        "elevation_profile": profile,
        "waypoints": waypoints,
        "no_signal_zones": zones,
        "checkpoints": checkpoints,
        "hazards": spec["hazards"],
        "is_demo_route": True,
        "data_source": DISCLAIMER + " — approximate sketch from key points, no verified GPX",
    }


ROUTE_SPECS: list[dict] = [
    {
        "slug": "ala-archa-ak-sai-waterfall",
        "name": _t("Ала-Арча: Ак-Сай шаркыратмасы жана Рацек алачыгы", "Ала-Арча: водопад Ак-Сай и хижина Рацека",
                   "Ala-Archa: Ak-Sai Waterfall & Ratsek Hut"),
        "region": _t("Чүй облусу, Ала-Арча улуттук паркы", "Чуйская область, нацпарк Ала-Арча",
                     "Chuy Region, Ala-Archa National Park"),
        "description": _t(
            "Бишкекке жакын эң популярдуу жол: альплагерден Ак-Сай капчыгайы менен шаркыратмага жана 3370 м бийиктиктеги "
            "Рацек алачыгына чейин.",
            "Самый популярный маршрут рядом с Бишкеком: от альплагеря по ущелью Ак-Сай к водопаду и хижине Рацека (3370 м).",
            "The classic hike near Bishkek: from the alpine camp up the Ak-Sai gorge to the waterfall and Ratsek hut (3370 m).",
        ),
        "difficulty": "medium",
        "out_and_back": True,
        "duration_hours": (6, 8),
        "duration_text": _t("6–8 саат (баруу-келүү)", "6–8 часов (туда-обратно)", "6–8 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Июнь – сентябрь", "Июнь – сентябрь", "June – September"),
        "vertices": [
            (42.5644, 74.4814, 2150),
            (42.5600, 74.4860, 2300),
            (42.5545, 74.4915, 2500),
            (42.5490, 74.4960, 2700),
            (42.5420, 74.5005, 2950),
            (42.5365, 74.5035, 3150),
            (42.5310, 74.5055, 3280),
            (42.5262, 74.5068, 3370),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.5644, "lon": 74.4814, "alt": 2150,
             "name": _t("Альплагер (баштоо)", "Альплагерь (старт)", "Alpine camp (start)")},
            {"type": "water", "lat": 42.5600, "lon": 74.4860, "alt": 2300,
             "name": _t("Булак", "Родник", "Spring"),
             "note": _t("Сууну кайнатыңыз же чыпкалаңыз", "Воду кипятить или фильтровать", "Boil or filter water")},
            {"type": "danger", "lat": 42.5490, "lon": 74.4960, "alt": 2700,
             "name": _t("Таш кулоо коркунучу", "Камнепадоопасный участок", "Rockfall zone"),
             "note": _t("Токтобой өтүңүз", "Проходить без остановок", "Pass without stopping")},
            {"type": "viewpoint", "lat": 42.5365, "lon": 74.5035, "alt": 3150,
             "name": _t("Ак-Сай шаркыратмасы", "Водопад Ак-Сай", "Ak-Sai waterfall")},
            {"type": "camp", "lat": 42.5262, "lon": 74.5068, "alt": 3370,
             "name": _t("Рацек алачыгы", "Хижина Рацека", "Ratsek hut")},
        ],
        "no_signal_zones": [
            {"lat": 42.5330, "lon": 74.5050, "radius_km": 1.0,
             "name": _t("Шаркыратма жана алачыкта байланыш жок", "Нет связи у водопада и хижины",
                        "No signal at the waterfall and the hut")},
        ],
        "checkpoints": [
            {"name": _t("Булак", "Родник", "Spring"), "lat": 42.5600, "lon": 74.4860,
             "expected_minutes_from_start": 40, "has_signal": True},
            {"name": _t("Таш кулоо зонасы", "Камнепадный участок", "Rockfall zone"), "lat": 42.5490, "lon": 74.4960,
             "expected_minutes_from_start": 110, "has_signal": True},
            {"name": _t("Ак-Сай шаркыратмасы", "Водопад Ак-Сай", "Ak-Sai waterfall"), "lat": 42.5365,
             "lon": 74.5035, "expected_minutes_from_start": 190, "has_signal": False},
            {"name": _t("Рацек алачыгы", "Хижина Рацека", "Ratsek hut"), "lat": 42.5262,
             "lon": 74.5068, "expected_minutes_from_start": 250, "has_signal": False},
        ],
        "hazards": {
            "ky": ["Таш кулоо", "Тез өзгөргөн аба ырайы", "Тайгак таштар", "3000 м жогору бийиктик"],
            "ru": ["Камнепад", "Быстрая смена погоды", "Скользкие камни у водопада", "Высота выше 3000 м"],
            "en": ["Rockfall", "Rapid weather changes", "Slippery rocks near the waterfall", "Altitude above 3000 m"],
        },
    },
    {
        "slug": "altyn-arashan",
        "name": _t("Алтын-Арашан", "Алтын-Арашан", "Altyn-Arashan"),
        "region": _t("Ысык-Көл облусу, Каракол жанында", "Иссык-Кульская область, рядом с Караколом",
                     "Issyk-Kul Region, near Karakol"),
        "description": _t(
            "Ак-Суу айылынан Арашан өрөөнү аркылуу ысык булактарга чейин. Түнөө менен 1–2 күн.",
            "От села Ак-Суу по долине Арашан к горячим источникам. 1–2 дня с ночёвкой.",
            "From Ak-Suu village up the Arashan valley to the hot springs. 1–2 days with an overnight stay.",
        ),
        "difficulty": "medium",
        "duration_hours": (8, 30),
        "duration_text": _t("1–2 күн", "1–2 дня", "1–2 days"),
        "requires_overnight": True,
        "best_season": _t("Июнь – сентябрь", "Июнь – сентябрь", "June – September"),
        "vertices": [
            (42.4958, 78.5565, 1900),
            (42.4760, 78.5640, 2000),
            (42.4520, 78.5760, 2150),
            (42.4250, 78.5880, 2300),
            (42.4020, 78.6010, 2480),
            (42.3810, 78.6120, 2600),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.4958, "lon": 78.5565, "alt": 1900,
             "name": _t("Ак-Суу (баштоо)", "Ак-Суу (старт)", "Ak-Suu (start)")},
            {"type": "water", "lat": 42.4520, "lon": 78.5760, "alt": 2150,
             "name": _t("Дарыя жээги", "Берег реки", "River bank")},
            {"type": "danger", "lat": 42.4250, "lon": 78.5880, "alt": 2300,
             "name": _t("Жол тайгак, суу кечүү", "Скользкая тропа, брод", "Slippery trail, river crossing"),
             "note": _t("Жамгырдан кийин этият болуңуз", "Осторожно после дождя", "Careful after rain")},
            {"type": "camp", "lat": 42.3810, "lon": 78.6120, "alt": 2600,
             "name": _t("Алтын-Арашан ысык булактары / лагерь", "Горячие источники Алтын-Арашан / лагерь",
                        "Altyn-Arashan hot springs / camp")},
        ],
        "no_signal_zones": [
            {"lat": 42.4100, "lon": 78.5960, "radius_km": 2.5,
             "name": _t("Өрөөндө байланыш жок", "Нет связи в долине", "No signal in the valley")},
        ],
        "checkpoints": [
            {"name": _t("Булак", "Родник", "Spring"), "lat": 42.4520, "lon": 78.5760,
             "expected_minutes_from_start": 120, "has_signal": True},
            {"name": _t("Алтын-Арашан лагери", "Лагерь Алтын-Арашан", "Altyn-Arashan camp"), "lat": 42.3810,
             "lon": 78.6120, "expected_minutes_from_start": 360, "has_signal": True},
        ],
        "hazards": {
            "ky": ["Дарыя кечүү", "Жамгырда тайгак жол", "Түнкүсүн суук"],
            "ru": ["Броды", "Скользкая тропа в дождь", "Холодные ночи"],
            "en": ["River crossings", "Slippery trail when wet", "Cold nights"],
        },
    },
    {
        "slug": "son-kul",
        "name": _t("Калмак-Ашуу ашуусу аркылуу Соң-Көл", "Озеро Сон-Куль через перевал Калмак-Ашуу",
                   "Son-Kul Lake via Kalmak-Ashuu Pass"),
        "region": _t("Нарын облусу, Кочкор району", "Нарынская область, Кочкорский район", "Naryn Region, Kochkor district"),
        "description": _t(
            "Сары-Булак тараптан Калмак-Ашуу ашуусу (~3446 м) аркылуу Соң-Көлдүн жайлоолоруна. Боз үйдө түнөө.",
            "Со стороны Сары-Булака через перевал Калмак-Ашуу (~3446 м) к джайлоо озера Сон-Куль. Ночёвка в юрте.",
            "From the Sary-Bulak side over Kalmak-Ashuu pass (~3446 m) to the pastures of Son-Kul. Overnight in a yurt.",
        ),
        "difficulty": "medium",
        "duration_hours": (12, 36),
        "duration_text": _t("2 күн", "2 дня", "2 days"),
        "requires_overnight": True,
        "best_season": _t("Июнь – август", "Июнь – август", "June – August"),
        "vertices": [
            (42.0700, 75.3350, 2450),
            (42.0480, 75.3150, 2750),
            (42.0250, 75.2950, 3050),
            (42.0050, 75.2780, 3300),
            (41.9950, 75.2700, 3446),
            (41.9750, 75.2550, 3250),
            (41.9500, 75.2400, 3100),
            (41.9250, 75.2250, 3016),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.0700, "lon": 75.3350, "alt": 2450,
             "name": _t("Сары-Булак жолу (баштоо)", "Дорога от Сары-Булака (старт)", "Sary-Bulak road (start)")},
            {"type": "water", "lat": 42.0480, "lon": 75.3150, "alt": 2750,
             "name": _t("Суу агымы", "Ручей", "Stream")},
            {"type": "camp", "lat": 42.0250, "lon": 75.2950, "alt": 3050,
             "name": _t("Жайлоодо түнөө", "Ночёвка на джайлоо", "Pasture camp")},
            {"type": "danger", "lat": 41.9950, "lon": 75.2700, "alt": 3446,
             "name": _t("Калмак-Ашуу ~3446 м: шамал, тоо оорусу", "Перевал Калмак-Ашуу ~3446 м: ветер, горная болезнь",
                        "Kalmak-Ashuu pass ~3446 m: wind, altitude sickness")},
            {"type": "camp", "lat": 41.9250, "lon": 75.2250, "alt": 3016,
             "name": _t("Соң-Көл боз үй лагери", "Юрточный лагерь Сон-Куль", "Son-Kul yurt camp")},
        ],
        "no_signal_zones": [
            {"lat": 41.9950, "lon": 75.2700, "radius_km": 4.0,
             "name": _t("Ашууда байланыш жок", "Нет связи на перевале", "No signal on the pass")},
            {"lat": 41.9300, "lon": 75.2300, "radius_km": 3.0,
             "name": _t("Көл жээгинде байланыш начар", "Слабая связь на берегу", "Weak/no signal at the lake")},
        ],
        "checkpoints": [
            {"name": _t("Суу агымы", "Ручей", "Stream"), "lat": 42.0480, "lon": 75.3150,
             "expected_minutes_from_start": 100, "has_signal": True},
            {"name": _t("Жайлоодогу лагерь", "Лагерь на джайлоо", "Pasture camp"), "lat": 42.0250, "lon": 75.2950,
             "expected_minutes_from_start": 210, "has_signal": True},
            {"name": _t("Соң-Көл жээги", "Берег Сон-Куля", "Son-Kul shore"), "lat": 41.9250, "lon": 75.2250,
             "expected_minutes_from_start": 600, "has_signal": False},
        ],
        "hazards": {
            "ky": ["Бийиктик >3000 м", "Күчтүү шамал", "Чагылган", "Түнкүсүн 0°C төмөн"],
            "ru": ["Высота >3000 м", "Сильный ветер", "Грозы", "Ночью ниже 0°C"],
            "en": ["Altitude >3000 m", "Strong wind", "Thunderstorms", "Sub-zero nights"],
        },
    },
    {
        "slug": "ala-kul-pass-altyn-arashan",
        "name": _t("Телети ашуусу аркылуу Ала-Көл", "Озеро Ала-Куль через перевал Телеты",
                   "Ala-Kul Lake via Teleti Pass"),
        "region": _t("Ысык-Көл облусу, Каракол улуттук паркы", "Иссык-Кульская область, Каракольский нацпарк",
                     "Issyk-Kul Region, Karakol National Park"),
        "description": _t(
            "Каракол жанынан Телети өрөөнү, Телети ашуусу (~3759 м) аркылуу Ала-Көлгө, андан Ала-Көл ашуусу (~3860 м) "
            "менен Алтын-Арашанга түшүү. Тажрыйбалуу туристтер үчүн.",
            "Из-под Каракола по долине Телеты, через перевал Телеты (~3759 м) к озеру Ала-Куль и через перевал Ала-Куль "
            "(~3860 м) вниз в Алтын-Арашан. Для опытных.",
            "From near Karakol up the Teleti valley, over Teleti pass (~3759 m) to Ala-Kul lake, then over Ala-Kul pass "
            "(~3860 m) down to Altyn-Arashan. Experienced hikers only.",
        ),
        "difficulty": "hard",
        "duration_hours": (20, 72),
        "duration_text": _t("2–3 күн", "2–3 дня", "2–3 days"),
        "requires_overnight": True,
        "best_season": _t("Июль – сентябрь", "Июль – сентябрь", "July – September"),
        "vertices": [
            (42.4350, 78.3420, 2150),
            (42.4050, 78.3580, 2550),
            (42.3800, 78.3750, 3050),
            (42.3650, 78.4000, 3759),
            (42.3700, 78.4400, 3150),
            (42.3800, 78.4800, 2850),
            (42.3550, 78.5050, 3150),
            (42.3340, 78.5200, 3450),
            (42.3200, 78.5420, 3550),
            (42.3270, 78.5650, 3860),
            (42.3400, 78.5850, 3500),
            (42.3600, 78.6000, 3000),
            (42.3810, 78.6120, 2600),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.4350, "lon": 78.3420, "alt": 2150,
             "name": _t("Телети өрөөнү (баштоо)", "Долина Телеты (старт)", "Teleti valley (start)")},
            {"type": "water", "lat": 42.4050, "lon": 78.3580, "alt": 2550,
             "name": _t("Суу булагы", "Источник воды", "Water source")},
            {"type": "danger", "lat": 42.3650, "lon": 78.4000, "alt": 3759,
             "name": _t("Телети ашуусу ~3759 м: тик, таш кулоо", "Перевал Телеты ~3759 м: крутой, осыпи",
                        "Teleti pass ~3759 m: steep, scree")},
            {"type": "camp", "lat": 42.3800, "lon": 78.4800, "alt": 2850,
             "name": _t("Сирота лагери", "Лагерь Сирота", "Sirota camp")},
            {"type": "camp", "lat": 42.3200, "lon": 78.5420, "alt": 3550,
             "name": _t("Ала-Көл жээги", "Берег Ала-Куля", "Ala-Kul shore")},
            {"type": "danger", "lat": 42.3270, "lon": 78.5650, "alt": 3860,
             "name": _t("Ала-Көл ашуусу ~3860 м: кар, тоо оорусу", "Перевал Ала-Куль ~3860 м: снег, горная болезнь",
                        "Ala-Kul pass ~3860 m: snow, altitude sickness")},
            {"type": "camp", "lat": 42.3810, "lon": 78.6120, "alt": 2600,
             "name": _t("Алтын-Арашан (бүтүү)", "Алтын-Арашан (финиш)", "Altyn-Arashan (finish)")},
        ],
        "no_signal_zones": [
            {"lat": 42.3700, "lon": 78.4100, "radius_km": 3.0,
             "name": _t("Телети ашуусунда байланыш жок", "Нет связи на перевале Телеты", "No signal on Teleti pass")},
            {"lat": 42.3250, "lon": 78.5550, "radius_km": 3.0,
             "name": _t("Көл жана ашууда байланыш жок", "Нет связи у озера и на перевале",
                        "No signal at the lake and the pass")},
        ],
        "checkpoints": [
            {"name": _t("Суу булагы", "Источник воды", "Water source"), "lat": 42.4050, "lon": 78.3580,
             "expected_minutes_from_start": 120, "has_signal": True},
            {"name": _t("Сирота лагери", "Лагерь Сирота", "Sirota camp"), "lat": 42.3800, "lon": 78.4800,
             "expected_minutes_from_start": 480, "has_signal": True},
            {"name": _t("Ала-Көл жээги", "Берег Ала-Куля", "Ala-Kul shore"), "lat": 42.3200,
             "lon": 78.5420, "expected_minutes_from_start": 780, "has_signal": False},
            {"name": _t("Алтын-Арашан", "Алтын-Арашан", "Altyn-Arashan"), "lat": 42.3810, "lon": 78.6120,
             "expected_minutes_from_start": 1200, "has_signal": True},
        ],
        "hazards": {
            "ky": ["Бийиктик ~3860 м", "Июлга чейин кар", "Таш кулоо", "Тоо оорусу", "Тез суук"],
            "ru": ["Высота ~3860 м", "Снег на перевалах до июля", "Осыпи", "Горная болезнь", "Резкое похолодание"],
            "en": ["Altitude ~3860 m", "Snow on the passes until July", "Scree", "Altitude sickness", "Sudden cold"],
        },
    },
]


def _wp(kind: str, lat: float, lon: float, alt: int, name: dict, note: dict | None = None) -> dict:
    wp = {"type": kind, "lat": lat, "lon": lon, "alt": alt, "name": name}
    if note:
        wp["note"] = note
    return wp


def _cp(name: dict, lat: float, lon: float, minutes: int, has_signal: bool) -> dict:
    return {"name": name, "lat": lat, "lon": lon, "expected_minutes_from_start": minutes, "has_signal": has_signal}


def _ns(lat: float, lon: float, radius_km: float, name: dict) -> dict:
    return {"lat": lat, "lon": lon, "radius_km": radius_km, "name": name}


START = _t("Баштоо", "Старт", "Start")

ROUTE_SPECS += [
    {
        "slug": "jeti-oguz-valley-of-flowers",
        "name": _t("Жети-Өгүз: Гүлдөр өрөөнү жана Кыз-Чачы шаркыратмасы",
                   "Джеты-Огуз: Долина Цветов и водопад Девичьи Косы",
                   "Jeti-Oguz: Valley of Flowers & Maiden's Braids Waterfall"),
        "region": _t("Ысык-Көл облусу, Жети-Өгүз району", "Иссык-Кульская область, Джеты-Огузский район",
                     "Issyk-Kul Region, Jeti-Oguz district"),
        "description": _t(
            "Жети-Өгүз кызыл аскаларынан Көк-Жайык (Гүлдөр өрөөнү) жайлоосуна жана Кыз-Чачы шаркыратмасына.",
            "От красных скал Джеты-Огуз через урочище Кок-Жайык (Долина Цветов) к водопаду Девичьи Косы.",
            "From the red rocks of Jeti-Oguz across the Kok-Jaiyk meadows (Valley of Flowers) to Maiden's Braids waterfall.",
        ),
        "difficulty": "easy",
        "out_and_back": True,
        "duration_hours": (4, 6),
        "duration_text": _t("4–6 саат (баруу-келүү)", "4–6 часов (туда-обратно)", "4–6 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Май – сентябрь", "Май – сентябрь", "May – September"),
        "vertices": [
            (42.3350, 78.2270, 2200),
            (42.3200, 78.2300, 2280),
            (42.3050, 78.2350, 2380),
            (42.2900, 78.2420, 2480),
            (42.2820, 78.2500, 2560),
            (42.2770, 78.2590, 2650),
        ],
        "waypoints": [
            _wp("trailhead", 42.3350, 78.2270, 2200, _t("Жети-Өгүз курорту (баштоо)", "Курорт Джеты-Огуз (старт)",
                                                         "Jeti-Oguz resort (start)")),
            _wp("water", 42.3050, 78.2350, 2380, _t("Дарыя жээги", "Берег реки", "River bank"),
                _t("Сууну кайнатыңыз", "Воду кипятить", "Boil the water")),
            _wp("viewpoint", 42.2900, 78.2420, 2480, _t("Гүлдөр өрөөнү (Көк-Жайык)", "Долина Цветов (Кок-Жайык)",
                                                        "Valley of Flowers (Kok-Jaiyk)")),
            _wp("danger", 42.2820, 78.2500, 2560, _t("Тайгак тик жол", "Скользкий крутой участок", "Slippery steep section")),
            _wp("viewpoint", 42.2770, 78.2590, 2650, _t("Кыз-Чачы шаркыратмасы", "Водопад Девичьи Косы",
                                                        "Maiden's Braids waterfall")),
        ],
        "no_signal_zones": [
            _ns(42.2800, 78.2550, 1.2, _t("Шаркыратма жанында байланыш жок", "Нет связи у водопада",
                                          "No signal at the waterfall")),
        ],
        "checkpoints": [
            _cp(_t("Гүлдөр өрөөнү", "Долина Цветов", "Valley of Flowers"), 42.2900, 78.2420, 80, True),
            _cp(_t("Кыз-Чачы шаркыратмасы", "Водопад Девичьи Косы", "Maiden's Braids waterfall"), 42.2770, 78.2590,
                130, False),
        ],
        "hazards": {
            "ky": ["Жамгырда тайгак жол", "Малчылардын иттери", "Тез өзгөргөн аба ырайы"],
            "ru": ["Скользкая тропа в дождь", "Пастушьи собаки", "Быстрая смена погоды"],
            "en": ["Slippery trail when wet", "Shepherd dogs", "Rapid weather changes"],
        },
    },
    {
        "slug": "skazka-canyon",
        "name": _t("Жомок капчыгайы (Сказка)", "Каньон Сказка", "Skazka (Fairy Tale) Canyon"),
        "region": _t("Ысык-Көл облусу, түштүк жээк, Тосор жанында", "Иссык-Кульская область, южный берег, у села Тосор",
                     "Issyk-Kul Region, south shore near Tosor"),
        "description": _t(
            "Ысык-Көлдүн түштүк жээгиндеги түстүү кум аскалар арасындагы кыска сейил. Үй-бүлө үчүн ылайыктуу.",
            "Короткая прогулка среди разноцветных песчаниковых скал южного берега Иссык-Куля. Подходит для семей.",
            "A short walk among colourful sandstone formations on the south shore of Issyk-Kul. Family friendly.",
        ),
        "difficulty": "easy",
        "out_and_back": True,
        "duration_hours": (2, 3),
        "duration_text": _t("2–3 саат", "2–3 часа", "2–3 hours"),
        "requires_overnight": False,
        "best_season": _t("Апрель – октябрь", "Апрель – октябрь", "April – October"),
        "vertices": [
            (42.1640, 77.3530, 1660),
            (42.1615, 77.3555, 1700),
            (42.1590, 77.3580, 1750),
            (42.1560, 77.3600, 1800),
            (42.1530, 77.3615, 1850),
        ],
        "waypoints": [
            _wp("trailhead", 42.1640, 77.3530, 1660, _t("Жол боюндагы токтотмо (баштоо)", "Стоянка у трассы (старт)",
                                                         "Roadside parking (start)")),
            _wp("viewpoint", 42.1590, 77.3580, 1750, _t("«Кытай дубалы»", "«Китайская стена»", "\"Chinese Wall\"")),
            _wp("danger", 42.1560, 77.3600, 1800, _t("Морт кырлар", "Осыпающиеся гребни", "Crumbling ridges"),
                _t("Кырга чыкпаңыз", "Не залезайте на гребни", "Do not climb the ridges")),
            _wp("viewpoint", 42.1530, 77.3615, 1850, _t("Көлгө карай панорама", "Панорама на озеро", "Lake panorama")),
        ],
        "no_signal_zones": [
            _ns(42.1545, 77.3610, 0.4, _t("Капчыгай түбүндө байланыш начар", "Слабая связь на дне каньона",
                                          "Weak signal at the canyon floor")),
        ],
        "checkpoints": [
            _cp(_t("«Кытай дубалы»", "«Китайская стена»", "\"Chinese Wall\""), 42.1590, 77.3580, 30, True),
            _cp(_t("Панорама", "Панорама", "Panorama"), 42.1530, 77.3615, 60, True),
        ],
        "hazards": {
            "ky": ["Ысык жана көлөкө жок", "Морт кум аскалар", "Жамгырда ылай"],
            "ru": ["Жара и нет тени", "Хрупкий песчаник", "Грязь после дождя"],
            "en": ["Heat and no shade", "Fragile sandstone", "Mud after rain"],
        },
    },
    {
        "slug": "tash-rabat-pass",
        "name": _t("Таш-Рабат кербен сарайы жана Таш-Рабат ашуусу", "Караван-сарай Таш-Рабат и перевал Таш-Рабат",
                   "Tash-Rabat Caravanserai & Tash-Rabat Pass"),
        "region": _t("Нарын облусу, Ат-Башы району", "Нарынская область, Ат-Башинский район", "Naryn Region, At-Bashy district"),
        "description": _t(
            "XV кылымдагы таш кербен сарайдан Таш-Рабат ашуусуна (~3968 м) чейин — Чатыр-Көлгө көрүнүш. Бийиктик катуу.",
            "От каменного караван-сарая XV века к перевалу Таш-Рабат (~3968 м) с видом на озеро Чатыр-Куль. Серьёзная высота.",
            "From the 15th-century stone caravanserai up to Tash-Rabat pass (~3968 m) with a view of Chatyr-Kul. Serious altitude.",
        ),
        "difficulty": "hard",
        "out_and_back": True,
        "duration_hours": (6, 8),
        "duration_text": _t("6–8 саат (баруу-келүү)", "6–8 часов (туда-обратно)", "6–8 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Июль – сентябрь", "Июль – сентябрь", "July – September"),
        "vertices": [
            (40.8233, 75.2894, 3200),
            (40.8100, 75.2880, 3350),
            (40.7950, 75.2850, 3550),
            (40.7820, 75.2830, 3750),
            (40.7700, 75.2800, 3968),
        ],
        "waypoints": [
            _wp("trailhead", 40.8233, 75.2894, 3200, _t("Таш-Рабат кербен сарайы (баштоо)", "Караван-сарай Таш-Рабат (старт)",
                                                         "Tash-Rabat caravanserai (start)")),
            _wp("water", 40.8100, 75.2880, 3350, _t("Суу агымы", "Ручей", "Stream")),
            _wp("danger", 40.7820, 75.2830, 3750, _t("Тик таш кулоо", "Крутая осыпь", "Steep scree")),
            _wp("viewpoint", 40.7700, 75.2800, 3968, _t("Таш-Рабат ашуусу, Чатыр-Көлгө көрүнүш",
                                                        "Перевал Таш-Рабат, вид на Чатыр-Куль",
                                                        "Tash-Rabat pass, view of Chatyr-Kul")),
        ],
        "no_signal_zones": [
            _ns(40.7900, 75.2850, 3.5, _t("Өрөөндө байланыш жок", "Нет связи в долине", "No signal in the valley")),
        ],
        "checkpoints": [
            _cp(_t("Суу агымы", "Ручей", "Stream"), 40.8100, 75.2880, 60, True),
            _cp(_t("Таш-Рабат ашуусу", "Перевал Таш-Рабат", "Tash-Rabat pass"), 40.7700, 75.2800, 240, False),
        ],
        "hazards": {
            "ky": ["Бийиктик ~4000 м", "Тоо оорусу", "Жайда да кар", "Кытай чек арасына жакын — уруксат керек"],
            "ru": ["Высота ~4000 м", "Горная болезнь", "Снег даже летом", "Близко к границе с Китаем — нужен пропуск"],
            "en": ["Altitude ~4000 m", "Altitude sickness", "Snow even in summer", "Near the China border — permit needed"],
        },
    },
    {
        "slug": "sary-chelek-lake",
        "name": _t("Сары-Челек көлү — биосфералык корук", "Озеро Сары-Челек — биосферный заповедник",
                   "Sary-Chelek Lake Biosphere Reserve"),
        "region": _t("Жалал-Абад облусу, Аксы району", "Джалал-Абадская область, Аксыйский район",
                     "Jalal-Abad Region, Aksy district"),
        "description": _t(
            "Аркыт айылынан жаңгак-мисте токою аркылуу көгүлтүр Сары-Челек көлүнүн жээгине. Корукка кирүү акылуу.",
            "От села Аркыт через орехово-пихтовый лес к берегу бирюзового озера Сары-Челек. Вход в заповедник платный.",
            "From Arkyt village through walnut and fir forest to the shore of turquoise Sary-Chelek lake. Reserve entry fee.",
        ),
        "difficulty": "medium",
        "duration_hours": (5, 7),
        "duration_text": _t("5–7 саат (бир тарап)", "5–7 часов (в одну сторону)", "5–7 hours (one way)"),
        "requires_overnight": False,
        "best_season": _t("Июнь – сентябрь", "Июнь – сентябрь", "June – September"),
        "vertices": [
            (41.7930, 71.9600, 1250),
            (41.8100, 71.9650, 1450),
            (41.8280, 71.9700, 1650),
            (41.8450, 71.9720, 1880),
            (41.8550, 71.9650, 2000),
        ],
        "waypoints": [
            _wp("trailhead", 41.7930, 71.9600, 1250, _t("Аркыт айылы (баштоо)", "Село Аркыт (старт)", "Arkyt village (start)")),
            _wp("water", 41.8100, 71.9650, 1450, _t("Булак", "Родник", "Spring")),
            _wp("danger", 41.8280, 71.9700, 1650, _t("Аюулар жашаган токой", "Лес, где водятся медведи",
                                                     "Bear habitat forest"),
                _t("Үн чыгарып басыңыз, тамакты жабык сактаңыз", "Идите шумно, еду храните закрытой",
                   "Make noise, keep food sealed")),
            _wp("viewpoint", 41.8450, 71.9720, 1880, _t("Сары-Челек жээги", "Берег Сары-Челека", "Sary-Chelek shore")),
            _wp("viewpoint", 41.8550, 71.9650, 2000, _t("Көлгө панорама", "Панорама озера", "Lake panorama")),
        ],
        "no_signal_zones": [
            _ns(41.8400, 71.9700, 3.0, _t("Корукта байланыш жок", "Нет связи в заповеднике", "No signal in the reserve")),
        ],
        "checkpoints": [
            _cp(_t("Булак", "Родник", "Spring"), 41.8100, 71.9650, 70, True),
            _cp(_t("Сары-Челек жээги", "Берег Сары-Челека", "Sary-Chelek shore"), 41.8450, 71.9720, 240, False),
        ],
        "hazards": {
            "ky": ["Аюулар", "Жамгырда тайгак токой жолу", "Көлдө сүзүүгө тыюу салынат"],
            "ru": ["Медведи", "Скользкая лесная тропа в дождь", "Купание в озере запрещено"],
            "en": ["Bears", "Slippery forest trail when wet", "Swimming in the lake is prohibited"],
        },
    },
    {
        "slug": "arslanbob-big-waterfall",
        "name": _t("Арстанбап: жаңгак токою жана Чоң шаркыратма", "Ореховые леса Арсланбоба — Большой водопад",
                   "Arslanbob Walnut Forest — Big Waterfall"),
        "region": _t("Жалал-Абад облусу, Базар-Коргон району", "Джалал-Абадская область, Базар-Коргонский район",
                     "Jalal-Abad Region, Bazar-Korgon district"),
        "description": _t(
            "Арстанбап айылынан дүйнөдөгү эң чоң жапайы жаңгак токою аркылуу 80 метрлик Чоң шаркыратмага.",
            "Из села Арсланбоб через крупнейший в мире дикий ореховый лес к 80-метровому Большому водопаду.",
            "From Arslanbob village through the world's largest wild walnut forest to the 80 m Big Waterfall.",
        ),
        "difficulty": "easy",
        "out_and_back": True,
        "duration_hours": (4, 5),
        "duration_text": _t("4–5 саат (баруу-келүү)", "4–5 часов (туда-обратно)", "4–5 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Май – октябрь", "Май – октябрь", "May – October"),
        "vertices": [
            (41.3330, 72.9380, 1600),
            (41.3420, 72.9440, 1700),
            (41.3520, 72.9500, 1800),
            (41.3610, 72.9560, 1920),
            (41.3680, 72.9600, 2000),
        ],
        "waypoints": [
            _wp("trailhead", 41.3330, 72.9380, 1600, _t("Арстанбап айылы (баштоо)", "Село Арсланбоб (старт)",
                                                         "Arslanbob village (start)")),
            _wp("water", 41.3420, 72.9440, 1700, _t("Булак", "Родник", "Spring")),
            _wp("viewpoint", 41.3520, 72.9500, 1800, _t("Жаңгак токою", "Ореховый лес", "Walnut forest")),
            _wp("danger", 41.3610, 72.9560, 1920, _t("Тайгак таш тепкичтер", "Скользкие каменные ступени",
                                                     "Slippery stone steps")),
            _wp("viewpoint", 41.3680, 72.9600, 2000, _t("Чоң шаркыратма (80 м)", "Большой водопад (80 м)",
                                                        "Big Waterfall (80 m)")),
        ],
        "no_signal_zones": [
            _ns(41.3650, 72.9590, 0.8, _t("Шаркыратма капчыгайында байланыш жок", "Нет связи в ущелье водопада",
                                          "No signal in the waterfall gorge")),
        ],
        "checkpoints": [
            _cp(_t("Жаңгак токою", "Ореховый лес", "Walnut forest"), 41.3520, 72.9500, 60, True),
            _cp(_t("Чоң шаркыратма", "Большой водопад", "Big Waterfall"), 41.3680, 72.9600, 120, False),
        ],
        "hazards": {
            "ky": ["Тайгак таштар", "Жайкы ысык", "Токойдо адашуу"],
            "ru": ["Скользкие камни", "Летняя жара", "Можно заблудиться в лесу"],
            "en": ["Slippery rocks", "Summer heat", "Easy to get lost in the forest"],
        },
    },
    {
        "slug": "lenin-peak-edelweiss-meadow",
        "name": _t("Ленин чокусунун базалык лагери — Эдельвейс шалбаасы",
                   "Базовый лагерь пика Ленина — поляна Эдельвейсов",
                   "Lenin Peak Base Camp — Edelweiss Meadow"),
        "region": _t("Ош облусу, Алай өрөөнү", "Ошская область, Алайская долина", "Osh Region, Alay valley"),
        "description": _t(
            "Ачык-Таш базалык лагеринен (~3600 м) Эдельвейс шалбаасына жана Ленин чокусуна көрүнүшкө. Акклиматизация керек.",
            "От базового лагеря Ачик-Таш (~3600 м) к поляне Эдельвейсов с видом на пик Ленина. Нужна акклиматизация.",
            "From Achik-Tash base camp (~3600 m) to the Edelweiss meadow with views of Lenin Peak. Acclimatisation needed.",
        ),
        "difficulty": "hard",
        "out_and_back": True,
        "duration_hours": (4, 6),
        "duration_text": _t("4–6 саат (баруу-келүү)", "4–6 часов (туда-обратно)", "4–6 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Июль – август", "Июль – август", "July – August"),
        "vertices": [
            (39.5350, 72.8700, 3600),
            (39.5280, 72.8720, 3680),
            (39.5210, 72.8750, 3760),
            (39.5150, 72.8790, 3850),
            (39.5100, 72.8830, 3920),
        ],
        "waypoints": [
            _wp("trailhead", 39.5350, 72.8700, 3600, _t("Ачык-Таш базалык лагери (баштоо)", "Базовый лагерь Ачик-Таш (старт)",
                                                         "Achik-Tash base camp (start)")),
            _wp("water", 39.5280, 72.8720, 3680, _t("Мөңгү агымы", "Ледниковый ручей", "Glacier stream"),
                _t("Чыпкалаңыз", "Фильтровать", "Filter it")),
            _wp("viewpoint", 39.5150, 72.8790, 3850, _t("Эдельвейс шалбаасы", "Поляна Эдельвейсов", "Edelweiss meadow")),
            _wp("danger", 39.5100, 72.8830, 3920, _t("Бийиктик ~3900 м: тоо оорусу", "Высота ~3900 м: горная болезнь",
                                                     "Altitude ~3900 m: altitude sickness")),
        ],
        "no_signal_zones": [
            _ns(39.5150, 72.8790, 2.0, _t("Лагерден жогору байланыш жок", "Выше лагеря нет связи", "No signal above the camp")),
        ],
        "checkpoints": [
            _cp(_t("Мөңгү агымы", "Ледниковый ручей", "Glacier stream"), 39.5280, 72.8720, 40, True),
            _cp(_t("Эдельвейс шалбаасы", "Поляна Эдельвейсов", "Edelweiss meadow"), 39.5150, 72.8790, 130, False),
        ],
        "hazards": {
            "ky": ["Бийиктик ~3900 м", "Тоо оорусу", "Күчтүү ультрафиолет", "Түштөн кийин чагылган"],
            "ru": ["Высота ~3900 м", "Горная болезнь", "Сильный ультрафиолет", "Грозы после полудня"],
            "en": ["Altitude ~3900 m", "Altitude sickness", "Strong UV", "Afternoon thunderstorms"],
        },
    },
    {
        "slug": "kyrgyz-ata-national-park",
        "name": _t("Кыргыз-Ата улуттук паркы", "Национальный парк Кыргыз-Ата", "Kyrgyz-Ata National Park"),
        "region": _t("Ош облусу, Ноокат району", "Ошская область, Ноокатский район", "Osh Region, Nookat district"),
        "description": _t(
            "Арча токою жана альп шалбаалары аркылуу Кыргыз-Ата паркындагы панорамалык чокуга.",
            "Через арчовый лес и альпийские луга к панорамной точке нацпарка Кыргыз-Ата.",
            "Through juniper forest and alpine meadows to a panoramic viewpoint in Kyrgyz-Ata National Park.",
        ),
        "difficulty": "medium",
        "out_and_back": True,
        "duration_hours": (5, 6),
        "duration_text": _t("5–6 саат (баруу-келүү)", "5–6 часов (туда-обратно)", "5–6 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Май – октябрь", "Май – октябрь", "May – October"),
        "vertices": [
            (40.1050, 72.4920, 1750),
            (40.0950, 72.4980, 1950),
            (40.0850, 72.5050, 2150),
            (40.0750, 72.5100, 2300),
            (40.0650, 72.5150, 2450),
        ],
        "waypoints": [
            _wp("trailhead", 40.1050, 72.4920, 1750, _t("Парктын кордону (баштоо)", "Кордон парка (старт)",
                                                         "Park ranger post (start)")),
            _wp("water", 40.0950, 72.4980, 1950, _t("Булак", "Родник", "Spring")),
            _wp("danger", 40.0750, 72.5100, 2300, _t("Тик таштуу жол", "Крутая каменистая тропа", "Steep rocky path")),
            _wp("viewpoint", 40.0650, 72.5150, 2450, _t("Панорама", "Панорамная точка", "Viewpoint")),
        ],
        "no_signal_zones": [
            _ns(40.0800, 72.5080, 2.0, _t("Паркта байланыш начар", "Слабая связь в парке", "Weak signal in the park")),
        ],
        "checkpoints": [
            _cp(_t("Булак", "Родник", "Spring"), 40.0950, 72.4980, 60, True),
            _cp(_t("Панорама", "Панорамная точка", "Viewpoint"), 40.0650, 72.5150, 180, False),
        ],
        "hazards": {
            "ky": ["Тик жолдор", "Жылаандар (жайында)", "Тез өзгөргөн аба ырайы"],
            "ru": ["Крутые тропы", "Змеи (летом)", "Быстрая смена погоды"],
            "en": ["Steep paths", "Snakes (summer)", "Rapid weather changes"],
        },
    },
    {
        "slug": "chunkurchak-panorama",
        "name": _t("Чоң-Курчак капчыгайы — панорамалык жол", "Ущелье Чункурчак — панорамная тропа",
                   "Chunkurchak Gorge — Panorama Trail"),
        "region": _t("Чүй облусу, Бишкектен 35 км", "Чуйская область, 35 км от Бишкека", "Chuy Region, 35 km from Bishkek"),
        "description": _t(
            "Бишкекке жакын кыска жол: капчыгайдан кыр боюнча Чүй өрөөнү жана тоолор көрүнгөн панорамага.",
            "Короткий маршрут рядом с Бишкеком: из ущелья по гребню к панораме на Чуйскую долину и горы.",
            "A short trail near Bishkek: from the gorge along a ridge to a panorama of the Chuy valley and the peaks.",
        ),
        "difficulty": "easy",
        "out_and_back": True,
        "duration_hours": (3, 4),
        "duration_text": _t("3–4 саат (баруу-келүү)", "3–4 часа (туда-обратно)", "3–4 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Апрель – октябрь", "Апрель – октябрь", "April – October"),
        "vertices": [
            (42.6550, 74.5370, 1850),
            (42.6490, 74.5410, 2000),
            (42.6430, 74.5450, 2150),
            (42.6370, 74.5490, 2300),
            (42.6320, 74.5520, 2400),
        ],
        "waypoints": [
            _wp("trailhead", 42.6550, 74.5370, 1850, _t("Чоң-Курчак базасы (баштоо)", "База Чункурчак (старт)",
                                                         "Chunkurchak base (start)")),
            _wp("water", 42.6490, 74.5410, 2000, _t("Булак", "Родник", "Spring")),
            _wp("danger", 42.6430, 74.5450, 2150, _t("Ачык кыр: шамал", "Открытый гребень: ветер", "Open ridge: wind")),
            _wp("viewpoint", 42.6320, 74.5520, 2400, _t("Панорама", "Панорама", "Panorama")),
        ],
        "no_signal_zones": [
            _ns(42.6500, 74.5400, 0.5, _t("Капчыгай түбүндө байланыш начар", "Слабая связь на дне ущелья",
                                          "Weak signal in the gorge")),
        ],
        "checkpoints": [
            _cp(_t("Булак", "Родник", "Spring"), 42.6490, 74.5410, 40, True),
            _cp(_t("Панорама", "Панорама", "Panorama"), 42.6320, 74.5520, 110, True),
        ],
        "hazards": {
            "ky": ["Кырда күчтүү шамал", "Тайгак чөп", "Күн өтүү"],
            "ru": ["Сильный ветер на гребне", "Скользкая трава", "Солнечный удар"],
            "en": ["Strong wind on the ridge", "Slippery grass", "Sunstroke"],
        },
    },
]


def all_routes() -> list[dict]:
    return [build_route(s) for s in ROUTE_SPECS]
