"""Deliveries synced from the phones. The phone runs the analysis; the server keeps the result, the
delivery-window keypoints and frames, and the admin's review (dataset label and bin)."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, HTTPException, Path, Query, Request, status
from fastapi.responses import FileResponse
from sqlalchemy import and_, or_, select
from sqlalchemy.orm import Session, joinedload

from .. import audit, media
from ..config import get_settings
from ..deps import DB, AdminUser, CurrentUser
from ..models import Bowler, Delivery, Measurement, NetSession, User
from ..schemas import (CorrectionIn, DeliveryIn, DeliveryOut, DeliverySummary, MeasurementIn, ReviewIn,
                       ScreeningSettings)
from ..settings_store import screening

router = APIRouter(prefix="/deliveries", tags=["deliveries"])
# Ids are made on the phone. Annotated, so each path parameter gets its own copy of the rule.
ClientId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.-]{1,64}$")]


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
        delivery_type=d.delivery_type, frames_deleted=d.frames_deleted_at is not None,
    )
    if full:
        return DeliveryOut(keypoints=d.keypoints, **data)
    return DeliverySummary(**data)


def _get(db: Session, delivery_id: str, user: User, *, write: bool) -> Delivery | None:
    d = db.get(Delivery, delivery_id)
    if d is None:
        return None
    if d.coach_id != user.id and not (user.role == "admin" and not write):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    return d


def _need(d: Delivery | None) -> Delivery:
    if d is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    return d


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
    if before is not None:
        q = q.where(Delivery.recorded_at < datetime.fromtimestamp(before / 1000, UTC))
    q = q.order_by(Delivery.recorded_at.desc()).limit(limit)
    policy = screening(db)
    return [summary(d, policy=policy) for d in db.scalars(q).unique()]


@router.get("/{delivery_id}", response_model=DeliveryOut)
def get_delivery(db: DB, user: CurrentUser, delivery_id: ClientId):
    return summary(_need(_get(db, delivery_id, user, write=False)), full=True, policy=screening(db))


@router.put("/{delivery_id}", response_model=DeliverySummary)
def put_delivery(body: DeliveryIn, db: DB, user: CurrentUser, delivery_id: ClientId):
    """The phone uploads a delivery after the coach confirms (FR-M7-02). Safe to retry."""
    if user.role != "coach":
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only coaches upload deliveries.")
    bowler = db.get(Bowler, body.bowler_id)
    if bowler is None or bowler.coach_id != user.id:
        raise HTTPException(status.HTTP_409_CONFLICT, "Sync the bowler before their deliveries.")
    if not bowler.consent:
        raise HTTPException(status.HTTP_409_CONFLICT, "This bowler has no recorded consent, so their deliveries can't be uploaded.")
    if body.session_id is not None:
        s = db.get(NetSession, body.session_id)
        if s is None or s.coach_id != user.id:
            raise HTTPException(status.HTTP_409_CONFLICT, "Sync the session before its deliveries.")
    if not (body.window_start <= body.ah <= body.window_end and body.window_start <= body.br <= body.window_end):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "AH and BR must be inside the delivery window.")
    frames = body.window_end - body.window_start + 1
    if len(body.keypoints) != frames * 51:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "keypoints don't match the delivery window.")
    cur = screening(db)
    values = dict(
        bowler_id=body.bowler_id, session_id=body.session_id,
        recorded_at=datetime.fromtimestamp(body.created_at / 1000, UTC), source=body.source,
        frame_count=body.frame_count, width=body.width, height=body.height, window_start=body.window_start,
        window_end=body.window_end, ah=body.ah, br=body.br, corrected_ah=body.corrected_ah,
        corrected_br=body.corrected_br, ah_score=body.ah_score, br_score=body.br_score, ah_spread=body.ah_spread,
        br_spread=body.br_spread,
        min_score=body.min_score if body.min_score is not None else cur.min_score,
        max_spread=body.max_spread if body.max_spread is not None else cur.max_spread,
        pass2_model=body.pass2_model, accelerator=body.pass2_accelerator, pass1_ms=body.pass1_ms,
        pass2_ms=body.pass2_ms, app_version=body.app_version, keypoints=body.keypoints,
        capture_fps=body.capture_fps, play_fps=body.play_fps, fps=body.fps, fps_assumed=body.fps_assumed,
        duration_ms=body.duration_ms, arm_visibility=body.arm_visibility, policy_version=body.policy_version,
        models=body.models, delivery_type=body.delivery_type,
    )
    d = _get(db, delivery_id, user, write=True)
    if d is None:
        d = Delivery(id=delivery_id, coach_id=user.id, **values)
        db.add(d)
        audit.record(db, user, "delivery.upload", "delivery", delivery_id)
    else:
        for k, v in values.items():
            setattr(d, k, v)
    if body.measurement is not None:
        _put_measurement(db, d, body.measurement)
    db.commit()
    return summary(_need(_get(db, delivery_id, user, write=False)), policy=screening(db))


def _put_measurement(db: Session, d: Delivery, m: MeasurementIn) -> None:
    data = m.model_dump()
    cols = dict(method=m.method, algorithm=m.algorithm, ah=m.ah, br=m.br, value=m.value, band_lo=m.bandLo,
                band_hi=m.bandHi, verdict=m.verdict, pose_model=m.poseModel, data=data)
    row = db.get(Measurement, d.id)
    if row is None:
        db.add(Measurement(delivery_id=d.id, **cols))
    else:
        for k, v in cols.items():
            setattr(row, k, v)


@router.put("/{delivery_id}/frames", response_model=DeliverySummary)
async def put_frames(request: Request, db: DB, user: CurrentUser, delivery_id: ClientId):
    """Body: a zip of the delivery-window JPEGs named 00000.jpg, 00001.jpg, ... (application/zip)."""
    d = _need(_get(db, delivery_id, user, write=True))
    limit = get_settings().max_frames_upload_mb << 20
    if int(request.headers.get("content-length") or 0) > limit:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Frames upload is too large.")
    data = bytearray()
    async for chunk in request.stream():
        data += chunk
        if len(data) > limit:
            raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Frames upload is too large.")
    try:
        n = media.store_frames(d.id, bytes(data), d.window_end - d.window_start + 1)
    except media.BadUpload as e:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(e))
    d.frames_uploaded = n
    db.commit()
    return summary(d, policy=screening(db))


@router.get("/{delivery_id}/frames/{name}")
def get_frame(db: DB, user: CurrentUser, delivery_id: ClientId, name: str = Path(pattern=r"^\d{5}\.jpg$")):
    d = _need(_get(db, delivery_id, user, write=False))
    p = media.frame_path(d.id, int(name[:5]))
    if p is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Frame not uploaded.")
    return FileResponse(p, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=86400"})


@router.patch("/{delivery_id}/correction", response_model=DeliverySummary)
def correct(body: CorrectionIn, db: DB, user: CurrentUser, delivery_id: ClientId):
    """The coach nudged AH or BR on the phone."""
    d = _need(_get(db, delivery_id, user, write=True))
    for v in (body.corrected_ah, body.corrected_br):
        if v is not None and not d.window_start <= v <= d.window_end:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Frame is outside the delivery window.")
    d.corrected_ah, d.corrected_br = body.corrected_ah, body.corrected_br
    if body.measurement is not None:
        _put_measurement(db, d, body.measurement)
    db.commit()
    return summary(d, policy=screening(db))


@router.post("/{delivery_id}/review", response_model=DeliverySummary)
def review(body: ReviewIn, db: DB, admin: AdminUser, delivery_id: ClientId):
    """Admin confirms the AH/BR label and sorts the clip into clean, degraded or reject (UC5, FR-M1-03)."""
    d = _need(_get(db, delivery_id, admin, write=False))
    if not (d.window_start <= body.ah <= d.window_end and d.window_start <= body.br <= d.window_end):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Frame is outside the delivery window.")
    d.label_ah, d.label_br, d.bin = body.ah, body.br, body.bin
    d.reviewed_at = datetime.now(UTC)
    d.reviewed_by = admin.id
    if body.measurement is not None and (body.measurement.ah, body.measurement.br) == (body.ah, body.br):
        _put_measurement(db, d, body.measurement)
    audit.record(db, admin, "delivery.review", "delivery", d.id, ah=body.ah, br=body.br, bin=body.bin)
    db.commit()
    db.refresh(d)
    return summary(d, policy=screening(db))


@router.delete("/{delivery_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_delivery(db: DB, user: CurrentUser, delivery_id: ClientId):
    d = _get(db, delivery_id, user, write=user.role != "admin")
    if d is None:
        return
    db.delete(d)
    audit.record(db, user, "delivery.delete", "delivery", delivery_id)
    db.commit()
    media.delete_frames(delivery_id)
