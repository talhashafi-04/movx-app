"""Database tables. They follow the entity-relationship design in the FYP-1 report (Sec. 5.7):
users (coaches and admins), bowlers, net sessions, deliveries and their results, plus settings and an audit log."""

import uuid
from datetime import UTC, datetime

from sqlalchemy import JSON, Boolean, DateTime, Float, ForeignKey, Index, Integer, String, Text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship

JsonType = JSON().with_variant(JSONB(), "postgresql")


def now() -> datetime:
    return datetime.now(UTC)


def new_id() -> str:
    return str(uuid.uuid4())


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    email: Mapped[str] = mapped_column(String(254), unique=True, index=True)
    name: Mapped[str] = mapped_column(String(120))
    academy: Mapped[str] = mapped_column(String(160), default="")
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(16), default="coach")  # coach | admin
    status: Mapped[str] = mapped_column(String(16), default="pending")  # pending | active | disabled
    must_change_password: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    last_login_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_id)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Bowler(Base):
    __tablename__ = "bowlers"

    # Ids are made on the phone (UUIDs) so a coach can add bowlers offline and sync later.
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    coach_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    alias: Mapped[str] = mapped_column(String(120))
    arm: Mapped[str] = mapped_column(String(8), default="right")  # right | left
    style: Mapped[str] = mapped_column(String(8), default="pace")  # pace | spin
    under18: Mapped[bool] = mapped_column(Boolean, default=False)
    consent: Mapped[bool] = mapped_column(Boolean, default=False)
    consent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    notes: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now)

    coach: Mapped[User] = relationship()


class NetSession(Base):
    __tablename__ = "sessions"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    coach_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    location: Mapped[str] = mapped_column(String(160), default="")
    camera: Mapped[str] = mapped_column(String(160), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now)


class Delivery(Base):
    """One analysed delivery: the AH/BR result, the thresholds it was judged with, the delivery-window
    keypoints, and the admin's review. The window's frames are stored as files (see media.py)."""

    __tablename__ = "deliveries"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    coach_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    bowler_id: Mapped[str] = mapped_column(ForeignKey("bowlers.id", ondelete="CASCADE"), index=True)
    session_id: Mapped[str | None] = mapped_column(ForeignKey("sessions.id", ondelete="SET NULL"), index=True)
    recorded_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)
    source: Mapped[str] = mapped_column(String(255), default="")
    frame_count: Mapped[int] = mapped_column(Integer)
    width: Mapped[int] = mapped_column(Integer)
    height: Mapped[int] = mapped_column(Integer)
    window_start: Mapped[int] = mapped_column(Integer)
    window_end: Mapped[int] = mapped_column(Integer)
    ah: Mapped[int] = mapped_column(Integer)
    br: Mapped[int] = mapped_column(Integer)
    corrected_ah: Mapped[int | None] = mapped_column(Integer)
    corrected_br: Mapped[int | None] = mapped_column(Integer)
    ah_score: Mapped[float] = mapped_column(Float)
    br_score: Mapped[float] = mapped_column(Float)
    ah_spread: Mapped[int] = mapped_column(Integer)
    br_spread: Mapped[int] = mapped_column(Integer)
    min_score: Mapped[float] = mapped_column(Float)
    max_spread: Mapped[int] = mapped_column(Integer)
    pass2_model: Mapped[str] = mapped_column(String(120), default="")
    accelerator: Mapped[str] = mapped_column(String(40), default="")
    pass1_ms: Mapped[int] = mapped_column(Integer, default=0)
    pass2_ms: Mapped[int] = mapped_column(Integer, default=0)
    app_version: Mapped[str] = mapped_column(String(40), default="")
    keypoints: Mapped[list] = mapped_column(JsonType)
    frames_uploaded: Mapped[int] = mapped_column(Integer, default=0)
    bin: Mapped[str | None] = mapped_column(String(16))  # clean | degraded | reject
    label_ah: Mapped[int | None] = mapped_column(Integer)
    label_br: Mapped[int | None] = mapped_column(Integer)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    reviewed_by: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now)

    bowler: Mapped[Bowler] = relationship()
    coach: Mapped[User] = relationship(foreign_keys=[coach_id])
    reviewer: Mapped[User | None] = relationship(foreign_keys=[reviewed_by])

    __table_args__ = (Index("ix_deliveries_coach_recorded", "coach_id", "recorded_at"),)

    @property
    def final_ah(self) -> int:
        return self.corrected_ah if self.corrected_ah is not None else self.ah

    @property
    def final_br(self) -> int:
        return self.corrected_br if self.corrected_br is not None else self.br

    @property
    def needs_check(self) -> bool:
        return (
            self.ah_score < self.min_score
            or self.br_score < self.min_score
            or self.ah_spread > self.max_spread
            or self.br_spread > self.max_spread
        )


class Setting(Base):
    __tablename__ = "settings"

    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    value: Mapped[dict | list | str | int | float | bool] = mapped_column(JsonType)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now)
    updated_by: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))


class AuditEvent(Base):
    __tablename__ = "audit_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, index=True)
    user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    action: Mapped[str] = mapped_column(String(64))
    target_type: Mapped[str] = mapped_column(String(32), default="")
    target_id: Mapped[str] = mapped_column(String(64), default="")
    detail: Mapped[dict] = mapped_column(JsonType, default=dict)
