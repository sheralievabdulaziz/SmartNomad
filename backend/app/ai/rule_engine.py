"""Rule-Based Recommendation Engine — the always-available fallback when no LLM key is configured.

It detects the intent with ky/ru/en keywords and answers by calling the same tools the LLM uses,
so its answers are grounded in the route database, the risk engine and the weather service.
"""
from __future__ import annotations

import re

from sqlalchemy.orm import Session

from app.ai import tools as ai_tools
from app.ai.translator import detect_language

ROUTE_KEYS = {  # lower-case stems so that inflected forms ("на Сон-Куле", "Ала-Арчу") still match
    "ala-archa-ak-sai-waterfall": ("ala-archa", "ala archa", "ala-arch", "ала-арч", "ала арч", "ak-sai", "ак-сай",
                                   "водопад", "waterfall", "шаркыратма"),
    "altyn-arashan": ("altyn-arashan", "altyn arashan", "алтын-араш", "алтын араш", "hot spring", "горячи",
                      "ысык булак"),
    "son-kul": ("son-kul", "son kul", "song-kol", "song kol", "sonkul", "сон-кул", "сон кул", "сонкул", "соң-көл",
                "соң көл"),
    "ala-kul": ("ala-kul", "ala kul", "alakul", "ала-кул", "ала кул", "алакул", "ала-көл", "ала көл"),
}

INTENTS: list[tuple[str, tuple[str, ...]]] = [
    ("emergency", ("sos", "help me", "emergency", "injur", "broken", "bleeding", "i am lost", "i'm lost", "accident",
                   "помогите", "спасите", "травм", "сломал", "кровь", "заблудил", "авария", "экстрен",
                   "жардам", "куткар", "жаракат", "адаш", "кырсык")),
    ("translate", ("translate", "how do you say", "how to say", "in kyrgyz", "in russian", "переведи", "перевод",
                   "как сказать", "по-кыргызски", "по-русски", "котор", "кыргызча", "орусча")),
    ("altitude", ("altitude sickness", "acute mountain", "ams", "горная болезнь", "горняшк", "высотн", "тоо оору")),
    ("sun", ("sunset", "sunrise", "daylight", "dark", "закат", "рассвет", "восход", "стемнеет", "күн батыш", "күн чыгыш")),
    ("weather", ("weather", "forecast", "rain", "wind", "snow", "temperature", "погод", "прогноз", "дожд", "ветер",
                 "снег", "температур", "аба ырай", "жаан", "шамал", "кар ")),
    ("packing", ("pack", "gear", "bring", "equipment", "what to take", "что взять", "снаряж", "собрать", "экипир",
                 "эмне алып", "жабдык")),
    ("recommend", ("recommend", "suggest", "which route", "where should", "where to go", "best route",
                   "посоветуй", "порекоменд", "какой маршрут", "куда пойти", "куда сходить", "подбери",
                   "сунуш", "кайсы маршрут", "кайда барсам")),
    ("risk", ("safe", "risk", "danger", "can i", "should i", "is it ok", "опасн", "безопасн", "риск", "могу ли",
              "можно ли", "коопсуз", "коркунуч", "болобу")),
    ("water", ("water", "drink", "вода", "воды", "пить", "суу")),
    ("routes", ("routes", "trails", "list", "маршрут", "тропы", "жолдор")),
]

