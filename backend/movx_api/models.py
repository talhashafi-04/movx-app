"""Database tables. They follow the entity-relationship design in the FYP-1 report (Sec. 5.7):
users (coaches and admins), bowlers, net sessions, deliveries and their results, plus settings and an audit log."""

import uuid
from datetime import UTC, datetime

from sqlalchemy import JSON, Boolean, DateTime, Float, ForeignKey, Index, Integer, String, Text, false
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
    # 1.15: the consent record (FR-M10-02): who gave it, the child's own agreement, research purpose, review.
    consent_by: Mapped[str] = mapped_column(String(10), default="bowler", server_default="bowler")  # bowler | guardian
    guardian_name: Mapped[str] = mapped_column(String(120), default="", server_default="")
    child_agrees: Mapped[bool | None] = mapped_column(Boolean)
    consent_research: Mapped[bool] = mapped_column(Boolean, default=False, server_default=false())
    consent_reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    notes: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now, index=True)
    # 1.16 (revision 0006): bumped on every change; a phone sends it back as If-Match so a stale write gets 409.
    version: Mapped[int] = mapped_column(Integer, default=1, server_default="1")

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
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now, index=True)
    # 1.16 (revision 0006): bumped on every change; a phone sends it back as If-Match so a stale write gets 409.
    version: Mapped[int] = mapped_column(Integer, default=1, server_default="1")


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
    # Before 1.16 the window keypoints lived here; new rows keep them in delivery_keypoints (revision 0006) so
    # lists never load them. The column stays until the contract revision; read through window_keypoints.
    keypoints: Mapped[list | None] = mapped_column(JsonType, deferred=True)
    # 1.13 (revision 0002): capture and provenance. Null on rows from older phones (240 fps was assumed).
    capture_fps: Mapped[float | None] = mapped_column(Float)
    play_fps: Mapped[float | None] = mapped_column(Float)
    fps: Mapped[float | None] = mapped_column(Float)
    fps_assumed: Mapped[bool | None] = mapped_column(Boolean)
    duration_ms: Mapped[int | None] = mapped_column(Integer)
    arm_visibility: Mapped[float | None] = mapped_column(Float)
    policy_version: Mapped[int | None] = mapped_column(Integer)
    models: Mapped[dict | None] = mapped_column(JsonType)
    delivery_type: Mapped[str | None] = mapped_column(String(40))  # 1.15, the screening set (F1)
    frames_deleted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))  # retention (FR-M10-05)
    frames_uploaded: Mapped[int] = mapped_column(Integer, default=0)
    bin: Mapped[str | None] = mapped_column(String(16))  # clean | degraded | reject
    label_ah: Mapped[int | None] = mapped_column(Integer)
    label_br: Mapped[int | None] = mapped_column(Integer)
    reviewed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    reviewed_by: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now, index=True)
    # 1.16 (revision 0006): bumped on every change; a phone sends it back as If-Match so a stale write gets 409.
    version: Mapped[int] = mapped_column(Integer, default=1, server_default="1")

    bowler: Mapped[Bowler] = relationship()
    coach: Mapped[User] = relationship(foreign_keys=[coach_id])
    reviewer: Mapped[User | None] = relationship(foreign_keys=[reviewed_by])
    measurement: Mapped["Measurement | None"] = relationship(cascade="all, delete-orphan", passive_deletes=True)
    kp: Mapped["DeliveryKeypoints | None"] = relationship(cascade="all, delete-orphan", passive_deletes=True)
    marks: Mapped[list["EventMark"]] = relationship(cascade="all, delete-orphan", passive_deletes=True,
                                                    order_by="EventMark.id")
    reviews: Mapped[list["Review"]] = relationship(cascade="all, delete-orphan", passive_deletes=True,
                                                   order_by="Review.id")

    __table_args__ = (Index("ix_deliveries_coach_recorded", "coach_id", "recorded_at"),)

    @property
    def window_keypoints(self) -> list:
        return self.kp.keypoints if self.kp is not None else (self.keypoints or [])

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


