from __future__ import annotations

from datetime import datetime

from sqlalchemy import JSON, Boolean, DateTime, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database import Base
from app.utils import new_token, utcnow


class TripStatus:
    DRAFT = "draft"
    ACTIVE = "active"
    RETURNED = "returned"
    OVERDUE_USER = "overdue_user"
    OVERDUE_CONTACT = "overdue_contact"
    ALERT_RESCUE = "alert_rescue"
    CANCELLED = "cancelled"

    ALL = (DRAFT, ACTIVE, RETURNED, OVERDUE_USER, OVERDUE_CONTACT, ALERT_RESCUE, CANCELLED)
    IN_PROGRESS = (ACTIVE, OVERDUE_USER, OVERDUE_CONTACT, ALERT_RESCUE)
    OVERDUE = (OVERDUE_USER, OVERDUE_CONTACT, ALERT_RESCUE)
    TERMINAL = (RETURNED, CANCELLED)


class Trip(Base):
    __tablename__ = "trips"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    share_token: Mapped[str] = mapped_column(String(64), unique=True, index=True, default=lambda: new_token(12))
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    route_id: Mapped[int] = mapped_column(ForeignKey("routes.id"), index=True)
    group_size: Mapped[int] = mapped_column(Integer, default=1)
    group_members: Mapped[list] = mapped_column(JSON, default=list)
    start_time: Mapped[datetime] = mapped_column(DateTime)
    expected_return_time: Mapped[datetime] = mapped_column(DateTime, index=True)
    actual_start_time: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    returned_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    status: Mapped[str] = mapped_column(String(20), default=TripStatus.DRAFT, index=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    offline_package_downloaded: Mapped[bool] = mapped_column(Boolean, default=False)
    last_known_location: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    last_location_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    last_check_in_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    is_demo: Mapped[bool] = mapped_column(Boolean, default=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)

    user: Mapped["User"] = relationship(back_populates="trips")  # noqa: F821
    route: Mapped["Route"] = relationship()  # noqa: F821
    locations: Mapped[list["LocationUpdate"]] = relationship(  # noqa: F821
        back_populates="trip", cascade="all, delete-orphan", order_by="LocationUpdate.recorded_at"
    )
    alerts: Mapped[list["Alert"]] = relationship(  # noqa: F821
        back_populates="trip", cascade="all, delete-orphan", order_by="Alert.created_at"
    )
