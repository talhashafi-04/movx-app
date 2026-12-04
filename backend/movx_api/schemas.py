"""Request and response bodies. JSON uses camelCase, matching the app's own result.json."""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator
from pydantic.alias_generators import to_camel


class Camel(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True, from_attributes=True)


# ---- accounts

class RegisterIn(Camel):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    name: str = Field(min_length=1, max_length=120)
    academy: str = Field(default="", max_length=160)


class LoginIn(Camel):
    email: EmailStr
    password: str = Field(max_length=128)


class RefreshIn(Camel):
    refresh_token: str


class PasswordChangeIn(Camel):
    current_password: str
    new_password: str = Field(min_length=8, max_length=128)


class UserOut(Camel):
    id: str
    email: str
    name: str
    academy: str
    role: str
    status: str
    must_change_password: bool
    created_at: datetime
    last_login_at: datetime | None = None


class TokensOut(Camel):
    access_token: str
    refresh_token: str
    expires_in: int
    user: UserOut


class UserCreateIn(Camel):
    email: EmailStr
    name: str = Field(min_length=1, max_length=120)
    academy: str = Field(default="", max_length=160)
    role: Literal["coach", "admin"] = "coach"


class UserPatchIn(Camel):
    status: Literal["pending", "active", "disabled"] | None = None
    role: Literal["coach", "admin"] | None = None
    name: str | None = Field(default=None, max_length=120)
    academy: str | None = Field(default=None, max_length=160)


class CoachOut(UserOut):
    bowlers: int = 0
    deliveries: int = 0


class TemporaryPasswordOut(Camel):
    temporary_password: str


# ---- squad and sessions

class BowlerIn(Camel):
    alias: str = Field(min_length=1, max_length=120)
    arm: Literal["right", "left"] = "right"
    style: Literal["pace", "spin"] = "pace"
    under18: bool = False
    consent: bool = False
    consent_at: datetime | None = None
    notes: str = Field(default="", max_length=2000)
    # 1.15: the consent record (FR-M10-02). Older phones send none and get the defaults.
    consent_by: Literal["bowler", "guardian"] = "bowler"
    guardian_name: str = Field(default="", max_length=120)
    child_agrees: bool | None = None
    consent_research: bool = False
    consent_reviewed_at: datetime | None = None


class BowlerOut(BowlerIn):
    id: str
    coach_id: str
    coach_name: str = ""
    updated_at: datetime
    version: int = 1


class SessionIn(Camel):
    started_at: datetime
    ended_at: datetime | None = None
    location: str = Field(default="", max_length=160)
    camera: str = Field(default="", max_length=160)


class SessionOut(SessionIn):
    id: str
    coach_id: str
    updated_at: datetime
    version: int = 1


# ---- deliveries

class MeasurementIn(BaseModel):
    """The app's Measurement.json (measurement.dart), kept as sent; the columns are for queries."""

    model_config = ConfigDict(extra="allow")
    method: str = Field(default="2d", max_length=8)
    algorithm: str = Field(max_length=40)
    ah: int
    br: int
    value: float | None = None
    bandLo: float | None = None
    bandHi: float | None = None
    verdict: Literal["clear", "lookCloser", "aboveLine", "cantTell"]  # aboveLine from 1.17.2
    poseModel: str = Field(default="", max_length=120)


class DeliveryIn(Camel):
    """What the app uploads after an analysis (its result.json, minus the review fields)."""

    bowler_id: str
    session_id: str | None = None
    created_at: int = Field(description="When it was recorded, ms since the epoch (the app's createdAt)")
    source: str = Field(default="", max_length=255)
    frame_count: int = Field(ge=1)
    width: int = Field(ge=1)
    height: int = Field(ge=1)
    window_start: int = Field(ge=1)
    window_end: int = Field(ge=1)
    ah: int
    br: int
    corrected_ah: int | None = None
    corrected_br: int | None = None
    ah_score: float = Field(ge=0, le=1)
    br_score: float = Field(ge=0, le=1)
    ah_spread: int = Field(ge=0)
    br_spread: int = Field(ge=0)
    min_score: float | None = Field(default=None, ge=0, le=1)
    max_spread: int | None = Field(default=None, ge=0)
    pass2_model: str = Field(default="", max_length=120)
    pass2_accelerator: str = Field(default="", max_length=40)
    pass1_ms: int = 0
    pass2_ms: int = 0
    app_version: str = Field(default="", max_length=40)
    keypoints: list[float | None]
    # 1.13: capture, policy and model provenance, and the phone's measurement. Older phones send none.
    capture_fps: float | None = None
    play_fps: float | None = None
    fps: float | None = None
    fps_assumed: bool | None = None
    duration_ms: int | None = None
    arm_visibility: float | None = None
    policy_version: int | None = None
    models: dict[str, str] | None = None
    measurement: MeasurementIn | None = None
    delivery_type: str | None = Field(default=None, max_length=40)  # 1.15

    @field_validator("keypoints")
    @classmethod
    def _kp(cls, v, info):
        if len(v) % 51:
            raise ValueError("keypoints must be 17 x (x, y, conf) per frame")
        return v


