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


class BowlerOut(BowlerIn):
    id: str
    coach_id: str
    coach_name: str = ""
    updated_at: datetime


class SessionIn(Camel):
    started_at: datetime
    ended_at: datetime | None = None
    location: str = Field(default="", max_length=160)
    camera: str = Field(default="", max_length=160)


class SessionOut(SessionIn):
    id: str
    coach_id: str
    updated_at: datetime


# ---- deliveries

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

    @field_validator("keypoints")
    @classmethod
    def _kp(cls, v, info):
        if len(v) % 51:
            raise ValueError("keypoints must be 17 x (x, y, conf) per frame")
        return v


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


class DeliveryOut(DeliverySummary):
    keypoints: list[float | None]


class ReviewIn(Camel):
    ah: int
    br: int
    bin: Literal["clean", "degraded", "reject"]


class CorrectionIn(Camel):
    corrected_ah: int | None = None
    corrected_br: int | None = None


# ---- settings and admin

class ScreeningSettings(Camel):
    min_score: float = Field(default=0.5, ge=0.05, le=0.99)
    max_spread: int = Field(default=4, ge=0, le=20)  # set from the 26 held-out clips (revamp v1.12)
    pass2_model: str = Field(default="yolo26x-pose_int8w.tflite", max_length=120)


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


class AuditOut(Camel):
    at: datetime
    user_name: str
    action: str
    target_type: str
    target_id: str
    detail: dict
