"""Telegram Bot API client. With an empty TELEGRAM_BOT_TOKEN everything runs in explicit DEMO MODE:
messages are never sent, they are only stored in the `notifications` table."""
from __future__ import annotations

import html
import logging
import re

import httpx

from app.config import get_settings
from app.models import NotificationStatus

log = logging.getLogger("safetrek.telegram")
API = "https://api.telegram.org/bot{token}/{method}"


def is_demo_mode() -> bool:
    return not get_settings().telegram_enabled


_URL_RE = re.compile(r"https?://[^\s<>\"']+")
_TRAILING = ".,;:!?)»”'"


def to_html(text: str) -> str:
    """Plain text -> Telegram HTML with every URL as ONE clickable <a> link.

    Telegram's auto-linking (and Markdown) breaks share tokens that contain `_` or end with `-`, which cut the
    public trip URL in half. Explicit anchors keep the full https://<host>/trip/<token> clickable."""
    out: list[str] = []
    pos = 0
    for m in _URL_RE.finditer(text):
        url = m.group(0).rstrip(_TRAILING)
        end = m.start() + len(url)
        out.append(html.escape(text[pos:m.start()], quote=False))
        out.append(f'<a href="{html.escape(url, quote=True)}">{html.escape(url, quote=False)}</a>')
        pos = end
    out.append(html.escape(text[pos:], quote=False))
    return "".join(out)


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
            json={"chat_id": chat_id, "text": to_html(text[:3800]), "parse_mode": "HTML",
                  "disable_web_page_preview": True},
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
    return f"https://t.me/{get_settings().telegram_bot_username.lstrip('@')}?start={code}"


def watch_link(share_token: str) -> str:
    """Invite for a relative/friend: opening it and pressing Start links their chat to this trip."""
    return deep_link(f"watch_{share_token}")
