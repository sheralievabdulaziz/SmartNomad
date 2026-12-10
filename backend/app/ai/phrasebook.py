"""Offline phrasebook ky / ru / en. `important=True` phrases are emergency-critical:
the translator always returns BOTH Kyrgyz and Russian for them (locals may speak either)."""
from __future__ import annotations

PHRASES: list[dict] = [
    # --- emergency -------------------------------------------------------------------------
    {"id": "help", "category": "emergency", "important": True,
     "ky": "Жардам бериңиздер!", "ru": "Помогите!", "en": "Help!"},
    {"id": "call_rescue", "category": "emergency", "important": True,
     "ky": "Куткаруучуларды чакырыңыз!", "ru": "Вызовите спасателей!", "en": "Call the rescue service!"},
    {"id": "call_ambulance", "category": "emergency", "important": True,
     "ky": "Тез жардам чакырыңыз!", "ru": "Вызовите скорую помощь!", "en": "Call an ambulance!"},
    {"id": "need_doctor", "category": "emergency", "important": True,
     "ky": "Мага дарыгер керек.", "ru": "Мне нужен врач.", "en": "I need a doctor."},
    {"id": "injured", "category": "emergency", "important": True,
     "ky": "Мен жаракат алдым.", "ru": "Я травмирован.", "en": "I am injured."},
    {"id": "friend_help", "category": "emergency", "important": True,
     "ky": "Досума жардам керек.", "ru": "Моему другу нужна помощь.", "en": "My friend needs help."},
    {"id": "lost", "category": "emergency", "important": True,
     "ky": "Мен адашып калдым.", "ru": "Я заблудился.", "en": "I am lost."},
    {"id": "altitude_sickness", "category": "emergency", "important": True,
     "ky": "Мени тоо оорусу кармады.", "ru": "У меня горная болезнь.", "en": "I have altitude sickness."},
    {"id": "cold", "category": "emergency", "important": True,
     "ky": "Мен абдан үшүп жатам.", "ru": "Мне очень холодно.", "en": "I am very cold."},
    {"id": "call_police", "category": "emergency", "important": True,
     "ky": "Милицияны чакырыңыз!", "ru": "Вызовите полицию!", "en": "Call the police!"},
    {"id": "allergy", "category": "emergency", "important": True,
     "ky": "Менде аллергия бар.", "ru": "У меня аллергия.", "en": "I have an allergy."},
    {"id": "emergency_number", "category": "emergency", "important": True,
     "ky": "Өзгөчө кырдаал номери — 112.", "ru": "Номер экстренной службы — 112.", "en": "The emergency number is 112."},
    # --- navigation ------------------------------------------------------------------------
    {"id": "where_trail", "category": "navigation", "important": False,
     "ky": "Жол кайда?", "ru": "Где тропа?", "en": "Where is the trail?"},
    {"id": "nearest_village", "category": "navigation", "important": False,
     "ky": "Эң жакын айыл кайда?", "ru": "Где ближайшее село?", "en": "Where is the nearest village?"},
    {"id": "how_far", "category": "navigation", "important": False,
     "ky": "Канча алыс?", "ru": "Как далеко?", "en": "How far is it?"},
    {"id": "road_dangerous", "category": "navigation", "important": False,
     "ky": "Жол коркунучтуубу?", "ru": "Дорога опасная?", "en": "Is the road dangerous?"},
    {"id": "signal_here", "category": "navigation", "important": False,
     "ky": "Бул жерде байланыш барбы?", "ru": "Здесь есть связь?", "en": "Is there mobile signal here?"},
    {"id": "where_water", "category": "navigation", "important": False,
     "ky": "Суу кайда?", "ru": "Где вода?", "en": "Where is water?"},
    {"id": "water_safe", "category": "navigation", "important": False,
     "ky": "Бул сууну ичсе болобу?", "ru": "Эту воду можно пить?", "en": "Is this water safe to drink?"},
    # --- accommodation ---------------------------------------------------------------------
    {"id": "overnight", "category": "accommodation", "important": False,
     "ky": "Кайда түнөсөм болот?", "ru": "Где можно переночевать?", "en": "Where can I stay overnight?"},
    {"id": "tent_here", "category": "accommodation", "important": False,
     "ky": "Бул жерге чатыр тиксем болобу?", "ru": "Можно здесь поставить палатку?", "en": "Can I put up a tent here?"},
    {"id": "need_horse", "category": "accommodation", "important": False,
     "ky": "Мага ат керек.", "ru": "Мне нужна лошадь.", "en": "I need a horse."},
    {"id": "hold_dog", "category": "accommodation", "important": False,
     "ky": "Итиңизди кармап туруңузчу.", "ru": "Пожалуйста, придержите собаку.", "en": "Please hold your dog."},
    # --- basic -----------------------------------------------------------------------------
    {"id": "hello", "category": "basic", "important": False,
     "ky": "Саламатсызбы!", "ru": "Здравствуйте!", "en": "Hello!"},
    {"id": "thanks", "category": "basic", "important": False,
     "ky": "Рахмат!", "ru": "Спасибо!", "en": "Thank you!"},
    {"id": "yes", "category": "basic", "important": False, "ky": "Ооба", "ru": "Да", "en": "Yes"},
    {"id": "no", "category": "basic", "important": False, "ky": "Жок", "ru": "Нет", "en": "No"},
    {"id": "how_much", "category": "basic", "important": False,
     "ky": "Канча турат?", "ru": "Сколько стоит?", "en": "How much does it cost?"},
    {"id": "dont_understand", "category": "basic", "important": False,
     "ky": "Мен түшүнбөйм.", "ru": "Я не понимаю.", "en": "I don't understand."},
]

# Single words for approximate word-by-word fallback.
GLOSSARY: list[tuple[str, str, str]] = [
    ("жардам", "помощь", "help"), ("суу", "вода", "water"), ("нан", "хлеб", "bread"), ("жол", "дорога", "road"),
    ("тоо", "гора", "mountain"), ("көл", "озеро", "lake"), ("ашуу", "перевал", "pass"), ("айыл", "село", "village"),
    ("дарыгер", "врач", "doctor"), ("ооруйт", "болит", "hurts"), ("бут", "нога", "leg"), ("кол", "рука", "arm"),
    ("баш", "голова", "head"), ("суук", "холодно", "cold"), ("ат", "лошадь", "horse"), ("чатыр", "палатка", "tent"),
    ("боз үй", "юрта", "yurt"), ("кар", "снег", "snow"), ("жаан", "дождь", "rain"), ("шамал", "ветер", "wind"),
    ("коркунуч", "опасность", "danger"), ("кайда", "где", "where"), ("мен", "я", "i"), ("биз", "мы", "we"),
    ("ооба", "да", "yes"), ("жок", "нет", "no"), ("рахмат", "спасибо", "thanks"), ("байланыш", "связь", "signal"),
    ("телефон", "телефон", "phone"), ("милиция", "полиция", "police"), ("тез жардам", "скорая", "ambulance"),
]

EMERGENCY_KEYWORDS = {
    "help", "sos", "emergency", "injured", "injury", "hurt", "bleeding", "broken", "lost", "doctor", "ambulance",
    "rescue", "police", "accident", "помогите", "помощь", "спасите", "травма", "кровь", "сломал", "заблудил",
    "врач", "скорая", "спасател", "полиц", "авария", "жардам", "куткар", "дарыгер", "жаракат", "адаш", "кырсык",
    "милиция", "тез жардам",
}