class DeletedRow(Base):
    """A tombstone (1.17, revision 0007): a delta pull returns these so other phones delete their copies."""

    __tablename__ = "deleted_rows"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    table_name: Mapped[str] = mapped_column(String(16))  # bowlers | sessions | deliveries
    row_id: Mapped[str] = mapped_column(String(64))
    coach_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    deleted_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)

    __table_args__ = (Index("ix_deleted_rows_coach_deleted", "coach_id", "deleted_at"),)


class DeliveryKeypoints(Base):
    """The delivery window's 2D keypoints (frames x 17 x (x, y, conf)), apart from the delivery row (1.16)."""

    __tablename__ = "delivery_keypoints"

    delivery_id: Mapped[str] = mapped_column(ForeignKey("deliveries.id", ondelete="CASCADE"), primary_key=True)
    keypoints: Mapped[list] = mapped_column(JsonType)


class EventMark(Base):
    """Every AH or BR frame anyone set for a delivery, oldest first (1.16, revision 0004): the model's pick,
    each coach correction and each admin label. The newest mark of the highest source is the one in use."""

    __tablename__ = "event_marks"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    delivery_id: Mapped[str] = mapped_column(ForeignKey("deliveries.id", ondelete="CASCADE"), index=True)
    event: Mapped[str] = mapped_column(String(2))  # ah | br
    source: Mapped[str] = mapped_column(String(8))  # model | coach | admin
    frame: Mapped[int | None] = mapped_column(Integer)  # null: a coach cleared the correction
    by: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)


class Review(Base):
    """One admin review of a delivery (1.16, revision 0005). The latest one is copied onto the delivery row."""

    __tablename__ = "reviews"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    delivery_id: Mapped[str] = mapped_column(ForeignKey("deliveries.id", ondelete="CASCADE"), index=True)
    reviewer_id: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    ah: Mapped[int] = mapped_column(Integer)
    br: Mapped[int] = mapped_column(Integer)
    bin: Mapped[str] = mapped_column(String(16))
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now)


class Measurement(Base):
    """The phone's 2D elbow measurement of a delivery at the frames it was measured at (FR-M4-05)."""

    __tablename__ = "measurements"

    delivery_id: Mapped[str] = mapped_column(ForeignKey("deliveries.id", ondelete="CASCADE"), primary_key=True)
    method: Mapped[str] = mapped_column(String(8))
    algorithm: Mapped[str] = mapped_column(String(40))
    ah: Mapped[int] = mapped_column(Integer)
    br: Mapped[int] = mapped_column(Integer)
    value: Mapped[float | None] = mapped_column(Float)
    band_lo: Mapped[float | None] = mapped_column(Float)
    band_hi: Mapped[float | None] = mapped_column(Float)
    verdict: Mapped[str] = mapped_column(String(16))  # clear | lookCloser | aboveLine | cantTell
    pose_model: Mapped[str] = mapped_column(String(120), default="")
    data: Mapped[dict] = mapped_column(JsonType)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=now, onupdate=now)


class Attempt(Base):
    """A rejected or failed analysis on a phone, without frames (FR-M5-04), so coverage can be measured."""

    __tablename__ = "attempts"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    coach_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    bowler_id: Mapped[str | None] = mapped_column(ForeignKey("bowlers.id", ondelete="CASCADE"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)
    code: Mapped[str] = mapped_column(String(40), index=True)
    stage: Mapped[str] = mapped_column(String(80), default="")
    message: Mapped[str] = mapped_column(Text, default="")
    detail: Mapped[str] = mapped_column(Text, default="")
    pass2_model: Mapped[str] = mapped_column(String(120), default="")
    policy_version: Mapped[int | None] = mapped_column(Integer)
    app_version: Mapped[str] = mapped_column(String(40), default="")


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
