from __future__ import annotations

import hmac

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session

from app.config import get_settings
from app.database import get_db
from app.models import User
from app.security.deps import get_current_user
from app.services import telegram
from app.services.telegram_bot import process_update

router = APIRouter(prefix="/api/telegram", tags=["telegram"])


@router.get("/status")
def status() -> dict:
    s = get_settings()
    return {
        "mode": "DEMO MODE" if telegram.is_demo_mode() else "live",
        "bot_username": s.telegram_bot_username,
        "rescue_channel_configured": bool(s.telegram_rescue_chat_id),
        "note": "In DEMO MODE nothing is sent; all messages are stored in the notifications table.",
    }


@router.get("/link")
def link(user: User = Depends(get_current_user)) -> dict:
    """Deep links: send `contact_link` to your emergency contact; open `self_link` yourself."""
    return {
        "mode": "DEMO MODE" if telegram.is_demo_mode() else "live",
        "contact_link": telegram.deep_link(user.contact_link_code),
        "self_link": telegram.deep_link(user.self_link_code),
        "contact_linked": bool(user.emergency_contact_telegram_chat_id),
        "self_linked": bool(user.telegram_chat_id),
    }


@router.post("/webhook")
async def webhook(request: Request, db: Session = Depends(get_db)) -> dict:
    secret = get_settings().telegram_webhook_secret
    if secret:
        got = request.headers.get("X-Telegram-Bot-Api-Secret-Token", "")
        if not hmac.compare_digest(got.encode(), secret.encode()):
            raise HTTPException(403, "bad secret")
    update = await request.json()
    return process_update(db, update)
