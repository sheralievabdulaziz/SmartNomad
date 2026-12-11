from __future__ import annotations

from sqlalchemy.orm import Session

from app.models import Alert, Notification, NotificationStatus, Trip, User
from app.services import telegram
from app.utils import utcnow


def _record(db: Session, **kw) -> Notification:
    n = Notification(**kw)
    db.add(n)
    db.flush()
    return n


def notify_tourist(db: Session, trip: Trip, text: str, level: int | None, alert: Alert | None = None) -> list[Notification]:
    """In-app notification (the mobile app polls /api/notifications) + Telegram if the tourist linked it."""
    user: User = trip.user
    out = [
        _record(
            db, trip_id=trip.id, user_id=user.id, alert_id=alert.id if alert else None, level=level,
            channel="in_app", recipient_type="tourist", recipient=f"user:{user.id}", message=text,
            status=NotificationStatus.SENT, sent_at=utcnow(), is_demo=trip.is_demo,
        )
    ]
    if user.telegram_chat_id or telegram.is_demo_mode():
        out.append(_telegram(db, trip, user.telegram_chat_id, "tourist", text, level, alert))
    return out


def notify_contact(db: Session, trip: Trip, text: str, level: int | None, alert: Alert | None = None) -> Notification:
    return _telegram(db, trip, trip.user.emergency_contact_telegram_chat_id, "emergency_contact", text, level, alert)


def notify_trip_contact(
    db: Session, trip: Trip, text: str, level: int | None, alert: Alert | None = None
) -> Notification | None:
    """The personal emergency contact linked to THIS trip (t.me/<bot>?start=watch_<token> or a typed chat id).
    Skipped when it is the same chat that already receives the message as the profile contact or rescue channel."""
    from app.config import get_settings

    chat = trip.emergency_telegram_chat_id
    if not chat:
        return None
    if chat in (trip.user.emergency_contact_telegram_chat_id, get_settings().telegram_rescue_chat_id or None):
        return None
    return _telegram(db, trip, chat, "trip_emergency_contact", text, level, alert)


def notify_rescue_channel(db: Session, trip: Trip, text: str, level: int | None, alert: Alert | None = None) -> Notification:
    from app.config import get_settings

    chat = get_settings().telegram_rescue_chat_id or None
    return _telegram(db, trip, chat, "rescue_channel", text, level, alert)


def _telegram(db, trip, chat_id, recipient_type, text, level, alert) -> Notification:
    # Demo trips are only logged unless DEMO_SEND_TELEGRAM=true.
    from app.config import get_settings

    if trip.is_demo and not get_settings().demo_send_telegram:
        status, error = NotificationStatus.DEMO_LOGGED, None
    else:
        status, error = telegram.send_message(chat_id, text)
    return _record(
        db, trip_id=trip.id, user_id=trip.user_id, alert_id=alert.id if alert else None, level=level,
        channel="telegram", recipient_type=recipient_type, recipient=chat_id or f"{recipient_type} (not linked)",
        message=text, status=status, error=error, is_demo=trip.is_demo,
        sent_at=utcnow() if status == NotificationStatus.SENT else None,
    )