T = {
    "greeting": {
        "en": "Hi! I'm the Safe Trek KG assistant. Ask me about routes, weather, risk, packing, altitude sickness, or "
              "translations (ky/ru/en). In an emergency press SOS in the app and call 112.",
        "ru": "Привет! Я ассистент Safe Trek KG. Спросите про маршруты, погоду, риски, снаряжение, горную болезнь или "
              "перевод (ky/ru/en). В экстренной ситуации нажмите SOS в приложении и звоните 112.",
        "ky": "Салам! Мен Safe Trek KG жардамчысымын. Маршруттар, аба ырайы, тобокелдик, жабдык, тоо оорусу же "
              "котормо (ky/ru/en) жөнүндө сураңыз. Өзгөчө кырдаалда колдонмодо SOS басып, 112 чалыңыз.",
    },
    "emergency": {
        "en": "🆘 1) Press SOS in the app — your contact and the rescue dashboard get your coordinates.\n"
              "2) Call 112 if you have any signal (try SMS if calls fail).\n3) Stay where you are, keep warm, "
              "stay visible. Do not descend unknown slopes in the dark.\nShow this to locals:",
        "ru": "🆘 1) Нажмите SOS в приложении — близкий и панель спасателей получат ваши координаты.\n"
              "2) Звоните 112, если есть хоть какая-то связь (если звонок не проходит — SMS).\n3) Оставайтесь на "
              "месте, сохраняйте тепло, будьте заметны. Не спускайтесь по незнакомым склонам в темноте.\nПокажите местным:",
        "ky": "🆘 1) Колдонмодо SOS басыңыз — жакыныңыз жана куткаруучулар координаттарыңызды алат.\n"
              "2) Байланыш болсо 112 чалыңыз (чалуу өтпөсө — SMS).\n3) Ордуңузда калыңыз, жылуу болуңуз, көрүнүктүү "
              "болуңуз. Караңгыда тааныш эмес капталдан түшпөңүз.\nЖергиликтүүлөргө көрсөтүңүз:",
    },
    "altitude": {
        "en": "Altitude sickness (AMS): headache, nausea, dizziness, poor sleep above ~2500 m. Rules: climb slowly "
              "(sleep max +300–500 m/day above 3000 m), drink 3–4 L/day, no alcohol. If symptoms get worse or you see "
              "confusion/breathlessness at rest — DESCEND immediately and call 112.",
        "ru": "Горная болезнь: головная боль, тошнота, головокружение, плохой сон выше ~2500 м. Правила: набирайте "
              "высоту медленно (выше 3000 м ночёвка не более +300–500 м/день), пейте 3–4 л в день, без алкоголя. "
              "Если хуже или спутанность/одышка в покое — СРАЗУ спускайтесь и звоните 112.",
        "ky": "Тоо оорусу: баш оору, жүрөк айлануу, баш айлануу, ~2500 м жогору начар уйку. Эрежелер: акырын "
              "көтөрүлүңүз (3000 м жогору күнүнө +300–500 м), күнүнө 3–4 л суу ичиңиз, спирт ичимдиги жок. Абалыңыз "
              "начарласа — ДАРОО ылдый түшүп, 112 чалыңыз.",
    },
    "packing": {
        "en": "Checklist: waterproof jacket, warm layer + hat + gloves (nights below 0°C above 3000 m), sturdy boots, "
              "2 L water + filter/tablets, food + snacks, headlamp, first-aid kit, sunscreen + sunglasses, power bank, "
              "offline map (download it in the app), whistle. Multi-day: tent, sleeping bag (comfort −5°C), stove.",
        "ru": "Список: непромокаемая куртка, тёплый слой + шапка + перчатки (выше 3000 м ночью ниже 0°C), крепкие "
              "ботинки, 2 л воды + фильтр/таблетки, еда и перекусы, фонарик, аптечка, крем от солнца + очки, "
              "пауэрбанк, офлайн-карта (скачайте в приложении), свисток. На несколько дней: палатка, спальник "
              "(комфорт −5°C), горелка.",
        "ky": "Тизме: суу өткөрбөгөн куртка, жылуу кийим + шапка + кол кап (3000 м жогору түнкүсүн 0°C төмөн), бекем "
              "бут кийим, 2 л суу + чыпка, тамак, фонарь, дары кутусу, күндөн коргоочу крем + көз айнек, пауэрбанк, "
              "офлайн карта (колдонмодон жүктөңүз), ышкырык. Бир нече күнгө: чатыр, уктоочу кап (−5°C), казан-плита.",
    },
    "ask_route": {
        "en": "Which route? I know: {routes}.",
        "ru": "Какой маршрут? Я знаю: {routes}.",
        "ky": "Кайсы маршрут? Мен билем: {routes}.",
    },
    "weather": {
        "en": "Weather for {route} ({source}): now {temp}°C, wind {wind} km/h. Next days: {days}. Sunset {sunset}.",
        "ru": "Погода: {route} ({source}): сейчас {temp}°C, ветер {wind} км/ч. Дни: {days}. Закат в {sunset}.",
        "ky": "Аба ырайы: {route} ({source}): азыр {temp}°C, шамал {wind} км/саат. Күндөр: {days}. Күн батышы {sunset}.",
    },
    "src_live": {"en": "Open-Meteo forecast", "ru": "прогноз Open-Meteo", "ky": "Open-Meteo прогнозу"},
    "src_est": {"en": "offline estimate — no live forecast, check before you go",
                "ru": "оценка без сети — проверьте прогноз перед выходом",
                "ky": "тармаксыз болжол — чыгаар алдында прогнозду текшериңиз"},
    "sun": {
        "en": "{route}: sunrise {sunrise}, sunset {sunset} (Kyrgyzstan time, UTC+6). Plan to be back at least 1 hour before sunset.",
        "ru": "{route}: восход {sunrise}, закат {sunset} (время Кыргызстана, UTC+6). Планируйте вернуться минимум за час до заката.",
        "ky": "{route}: күн чыгышы {sunrise}, күн батышы {sunset} (Кыргызстан убактысы, UTC+6). Күн батканга чейин 1 саат калганда кайтыңыз.",
    },
    "risk": {
        "en": "{route}: {label} (score {score}).\nWhy:{reasons}\nAdvice:{recs}",
        "ru": "{route}: {label} (баллы {score}).\nПочему:{reasons}\nСоветы:{recs}",
        "ky": "{route}: {label} (упай {score}).\nЭмне үчүн:{reasons}\nКеңештер:{recs}",
    },
    "recommend": {
        "en": "Based on your profile I suggest:\n{lines}\nAll routes are DEMO ROUTES — not for real navigation.",
        "ru": "По вашему профилю советую:\n{lines}\nВсе маршруты — DEMO ROUTE, не для реальной навигации.",
        "ky": "Профилиңизге жараша сунуштайм:\n{lines}\nБардык маршруттар DEMO ROUTE — чыныгы навигация үчүн эмес.",
    },
    "water": {
        "en": "{route} — water points: {points}. Always boil or filter water.",
        "ru": "{route} — точки воды: {points}. Воду всегда кипятите или фильтруйте.",
        "ky": "{route} — суу булактары: {points}. Сууну дайыма кайнатыңыз же чыпкалаңыз.",
    },
    "route_info": {
        "en": "{name} — {difficulty}, up to {alt} m, {duration}. {desc}\nHazards: {hazards}. No signal: {nosignal}.",
        "ru": "{name} — {difficulty}, до {alt} м, {duration}. {desc}\nОпасности: {hazards}. Нет связи: {nosignal}.",
        "ky": "{name} — {difficulty}, {alt} м чейин, {duration}. {desc}\nКоркунучтар: {hazards}. Байланыш жок: {nosignal}.",
    },
    "translate_ask": {
        "en": "Write the phrase in quotes, e.g. translate \"Where is water?\" to Kyrgyz.",
        "ru": "Напишите фразу в кавычках, например: переведи «Где вода?» на кыргызский.",
        "ky": "Сөз айкашын тырмакчага жазыңыз, мисалы: «Где вода?» кыргызчага котор.",
    },
    "translate": {
        "en": "🇰🇬 {ky}\n🇷🇺 {ru}\n🇬🇧 {en}",
        "ru": "🇰🇬 {ky}\n🇷🇺 {ru}\n🇬🇧 {en}",
        "ky": "🇰🇬 {ky}\n🇷🇺 {ru}\n🇬🇧 {en}",
    },
}


