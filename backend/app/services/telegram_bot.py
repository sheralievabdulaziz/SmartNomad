"""Handles incoming Telegram updates: `/start <code>` links a chat to a tourist or their emergency contact."""
from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Trip, User
from app.services import messages, telegram

HELP = (
    "Safe Trek KG 🏔\nExplore Kyrgyzstan. Stay Safe. Stay Connected.\n\n"
    "Open the link from the Safe Trek KG app to connect this chat.\n"
    "Откройте ссылку из приложения Safe Trek KG, чтобы подключить этот чат.\n"
    "Бул чатты туташтыруу үчүн Safe Trek KG колдонмосундагы шилтемени ачыңыз."
)


def _username(who: dict) -> str | None:
    name = (who.get("username") or "").strip().lstrip("@")
    return name[:64] or None


def process_update(db: Session, update: dict) -> dict:
    msg = update.get("message") or update.get("edited_message") or {}
    text = (msg.get("text") or "").strip()
    chat_id = (msg.get("chat") or {}).get("id")
    if chat_id is None:
        return {"handled": False, "reason": "no chat"}
    chat_id = str(chat_id)
    if not text.startswith("/start"):
        telegram.send_message(chat_id, HELP)
        return {"handled": False, "reason": "not a /start command"}
    parts = text.split(maxsplit=1)
    code = parts[1].strip() if len(parts) > 1 else ""
    if code.startswith("watch_"):
        return _link_watcher(db, chat_id, code[len("watch_"):], msg.get("from") or {})
    user = None
    role = None
    if code.startswith("c_"):
        user = db.scalar(select(User).where(User.contact_link_code == code))
        role = "emergency_contact"
    elif code.startswith("u_"):
        user = db.scalar(select(User).where(User.self_link_code == code))
        role = "tourist"
    if user is None:
        telegram.send_message(chat_id, HELP)
        return {"handled": False, "reason": "unknown code"}
    username = _username(msg.get("from") or msg.get("chat") or {})
    if role == "emergency_contact":
        user.emergency_contact_telegram_chat_id = chat_id
        user.emergency_contact_telegram_username = username
        reply = messages.render("linked_contact", user.language, name=user.name)
    else:
        user.telegram_chat_id = chat_id
        user.telegram_username = username
        reply = messages.render("linked_self", user.language, name=user.name)
    db.commit()
    telegram.send_message(chat_id, reply)
    return {"handled": True, "role": role, "user_id": user.id}


def _link_watcher(db: Session, chat_id: str, token: str, sender: dict) -> dict:
    """`/start watch_<share_token>`: a relative/friend becomes the emergency contact of this one trip."""
    from app.services.safety_engine import _ctx

    trip = db.scalar(select(Trip).where(Trip.share_token == token)) if token else None
    if trip is None:
        lang = (sender.get("language_code") or "en")[:2]
        telegram.send_message(chat_id, messages.render("watch_unknown", lang if lang in ("ky", "ru") else "en"))
        return {"handled": False, "reason": "unknown trip"}
    trip.emergency_telegram_chat_id = chat_id
    owner = trip.user
    if owner is not None and not owner.emergency_contact_telegram_chat_id:
        # The first relative who follows a trip also becomes the profile's emergency contact.
        owner.emergency_contact_telegram_chat_id = chat_id
        owner.emergency_contact_telegram_username = _username(sender)
    db.commit()
    lang = trip.user.language
    telegram.send_message(chat_id, messages.render("linked_watch", lang, **_ctx(trip)))
    return {"handled": True, "role": "trip_emergency_contact", "trip_id": trip.id}
