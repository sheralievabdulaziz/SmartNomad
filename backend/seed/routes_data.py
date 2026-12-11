"""Seed data: 4 hiking routes in Kyrgyzstan (ky / ru / en).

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
    pts = _densify(spec["vertices"])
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
        "name": _t("Ала-Арча: Ак-Сай шаркыратмасы", "Ала-Арча: водопад Ак-Сай", "Ala-Archa: Ak-Sai Waterfall"),
        "region": _t("Чүй облусу, Ала-Арча улуттук паркы", "Чуйская область, нацпарк Ала-Арча",
                     "Chuy Region, Ala-Archa National Park"),
        "description": _t(
            "Бишкекке жакын популярдуу бир күндүк жөө жүрүш. Альплагерден Ак-Сай капчыгайы аркылуу шаркыратмага чейин.",
            "Популярный однодневный маршрут рядом с Бишкеком: от альплагеря по ущелью Ак-Сай до водопада.",
            "Popular day hike near Bishkek: from the alpine camp up the Ak-Sai gorge to the waterfall.",
        ),
        "difficulty": "easy",
        "out_and_back": True,
        "duration_hours": (4, 5),
        "duration_text": _t("4–5 саат (баруу-келүү)", "4–5 часов (туда-обратно)", "4–5 hours (round trip)"),
        "requires_overnight": False,
        "best_season": _t("Май – октябрь", "Май – октябрь", "May – October"),
        "vertices": [
            (42.5660, 74.4810, 2150),
            (42.5628, 74.4850, 2240),
            (42.5590, 74.4890, 2350),
            (42.5550, 74.4930, 2460),
            (42.5508, 74.4968, 2560),
            (42.5465, 74.5004, 2640),
            (42.5425, 74.5040, 2700),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.5660, "lon": 74.4810, "alt": 2150,
             "name": _t("Альплагер (баштоо)", "Альплагерь (старт)", "Alpine camp (start)")},
            {"type": "water", "lat": 42.5590, "lon": 74.4890, "alt": 2350,
             "name": _t("Булак", "Родник", "Spring"),
             "note": _t("Сууну кайнатыңыз же чыпкалаңыз", "Воду кипятить или фильтровать", "Boil or filter water")},
            {"type": "danger", "lat": 42.5508, "lon": 74.4968, "alt": 2560,
             "name": _t("Таш кулоо коркунучу", "Камнепадоопасный участок", "Rockfall zone"),
             "note": _t("Токтобой өтүңүз", "Проходить без остановок", "Pass without stopping")},
            {"type": "viewpoint", "lat": 42.5425, "lon": 74.5040, "alt": 2700,
             "name": _t("Ак-Сай шаркыратмасы", "Водопад Ак-Сай", "Ak-Sai waterfall")},
        ],
        "no_signal_zones": [
            {"lat": 42.5450, "lon": 74.5020, "radius_km": 0.6,
             "name": _t("Шаркыратма жанында байланыш жок", "Нет связи у водопада", "No signal near the waterfall")},
        ],
        "checkpoints": [
            {"name": _t("Булак", "Родник", "Spring"), "lat": 42.5590, "lon": 74.4890,
             "expected_minutes_from_start": 50, "has_signal": True},
            {"name": _t("Таш кулоо зонасы", "Камнепадный участок", "Rockfall zone"), "lat": 42.5508, "lon": 74.4968,
             "expected_minutes_from_start": 100, "has_signal": True},
            {"name": _t("Ак-Сай шаркыратмасы", "Водопад Ак-Сай", "Ak-Sai waterfall"), "lat": 42.5425,
             "lon": 74.5040, "expected_minutes_from_start": 150, "has_signal": False},
        ],
        "hazards": {
            "ky": ["Таш кулоо", "Тез өзгөргөн аба ырайы", "Тайгак таштар"],
            "ru": ["Камнепад", "Быстрая смена погоды", "Скользкие камни у водопада"],
            "en": ["Rockfall", "Rapid weather changes", "Slippery rocks near the waterfall"],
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
        "name": _t("Соң-Көл", "Сон-Куль", "Son-Kul Lake"),
        "region": _t("Нарын облусу", "Нарынская область", "Naryn Region"),
        "description": _t(
            "Бийик тоолуу жайлоо аркылуу Соң-Көлгө. Ашуу ~3400 м, боз үйдө түнөө.",
            "Через высокогорные джайлоо к озеру Сон-Куль. Перевал ~3400 м, ночёвка в юрте.",
            "Across high-altitude pastures to Son-Kul lake. Pass ~3400 m, overnight in a yurt camp.",
        ),
        "difficulty": "medium",
        "duration_hours": (14, 48),
        "duration_text": _t("2 күн", "2 дня", "2 days"),
        "requires_overnight": True,
        "best_season": _t("Июнь – август", "Июнь – август", "June – August"),
        "vertices": [
            (41.9900, 74.9300, 2650),
            (41.9750, 74.9550, 2900),
            (41.9580, 74.9800, 3150),
            (41.9420, 75.0020, 3400),
            (41.9200, 75.0300, 3200),
            (41.8980, 75.0580, 3050),
            (41.8800, 75.0800, 3016),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 41.9900, "lon": 74.9300, "alt": 2650,
             "name": _t("Кызарт тарабы (баштоо)", "Со стороны Кызарта (старт)", "Kyzart side (start)")},
            {"type": "camp", "lat": 41.9580, "lon": 74.9800, "alt": 3150,
             "name": _t("Жайлоодо түнөө", "Ночёвка на джайлоо", "Pasture camp")},
            {"type": "water", "lat": 41.9750, "lon": 74.9550, "alt": 2900,
             "name": _t("Суу агымы", "Ручей", "Stream")},
            {"type": "danger", "lat": 41.9420, "lon": 75.0020, "alt": 3400,
             "name": _t("Ашуу ~3400 м: шамал, тоо оорусу", "Перевал ~3400 м: ветер, горная болезнь",
                        "Pass ~3400 m: wind, altitude sickness")},
            {"type": "camp", "lat": 41.8800, "lon": 75.0800, "alt": 3016,
             "name": _t("Соң-Көл боз үй лагери", "Юрточный лагерь Сон-Куль", "Son-Kul yurt camp")},
        ],
        "no_signal_zones": [
            {"lat": 41.9450, "lon": 74.9950, "radius_km": 4.0,
             "name": _t("Ашууда байланыш жок", "Нет связи на перевале", "No signal on the pass")},
            {"lat": 41.8850, "lon": 75.0700, "radius_km": 3.0,
             "name": _t("Көл жээгинде байланыш начар", "Слабая связь на берегу", "Weak/no signal at the lake")},
        ],
        "checkpoints": [
            {"name": _t("Булак", "Родник", "Spring"), "lat": 41.9750, "lon": 74.9550,
             "expected_minutes_from_start": 120, "has_signal": True},
            {"name": _t("Биринчи лагерь", "Первый лагерь", "First camp"), "lat": 41.9580, "lon": 74.9800,
             "expected_minutes_from_start": 240, "has_signal": True},
            {"name": _t("Соң-Көл жээги", "Берег Сон-Куля", "Son-Kul shore"), "lat": 41.8800, "lon": 75.0800,
             "expected_minutes_from_start": 720, "has_signal": False},
        ],
        "hazards": {
            "ky": ["Бийиктик >3000 м", "Күчтүү шамал", "Чагылган", "Түнкүсүн 0°C төмөн"],
            "ru": ["Высота >3000 м", "Сильный ветер", "Грозы", "Ночью ниже 0°C"],
            "en": ["Altitude >3000 m", "Strong wind", "Thunderstorms", "Sub-zero nights"],
        },
    },
    {
        "slug": "ala-kul-pass-altyn-arashan",
        "name": _t("Ала-Көл ашуусу аркылуу Алтын-Арашанга", "Ала-Куль через перевал в Алтын-Арашан",
                   "Ala-Kul Lake via the pass to Altyn-Arashan"),
        "region": _t("Ысык-Көл облусу, Каракол улуттук паркы", "Иссык-Кульская область, Каракольский нацпарк",
                     "Issyk-Kul Region, Karakol National Park"),
        "description": _t(
            "Каракол капчыгайынан Ала-Көлгө, ~3900 м ашуу аркылуу Алтын-Арашанга түшүү. Тажрыйбалуу туристтер үчүн.",
            "Из Каракольского ущелья к озеру Ала-Куль, через перевал ~3900 м с спуском в Алтын-Арашан. Для опытных.",
            "From Karakol gorge to Ala-Kul lake, over a ~3900 m pass and down to Altyn-Arashan. Experienced hikers only.",
        ),
        "difficulty": "hard",
        "duration_hours": (20, 72),
        "duration_text": _t("2–3 күн", "2–3 дня", "2–3 days"),
        "requires_overnight": True,
        "best_season": _t("Июль – сентябрь", "Июль – сентябрь", "July – September"),
        "vertices": [
            (42.4440, 78.4180, 2350),
            (42.4100, 78.4500, 2550),
            (42.3800, 78.4800, 2850),
            (42.3550, 78.5050, 3150),
            (42.3340, 78.5200, 3450),
            (42.3200, 78.5420, 3550),
            (42.3270, 78.5650, 3900),
            (42.3400, 78.5850, 3500),
            (42.3600, 78.6000, 3000),
            (42.3810, 78.6120, 2600),
        ],
        "waypoints": [
            {"type": "trailhead", "lat": 42.4440, "lon": 78.4180, "alt": 2350,
             "name": _t("Каракол капчыгайы (баштоо)", "Каракольское ущелье (старт)", "Karakol gorge (start)")},
            {"type": "camp", "lat": 42.3800, "lon": 78.4800, "alt": 2850,
             "name": _t("Сирота лагери", "Лагерь Сирота", "Sirota camp")},
            {"type": "water", "lat": 42.3550, "lon": 78.5050, "alt": 3150,
             "name": _t("Суу булагы", "Источник воды", "Water source")},
            {"type": "danger", "lat": 42.3340, "lon": 78.5200, "alt": 3450,
             "name": _t("Тик чыгуу, таш кулоо", "Крутой подъём, осыпи", "Steep climb, scree")},
            {"type": "camp", "lat": 42.3200, "lon": 78.5420, "alt": 3550,
             "name": _t("Ала-Көл жээги", "Берег Ала-Куля", "Ala-Kul shore")},
            {"type": "danger", "lat": 42.3270, "lon": 78.5650, "alt": 3900,
             "name": _t("Ала-Көл ашуусу ~3900 м: кар, тоо оорусу", "Перевал Ала-Куль ~3900 м: снег, горная болезнь",
                        "Ala-Kul pass ~3900 m: snow, altitude sickness")},
            {"type": "camp", "lat": 42.3810, "lon": 78.6120, "alt": 2600,
             "name": _t("Алтын-Арашан (бүтүү)", "Алтын-Арашан (финиш)", "Altyn-Arashan (finish)")},
        ],
        "no_signal_zones": [
            {"lat": 42.3600, "lon": 78.4950, "radius_km": 3.0,
             "name": _t("Капчыгайда байланыш жок", "Нет связи в ущелье", "No signal in the gorge")},
            {"lat": 42.3250, "lon": 78.5550, "radius_km": 3.0,
             "name": _t("Көл жана ашууда байланыш жок", "Нет связи у озера и на перевале",
                        "No signal at the lake and the pass")},
        ],
        "checkpoints": [
            {"name": _t("Биринчи лагерь", "Первый лагерь", "First camp"), "lat": 42.3800, "lon": 78.4800,
             "expected_minutes_from_start": 240, "has_signal": True},
            {"name": _t("Ала-Көл жанындагы лагерь", "Лагерь у Ала-Куля", "Ala-Kul camp"), "lat": 42.3200,
             "lon": 78.5420, "expected_minutes_from_start": 600, "has_signal": False},
            {"name": _t("Алтын-Арашан", "Алтын-Арашан", "Altyn-Arashan"), "lat": 42.3810, "lon": 78.6120,
             "expected_minutes_from_start": 1080, "has_signal": True},
        ],
        "hazards": {
            "ky": ["Бийиктик ~3900 м", "Июлга чейин кар", "Таш кулоо", "Тоо оорусу", "Тез суук"],
            "ru": ["Высота ~3900 м", "Снег на перевале до июля", "Осыпи", "Горная болезнь", "Резкое похолодание"],
            "en": ["Altitude ~3900 m", "Snow on the pass until July", "Scree", "Altitude sickness", "Sudden cold"],
        },
    },
]


def all_routes() -> list[dict]:
    return [build_route(s) for s in ROUTE_SPECS]