def detect_route(db: Session, text: str) -> int | None:
    from sqlalchemy import select

    from app.models import Route

    t = text.lower()
    # Ala-Kul first: its full name also mentions Altyn-Arashan
    for key, slug in (("ala-kul", "ala-kul-pass-altyn-arashan"), ("ala-archa-ak-sai-waterfall", "ala-archa-ak-sai-waterfall"),
                      ("son-kul", "son-kul"), ("altyn-arashan", "altyn-arashan")):
        if any(k in t for k in ROUTE_KEYS[key]):
            return db.scalar(select(Route.id).where(Route.slug == slug))
    return None


def detect_intent(text: str) -> str:
    t = f" {text.lower()} "
    for name, keys in INTENTS:
        if any(k in t for k in keys):
            return name
    return "greeting"


def _target_lang(text: str, default: str) -> str:
    t = text.lower()
    if any(k in t for k in ("kyrgyz", "кыргыз", "кыргызча")):
        return "ky"
    if any(k in t for k in ("russian", "русск", "орусча")):
        return "ru"
    if any(k in t for k in ("english", "англ", "англисче")):
        return "en"
    return "ky" if default != "ky" else "ru"


def _quoted(text: str) -> str | None:
    m = re.search(r"[\"«“']([^\"»”']{2,200})[\"»”']", text)
    if m:
        return m.group(1)
    if ":" in text:
        return text.split(":", 1)[1].strip() or None
    return None