class AttemptIn(Camel):
    bowler_id: str | None = None
    created_at: int
    code: str = Field(max_length=40)
    stage: str | None = Field(default="", max_length=80)
    message: str | None = Field(default="", max_length=2000)
    detail: str | None = Field(default="", max_length=4000)
    pass2_model: str | None = Field(default="", max_length=120)
    policy_version: int | None = None
    app_version: str | None = Field(default="", max_length=40)


class AttemptOut(AttemptIn):
    id: str
    coach_id: str


class DeliverySummary(Camel):
    id: str
    coach_id: str
    coach_name: str = ""
    bowler_id: str
    bowler: str = ""
    session_id: str | None
    created_at: int
    source: str
    frame_count: int
    width: int
    height: int
    window_start: int
    window_end: int
    ah: int
    br: int
    corrected_ah: int | None
    corrected_br: int | None
    ah_score: float
    br_score: float
    ah_spread: int
    br_spread: int
    min_score: float
    max_spread: int
    pass2_model: str
    pass2_accelerator: str
    pass1_ms: int
    pass2_ms: int
    frames_uploaded: int
    needs_check: bool
    bin: str | None
    reviewed_at: int | None
    reviewed_by: str | None
    fps: float | None = None
    fps_assumed: bool | None = None
    capture_fps: float | None = None
    policy_version: int | None = None
    app_version: str = ""
    measurement: dict | None = None
    delivery_type: str | None = None
    frames_deleted: bool = False
    version: int = 1
    updated_at: int | None = None  # ms, the watermark for ?updatedSince= pulls


class DeliveryOut(DeliverySummary):
    keypoints: list[float | None]


class ReviewIn(Camel):
    ah: int
    br: int
    bin: Literal["clean", "degraded", "reject"]
    measurement: MeasurementIn | None = None  # 1.13: measured at the confirmed frames


class CorrectionIn(Camel):
    corrected_ah: int | None = None
    corrected_br: int | None = None
    measurement: MeasurementIn | None = None  # 1.13: measured again at the corrected frames


# ---- settings and admin

class ScreeningSettings(Camel):
    min_score: float = Field(default=0.5, ge=0.05, le=0.99)
    max_spread: int = Field(default=4, ge=0, le=20)  # set from the 26 held-out clips (revamp v1.12)
    pass2_model: str = Field(default="yolo26x-pose_int8w.tflite", max_length=120)
    # 1.13: the whole versioned policy (FR-M5-07, FR-M13-01). The server sets the version on each save.
    version: int = Field(default=0, ge=0)
    reject_score: float = Field(default=0.2, ge=0.05, le=0.9)
    min_arm_conf: float = Field(default=0.4, ge=0.1, le=0.95)
    min_fps: int = Field(default=100, ge=30, le=480)
    min_span: int = Field(default=12, ge=1, le=40)
    max_jump: float = Field(default=30, ge=5, le=90)
    band_frames: int = Field(default=1, ge=0, le=5)
    # 1.17: a wider error band than this (degrees) is Can't tell, too uncertain (FR-M5-06).
    max_band: float = Field(default=10, ge=1, le=45)
    visual_only: bool = False
    # 1.15: delivery-window frames are deleted this many days after recording; keypoints and the measurement
    # stay (FR-M10-05). 0 keeps them. 1.17: a year by default, matching the yearly consent review.
    frame_days: int = Field(default=365, ge=0, le=3650)


class CountItem(Camel):
    label: str
    count: int


class OverviewOut(Camel):
    deliveries: int
    to_review: int
    reviewed: int
    bowlers: int
    bowlers_without_consent: int
    coaches_active: int
    coaches_pending: int
    check_reasons: list[CountItem]
    bins: list[CountItem]
    verdicts: list[CountItem] = []
    attempts: int = 0
    attempt_reasons: list[CountItem] = []


class AuditOut(Camel):
    at: datetime
    user_name: str
    action: str
    target_type: str
    target_id: str
    detail: dict
