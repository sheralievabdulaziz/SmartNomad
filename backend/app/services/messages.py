"""Localised notification texts (ky / ru / en)."""
from __future__ import annotations

DISCLAIMER = {
    "ky": "Бул Safe Trek KG автоматтык билдирүүсү, расмий куткаруу кызматы эмес. Өзгөчө кырдаалда 112 чалыңыз.",
    "ru": "Это автоматическое сообщение Safe Trek KG, не официальная служба спасения. В экстренной ситуации звоните 112.",
    "en": "Automated message from Safe Trek KG — not an official emergency service. In an emergency call 112.",
}

TEMPLATES = {
    "level1": {
        "ky": "⏰ {name}, сиз {route} маршрутунан {expected} (UTC) кайтышыңыз керек эле. Баары жайындабы? "
              "Колдонмодо «Кайттым» же «Узартуу» басыңыз. {minutes} мүнөттөн кийин жакыныңызга кабар берилет.",
        "ru": "⏰ {name}, вы должны были вернуться с маршрута «{route}» к {expected} (UTC). Всё в порядке? "
              "Нажмите «Я вернулся» или «Продлить» в приложении. Через {minutes} мин. мы уведомим вашего близкого.",
        "en": "⏰ {name}, you were expected back from “{route}” by {expected} UTC. Are you OK? "
              "Tap “I'm back” or “Extend” in the app. Your emergency contact will be notified in {minutes} min.",
    },
    "level2": {
        "ky": "⚠️ {contact}, {name} {route} маршрутунан убагында кайткан жок (күтүлгөн: {expected} UTC).\n"
              "Акыркы белгилүү жайгашуу: {coords} ({loc_time}).\nКарта: {maps}\nСапар барагы: {link}\n"
              "Байланыша албасаңыз, 112 чалыңыз.",
        "ru": "⚠️ {contact}, {name} не вернулся(ась) вовремя с маршрута «{route}» (ожидалось: {expected} UTC).\n"
              "Последняя известная позиция: {coords} ({loc_time}).\nКарта: {maps}\nСтраница похода: {link}\n"
              "Если не можете связаться — звоните 112.",
        "en": "⚠️ {contact}, {name} has not returned from “{route}” on time (expected {expected} UTC).\n"
              "Last known location: {coords} ({loc_time}).\nMap: {maps}\nLive trip page: {link}\n"
              "If you cannot reach them, call 112.",
    },
    "level2_tourist": {
        "ky": "📣 Жакыныңызга ({contact}) кабар жөнөтүлдү. Коопсуз болсоңуз, «Кайттым» басыңыз.",
        "ru": "📣 Ваш близкий ({contact}) уведомлён. Если вы в безопасности, нажмите «Я вернулся».",
        "en": "📣 Your emergency contact ({contact}) has been notified. If you are safe, tap “I'm back”.",
    },
    "level3": {
        "ky": "🚨 [DEMO RESCUE] Деңгээл 3: {name}, топ {group} киши, маршрут {route}. Күтүлгөн: {expected} UTC. "
              "Акыркы жайгашуу: {coords} ({loc_time}). Панель: {dashboard}",
        "ru": "🚨 [DEMO RESCUE] Уровень 3: {name}, группа {group} чел., маршрут «{route}». Ожидалось: {expected} UTC. "
              "Последняя позиция: {coords} ({loc_time}). Панель: {dashboard}",
        "en": "🚨 [DEMO RESCUE] Level 3: {name}, group of {group}, route “{route}”. Expected back {expected} UTC. "
              "Last position: {coords} ({loc_time}). Dashboard: {dashboard}",
    },
    "sos": {
        "ky": "🆘 SOS! {name} ({route}) жардам сурап жатат. Жайгашуу: {coords} ({loc_time}). Карта: {maps} "
              "Сапар: {link}",
        "ru": "🆘 SOS! {name} (маршрут «{route}») просит помощи. Позиция: {coords} ({loc_time}). Карта: {maps} "
              "Поход: {link}",
        "en": "🆘 SOS! {name} (route “{route}”) requested help. Position: {coords} ({loc_time}). Map: {maps} "
              "Trip: {link}",
    },
    "sos_tourist": {
        "ky": "🆘 SOS кабыл алынды. Жакыныңызга жана куткаруучулар панелине жөнөтүлдү. Мүмкүн болсо 112 чалыңыз.",
        "ru": "🆘 SOS получен. Уведомлены ваш близкий и панель спасателей. Если возможно, звоните 112.",
        "en": "🆘 SOS received. Your contact and the rescue dashboard were notified. If possible, call 112.",
    },
    "safe": {
        "ky": "✅ {name} коопсуз кайтты ({route}). Тынчсызданбаңыз. Рахмат!",
        "ru": "✅ {name} благополучно вернулся(ась) с маршрута «{route}». Отбой тревоги. Спасибо!",
        "en": "✅ {name} is back safely from “{route}”. Alert cancelled. Thank you!",
    },
    "extended": {
        "ky": "ℹ️ {name} сапарын {expected} UTC чейин узартты ({route}). Эскертүү жокко чыгарылды.",
        "ru": "ℹ️ {name} продлил(а) поход «{route}» до {expected} UTC. Тревога отменена.",
        "en": "ℹ️ {name} extended the “{route}” trip until {expected} UTC. Alert cancelled.",
    },
    "rescue_resolved": {
        "ky": "✅ [DEMO RESCUE] {name} ({route}) — тревога жабылды: {reason}.",
        "ru": "✅ [DEMO RESCUE] {name} («{route}») — тревога закрыта: {reason}.",
        "en": "✅ [DEMO RESCUE] {name} (“{route}”) — alert closed: {reason}.",
    },
    "linked_contact": {
        "ky": "✅ Сиз {name} үчүн өзгөчө кырдаал байланышы катары туташтыңыз. Safe Trek KG.",
        "ru": "✅ Вы подключены как экстренный контакт для {name}. Safe Trek KG.",
        "en": "✅ You are now linked as the emergency contact for {name}. Safe Trek KG.",
    },
    "linked_self": {
        "ky": "✅ Telegram аккаунтуңуз Safe Trek KG менен туташты, {name}.",
        "ru": "✅ Ваш Telegram подключён к Safe Trek KG, {name}.",
        "en": "✅ Your Telegram is now linked to Safe Trek KG, {name}.",
    },
}


def render(key: str, lang: str, with_disclaimer: bool = False, **kw) -> str:
    lang = lang if lang in ("ky", "ru", "en") else "en"
    text = TEMPLATES[key][lang].format(**kw)
    if with_disclaimer:
        text += "\n\n" + DISCLAIMER[lang]
    return text