class RuleBasedEngine:
    name = "rule_based"

    def chat(self, db: Session, message: str, language: str | None = None, profile: dict | None = None,
             route_id: int | None = None) -> dict:
        lang = language or detect_language(message)
        profile = profile or {}
        intent = detect_intent(message)
        mentioned = detect_route(db, message)
        rid = mentioned or route_id
        if intent == "recommend" and mentioned and any(k in message.lower() for k in dict(INTENTS)["risk"]):
            intent = "risk"  # "is <route> a good/safe choice for me?" is about that route
        calls: list[dict] = []

        def tool(name, args):
            res = ai_tools.execute(db, name, args, lang, profile)
            calls.append({"name": name, "input": args})
            return res

        def route_names():
            return ", ".join(r["name"] for r in tool("list_routes", {})["routes"])

        reply: str
        extra: dict = {}
        if intent == "emergency":
            tr = tool("translate_phrase", {"text": message, "target_lang": "ky" if lang != "ky" else "ru"})
            sug = tr.get("suggested_phrase") or {"ky": tr.get("ky"), "ru": tr.get("ru")}
            reply = T["emergency"][lang] + f"\n🇰🇬 {sug.get('ky')}\n🇷🇺 {sug.get('ru')}\n☎️ 112"
            extra["show_sos_button"] = True
        elif intent == "translate":
            phrase = _quoted(message)
            if not phrase:
                reply = T["translate_ask"][lang]
            else:
                tr = tool("translate_phrase", {"text": phrase, "target_lang": _target_lang(message, lang)})
                reply = T["translate"][lang].format(ky=tr.get("ky") or "—", ru=tr.get("ru") or "—", en=tr.get("en") or "—")
                if tr.get("note"):
                    reply += f"\n({tr['note']})"
                extra["translation"] = tr
        elif intent == "altitude":
            reply = T["altitude"][lang]
        elif intent == "packing":
            reply = T["packing"][lang]
        elif intent in ("weather", "sun", "risk", "water") and rid is None:
            reply = T["ask_route"][lang].format(routes=route_names())
        elif intent == "weather":
            w = tool("get_weather", {"route_id": rid})
            days = "; ".join(
                f"{d['date']}: {d['temp_min_c']}…{d['temp_max_c']}°C"
                + (f", {d['description'][lang]}" if d.get("weather_code") is not None else "")
                + (f", {d['precipitation_sum_mm']} mm" if d.get("precipitation_sum_mm") is not None else "")
                for d in w["daily"]
            )
            cur = w["current"]
            wind = cur.get("wind_speed_kmh")
            reply = T["weather"][lang].format(
                route=w["route"], source=T["src_live" if w["source"] == "open-meteo" else "src_est"][lang],
                temp=cur.get("temperature_c"), wind=wind if wind is not None else "—",
                days=days, sunset=w["summary"].get("sunset_local"),
            )
        elif intent == "sun":
            w = tool("get_weather", {"route_id": rid})
            reply = T["sun"][lang].format(route=w["route"], sunrise=w["summary"]["sunrise_local"],
                                          sunset=w["summary"]["sunset_local"])
        elif intent == "risk":
            r = tool("assess_risk", {"route_id": rid})
            name = tool("get_route_details", {"route_id": rid})["name"]
            reply = T["risk"][lang].format(
                route=name, label=r["label"], score=r["score"],
                reasons="".join(f"\n• {x['message']}" for x in r["reasons"][:4]) or " —",
                recs="".join(f"\n• {x}" for x in r["recommendations"][:4]) or " —",
            )
            extra["risk"] = r
        elif intent == "water":
            d = tool("get_route_details", {"route_id": rid})
            pts = [w["name"] for w in d["waypoints"] if w["type"] == "water"]
            reply = T["water"][lang].format(route=d["name"], points=", ".join(pts) or "—")
        elif intent == "recommend" or (intent == "routes" and rid is None):
            recs = tool("recommend_routes", {})["recommendations"]
            lines = "\n".join(
                f"{'✅' if x['recommended'] else '⛔'} {x['name']} — {x['risk_label']}, {x['duration']} · {' '.join(x['why'][:2])}"
                for x in recs
            )
            reply = T["recommend"][lang].format(lines=lines)
            extra["recommendations"] = recs
        elif rid is not None:
            d = tool("get_route_details", {"route_id": rid})
            reply = T["route_info"][lang].format(
                name=d["name"], difficulty=d["difficulty"], alt=d["max_altitude_m"], duration=d["duration"],
                desc=d["description"], hazards=", ".join(d["hazards"]), nosignal=", ".join(d["no_signal_zones"]) or "—",
            )
        else:
            reply = T["greeting"][lang]
        return {"reply": reply, "engine": self.name, "intent": intent, "language": lang, "route_id": rid,
                "tool_calls": calls, **extra}
