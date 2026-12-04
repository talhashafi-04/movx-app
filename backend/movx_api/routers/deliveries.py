"""Deliveries synced from the phones (HTTP only; the rules are in services/deliveries.py). The phone runs the analysis; the server keeps the result, the
delivery-window keypoints and frames, and the admin's review (dataset label and bin)."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, Header, HTTPException, Path, Query, Request, Response, status
from fastapi.responses import FileResponse
from sqlalchemy import and_, or_, select
from sqlalchemy.orm import joinedload

from .. import media
from ..config import get_settings
from ..deps import DB, AdminUser, CurrentUser
from ..models import Delivery
from ..schemas import (CorrectionIn, DeliveryIn, DeliveryOut, DeliverySummary, MeasurementIn, ReviewIn,
                       ScreeningSettings)
from ..services import deliveries
from ..services.deliveries import need
from ..services.rows import owned, parse_if_match, since
from ..settings_store import screening

router = APIRouter(prefix="/deliveries", tags=["deliveries"])
# Ids are made on the phone. Annotated, so each path parameter gets its own copy of the rule.
ClientId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.-]{1,64}$")]
IfMatch = Annotated[str | None, Header(alias="If-Match")]


def _ms(d: datetime | None) -> int | None:
    if d is None:
        return None
    if d.tzinfo is None:
        d = d.replace(tzinfo=UTC)
    return int(d.timestamp() * 1000)


def summary(d: Delivery, full: bool = False, policy: ScreeningSettings | None = None):
    data = dict(
        id=d.id, coach_id=d.coach_id, coach_name=d.coach.name if d.coach else "", bowler_id=d.bowler_id,
        bowler=d.bowler.alias if d.bowler else "", session_id=d.session_id, created_at=_ms(d.recorded_at),
        source=d.source, frame_count=d.frame_count, width=d.width, height=d.height, window_start=d.window_start,
        window_end=d.window_end, ah=d.ah, br=d.br,
        # Once an admin confirms labels, those are the frames everyone sees.
        corrected_ah=d.label_ah if d.label_ah is not None else d.corrected_ah,
        corrected_br=d.label_br if d.label_br is not None else d.corrected_br,
        ah_score=d.ah_score, br_score=d.br_score, ah_spread=d.ah_spread, br_spread=d.br_spread,
        min_score=d.min_score, max_spread=d.max_spread, pass2_model=d.pass2_model, pass2_accelerator=d.accelerator,
        pass1_ms=d.pass1_ms, pass2_ms=d.pass2_ms, frames_uploaded=d.frames_uploaded, needs_check=judge(d, policy),
        bin=d.bin, reviewed_at=_ms(d.reviewed_at), reviewed_by=d.reviewer.name if d.reviewer else None,
        fps=d.fps, fps_assumed=d.fps_assumed, capture_fps=d.capture_fps, policy_version=d.policy_version,
        app_version=d.app_version or "", measurement=d.measurement.data if d.measurement else None,
        delivery_type=d.delivery_type, frames_deleted=d.frames_deleted_at is not None, version=d.version or 1,
        updated_at=_ms(d.updated_at),
    )
    if full:
        return DeliveryOut(keypoints=d.window_keypoints, **data)
    return DeliverySummary(**data)


def flagged(policy: ScreeningSettings):
    """Unreviewed deliveries are judged with today's screening settings, not the ones stored when they were
    uploaded, so a threshold change reaches old uploads too (revamp Decision 7). The stored values stay for audit."""
    return and_(Delivery.reviewed_at.is_(None),
                or_(Delivery.ah_score < policy.min_score, Delivery.br_score < policy.min_score,
                    Delivery.ah_spread > policy.max_spread, Delivery.br_spread > policy.max_spread))


def judge(d: Delivery, policy: ScreeningSettings | None) -> bool:
    if policy is None or d.reviewed_at is not None:
        return d.needs_check
    return (d.ah_score < policy.min_score or d.br_score < policy.min_score
            or d.ah_spread > policy.max_spread or d.br_spread > policy.max_spread)


@router.get("", response_model=list[DeliverySummary])
def list_deliveries(
    db: DB, user: CurrentUser,
    bowler_id: str | None = Query(default=None, alias="bowlerId"),
    session_id: str | None = Query(default=None, alias="sessionId"),
    coach_id: str | None = Query(default=None, alias="coachId"),
    review: str | None = Query(default=None, pattern="^(flagged|unreviewed|reviewed)$"),
    limit: int = Query(default=200, ge=1, le=1000),
    before: int | None = Query(default=None, description="Only deliveries recorded before this time (ms), for paging"),
    updated_since: int | None = Query(default=None, alias="updatedSince", description="Only rows changed after this time (ms)"),
):
    q = select(Delivery).options(joinedload(Delivery.bowler), joinedload(Delivery.coach), joinedload(Delivery.reviewer),
                                 joinedload(Delivery.measurement))
    if user.role != "admin":
        q = q.where(Delivery.coach_id == user.id)
    elif coach_id:
        q = q.where(Delivery.coach_id == coach_id)
    if bowler_id:
        q = q.where(Delivery.bowler_id == bowler_id)
    if session_id:
        q = q.where(Delivery.session_id == session_id)
    if review == "flagged":
        q = q.where(flagged(screening(db)))
    elif review == "unreviewed":
        q = q.where(Delivery.reviewed_at.is_(None))
    elif review == "reviewed":
        q = q.where(Delivery.reviewed_at.is_not(None))
    if updated_since is not None:
        q = q.where(Delivery.updated_at > since(updated_since))
    if before is not None:
        q = q.where(Delivery.recorded_at < datetime.fromtimestamp(before / 1000, UTC))
    q = q.order_by(Delivery.recorded_at.desc()).limit(limit)
    policy = screening(db)
    return [summary(d, policy=policy) for d in db.scalars(q).unique()]


@router.get("/{delivery_id}", response_model=DeliveryOut)
def get_delivery(db: DB, user: CurrentUser, delivery_id: ClientId, response: Response):
    d = need(owned(db, Delivery, delivery_id, user, write=False))
    response.headers["ETag"] = f'"{d.version}"'
    return summary(d, full=True, policy=screening(db))


@router.put("/{delivery_id}", response_model=DeliverySummary)
def put_delivery(body: DeliveryIn, db: DB, user: CurrentUser, delivery_id: ClientId, response: Response,
                 if_match: IfMatch = None):
    """The phone uploads a delivery after the coach confirms (FR-M7-02). Safe to retry."""
    policy = screening(db)
    d = deliveries.upload(db, user, delivery_id, body, policy, parse_if_match(if_match))
    response.headers["ETag"] = f'"{d.version}"'
    return summary(d, policy=policy)


@router.put("/{delivery_id}/frames", response_model=DeliverySummary)
async def put_frames(request: Request, db: DB, user: CurrentUser, delivery_id: ClientId):
    """Body: a zip of the delivery-window JPEGs named 00000.jpg, 00001.jpg, ... (application/zip)."""
    need(owned(db, Delivery, delivery_id, user, write=True))
    limit = get_settings().max_frames_upload_mb << 20
    if int(request.headers.get("content-length") or 0) > limit:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Frames upload is too large.")
    data = bytearray()
    async for chunk in request.stream():
        data += chunk
        if len(data) > limit:
            raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Frames upload is too large.")
    return summary(deliveries.store_frames(db, user, delivery_id, bytes(data)), policy=screening(db))


@router.get("/{delivery_id}/frames/{name}")
def get_frame(db: DB, user: CurrentUser, delivery_id: ClientId, name: str = Path(pattern=r"^\d{5}\.jpg$")):
    d = need(owned(db, Delivery, delivery_id, user, write=False))
    p = media.frame_path(d.id, int(name[:5]))
    if p is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Frame not uploaded.")
    return FileResponse(p, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=86400"})


@router.patch("/{delivery_id}/correction", response_model=DeliverySummary)
def correct(body: CorrectionIn, db: DB, user: CurrentUser, delivery_id: ClientId, response: Response,
            if_match: IfMatch = None):
    """The coach nudged AH or BR on the phone."""
    d = deliveries.correct(db, user, delivery_id, body, parse_if_match(if_match))
    response.headers["ETag"] = f'"{d.version}"'
    return summary(d, policy=screening(db))


@router.put("/{delivery_id}/measurement", response_model=DeliverySummary)
def put_measurement(body: MeasurementIn, db: DB, user: CurrentUser, delivery_id: ClientId):
    """A re-measurement after a policy or algorithm change; touches nothing but the measurement."""
    return summary(deliveries.put_measurement(db, user, delivery_id, body), policy=screening(db))


@router.post("/{delivery_id}/review", response_model=DeliverySummary)
def review(body: ReviewIn, db: DB, admin: AdminUser, delivery_id: ClientId):
    """Admin confirms the AH/BR label and sorts the clip into clean, degraded or reject (UC5, FR-M1-03)."""
    return summary(deliveries.review(db, admin, delivery_id, body), policy=screening(db))


@router.get("/{delivery_id}/history")
def history(db: DB, user: CurrentUser, delivery_id: ClientId):
    """Every AH/BR mark and review of a delivery, oldest first (revisions 0004, 0005)."""
    d = need(owned(db, Delivery, delivery_id, user, write=False))
    return {
        "marks": [dict(event=m.event, source=m.source, frame=m.frame, at=_ms(m.at)) for m in d.marks],
        "reviews": [dict(ah=r.ah, br=r.br, bin=r.bin, at=_ms(r.at)) for r in d.reviews],
    }


@router.delete("/{delivery_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_delivery(db: DB, user: CurrentUser, delivery_id: ClientId):
    deliveries.delete(db, user, delivery_id)
