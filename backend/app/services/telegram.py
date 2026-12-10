"""Telegram Bot API client. With an empty TELEGRAM_BOT_TOKEN everything runs in explicit DEMO MODE:
messages are never sent, they are only stored in the `notifications` table."""
from __future__ import annotations

import logging

import httpx

from app.config import get_settings
from app.models import NotificationStatus

log = logging.getLogger("safetrek.telegram")
API = "https://api.telegram.org/bot{token}/{method}"


def is_demo_mode() -> bool:
    return not get_settings().telegram_enabled


def send_message(chat_id: str | None, text: str) -> tuple[str, str | None]:
    """Returns (status, error)."""
    s = get_settings()
    if not s.telegram_enabled:
        log.info("[TELEGRAM DEMO MODE] to=%s: %s", chat_id or "-", text.replace("\n", " ")[:200])
        return NotificationStatus.DEMO_LOGGED, None
    if not chat_id:
        return NotificationStatus.SKIPPED, "recipient has not linked Telegram (/start)"
    try:
        r = httpx.post(
            API.format(token=s.telegram_bot_token, method="sendMessage"),
            json={"chat_id": chat_id, "text": text[:4000], "disable_web_page_preview": True},
            timeout=10,
        )
        data = r.json() if r.headers.get("content-type", "").startswith("application/json") else {}
        if r.status_code == 200 and data.get("ok"):
            return NotificationStatus.SENT, None
        return NotificationStatus.FAILED, f"telegram error {r.status_code}: {data.get('description', '')}"[:500]
    except httpx.HTTPError as exc:  # never include the token in logs
        return NotificationStatus.FAILED, f"telegram transport error: {type(exc).__name__}"


def get_updates(offset: int | None) -> list[dict]:
    s = get_settings()
    if not s.telegram_enabled:
        return []
    params = {"timeout": 0, "allowed_updates": '["message"]'}
    if offset is not None:
        params["offset"] = offset
    try:
        r = httpx.get(API.format(token=s.telegram_bot_token, method="getUpdates"), params=params, timeout=15)
        data = r.json()
        return data.get("result", []) if data.get("ok") else []
    except (httpx.HTTPError, ValueError):
        return []


def deep_link(code: str) -> str:
    return f"https://t.me/{get_settings().telegram_bot_username}?start={code}"
