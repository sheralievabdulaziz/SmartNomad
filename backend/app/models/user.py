from __future__ import annotations

from datetime import datetime

from sqlalchemy import Boolean, DateTime, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database import Base
from app.utils import new_token, utcnow


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str] = mapped_column(String(32), unique=True, index=True)
    password_hash: Mapped[str] = mapped_column(String(255))
    # Passwordless sign-in: the app's install id, so a phone without a number can still sync.
    device_id: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    country: Mapped[str | None] = mapped_column(String(80), nullable=True)
    language: Mapped[str] = mapped_column(String(2), default="en")
    experience_level: Mapped[str] = mapped_column(String(20), default="beginner")
    fitness_level: Mapped[str] = mapped_column(String(10), default="medium")
    days_in_kyrgyzstan: Mapped[int] = mapped_column(Integer, default=0)
    previous_altitude_experience: Mapped[bool] = mapped_column(Boolean, default=False)
    has_camping_gear: Mapped[bool] = mapped_column(Boolean, default=False)
    emergency_contact_name: Mapped[str | None] = mapped_column(String(120), nullable=True)
    emergency_contact_phone: Mapped[str | None] = mapped_column(String(32), nullable=True)
    emergency_contact_telegram_chat_id: Mapped[str | None] = mapped_column(String(64), nullable=True)
    telegram_chat_id: Mapped[str | None] = mapped_column(String(64), nullable=True)
    # @usernames seen when the chats were linked through the bot (shown in the app's profile).
    telegram_username: Mapped[str | None] = mapped_column(String(64), nullable=True)
    emergency_contact_telegram_username: Mapped[str | None] = mapped_column(String(64), nullable=True)
    # one-time codes used in t.me/<bot>?start=<code> deep links
    contact_link_code: Mapped[str] = mapped_column(String(64), unique=True, default=lambda: "c_" + new_token(9))
    self_link_code: Mapped[str] = mapped_column(String(64), unique=True, default=lambda: "u_" + new_token(9))
    medical_info: Mapped[str | None] = mapped_column(Text, nullable=True)
    pledge_accepted_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    is_demo: Mapped[bool] = mapped_column(Boolean, default=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)

    trips: Mapped[list[Trip]] = relationship(back_populates="user", cascade="all, delete-orphan")  # noqa: F821
