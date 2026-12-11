"""SMS gateway webhook: POST /api/sms/incoming.

Point your SMS gateway (Twilio, an Android "SMS forwarder" phone, Infobip, ...) at this URL. Accepted bodies:
* JSON  {"from": "+996...", "text": "SOS! ... Trip: <token>"}   (also: message / body / Body / From)
* form  From=+996...&Body=...                                     (Twilio; answered with empty TwiML)
Set SMS_WEBHOOK_SECRET to require header `X-SMS-Secret` (or `?secret=`).
"""
from __future__ import annotations

import hmac

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import Response
from sqlalchemy.orm import Session

from app.config import get_settings
from app.database import get_db
from app.services import sms as sms_service

router = APIRouter(prefix="/api/sms", tags=["sms"])

TEXT_KEYS = ("text", "message", "body", "Body", "msg", "content")
FROM_KEYS = ("from", "From", "sender", "phone", "number", "msisdn")


def _pick(data: dict, keys: tuple[str, ...]) -> str | None:
    for k in keys:
        v = data.get(k)
        if v not in (None, ""):
            return str(v)
    return None


@router.post("/incoming")
async def incoming(request: Request, db: Session = Depends(get_db)):
    secret = get_settings().sms_webhook_secret
    if secret:
        got = request.headers.get("X-SMS-Secret") or request.query_params.get("secret") or ""
        if not hmac.compare_digest(got.encode(), secret.encode()):
            raise HTTPException(403, "bad secret")
    ctype = request.headers.get("content-type", "")
    is_form = ctype.startswith(("application/x-www-form-urlencoded", "multipart/form-data"))
    if is_form:
        data = dict(await request.form())
    else:
        try:
            data = await request.json()
        except ValueError:
            data = {"text": (await request.body()).decode("utf-8", "replace")}
        if not isinstance(data, dict):
            raise HTTPException(422, "JSON object expected")
    text = _pick(data, TEXT_KEYS)
    if not text:
        raise HTTPException(422, "SMS text is missing (fields: text / message / body)")
    result = sms_service.handle_incoming(db, _pick(data, FROM_KEYS), text[:1600])
    if is_form and "Body" in data:  # Twilio expects TwiML
        return Response('<?xml version="1.0" encoding="UTF-8"?><Response/>', media_type="application/xml")
    return result
