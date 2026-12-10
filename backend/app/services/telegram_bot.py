"""Handles incoming Telegram updates: `/start <code>` links a chat to a tourist or their emergency contact."""
from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import User
from app.services import messages, telegram

HELP = (
    "Safe Trek KG 🏔\nExplore Kyrgyzstan. Stay Safe. Stay Connected.\n\n"
    "Open the link from the Safe Trek KG app to connect this chat.\n"
    "Откройте ссылку из приложения Safe Trek KG, чтобы подключить этот чат.\n"
    "Бул чатты туташтыруу үчүн Safe Trek KG колдонмосундагы шилтемени ачыңыз."
)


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
    if role == "emergency_contact":
        user.emergency_contact_telegram_chat_id = chat_id
        reply = messages.render("linked_contact", user.language, name=user.name)
    else:
        user.telegram_chat_id = chat_id
        reply = messages.render("linked_self", user.language, name=user.name)
    db.commit()
    telegram.send_message(chat_id, reply)
    return {"handled": True, "role": role, "user_id": user.id}
