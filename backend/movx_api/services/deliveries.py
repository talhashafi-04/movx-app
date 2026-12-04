"""Deliveries: upload, the coach's correction, the admin's review, frames and deletion.

AH and BR marks and reviews are appended to event_marks and reviews (revisions 0004, 0005) and still copied
to the delivery row's old columns, which 1.11 to 1.15 phones and the admin screens read."""

from datetime import UTC, datetime

from fastapi import HTTPException, status
from sqlalchemy.orm import Session

from .. import audit, media
from ..models import Bowler, Delivery, DeliveryKeypoints, EventMark, Measurement, NetSession, Review, User
from ..schemas import CorrectionIn, DeliveryIn, MeasurementIn, ReviewIn, ScreeningSettings
from .rows import bump, check_version, owned, tombstone


def _bad(msg: str):
    return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, msg)


def need(d: Delivery | None) -> Delivery:
    if d is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    return d


def _mark(db: Session, d: Delivery, event: str, source: str, frame: int | None, by: str | None) -> None:
    """Append a mark unless it repeats the latest one from the same source (uploads are retried)."""
    last = next((m for m in reversed(d.marks) if m.event == event and m.source == source), None)
    if last is not None and last.frame == frame:
        return
    if last is None and frame is None:
        return
    d.marks.append(EventMark(event=event, source=source, frame=frame, by=by))


def _put_measurement(db: Session, d: Delivery, m: MeasurementIn) -> None:
    cols = dict(method=m.method, algorithm=m.algorithm, ah=m.ah, br=m.br, value=m.value, band_lo=m.bandLo,
                band_hi=m.bandHi, verdict=m.verdict, pose_model=m.poseModel, data=m.model_dump())
    row = db.get(Measurement, d.id)
    if row is None:
        db.add(Measurement(delivery_id=d.id, **cols))
    else:
        for k, v in cols.items():
            setattr(row, k, v)


def upload(db: Session, user: User, delivery_id: str, body: DeliveryIn, policy: ScreeningSettings,
           if_match: int | None) -> Delivery:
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
        raise _bad("AH and BR must be inside the delivery window.")
    if len(body.keypoints) != (body.window_end - body.window_start + 1) * 51:
        raise _bad("keypoints don't match the delivery window.")
    values = dict(
        bowler_id=body.bowler_id, session_id=body.session_id,
        recorded_at=datetime.fromtimestamp(body.created_at / 1000, UTC), source=body.source,
        frame_count=body.frame_count, width=body.width, height=body.height, window_start=body.window_start,
        window_end=body.window_end, ah=body.ah, br=body.br, corrected_ah=body.corrected_ah,
        corrected_br=body.corrected_br, ah_score=body.ah_score, br_score=body.br_score, ah_spread=body.ah_spread,
        br_spread=body.br_spread,
        min_score=body.min_score if body.min_score is not None else policy.min_score,
        max_spread=body.max_spread if body.max_spread is not None else policy.max_spread,
        pass2_model=body.pass2_model, accelerator=body.pass2_accelerator, pass1_ms=body.pass1_ms,
        pass2_ms=body.pass2_ms, app_version=body.app_version, keypoints=None,
        capture_fps=body.capture_fps, play_fps=body.play_fps, fps=body.fps, fps_assumed=body.fps_assumed,
        duration_ms=body.duration_ms, arm_visibility=body.arm_visibility, policy_version=body.policy_version,
        models=body.models, delivery_type=body.delivery_type,
    )
    d = owned(db, Delivery, delivery_id, user, write=True)
    check_version(d, if_match)
    if d is None:
        d = Delivery(id=delivery_id, coach_id=user.id, version=1, **values)
        db.add(d)
        audit.record(db, user, "delivery.upload", "delivery", delivery_id)
    else:
        for k, v in values.items():
            setattr(d, k, v)
        bump(d)
    if d.kp is None:
        d.kp = DeliveryKeypoints(delivery_id=delivery_id, keypoints=body.keypoints)
    else:
        d.kp.keypoints = body.keypoints
    for event in ("ah", "br"):
        _mark(db, d, event, "model", getattr(body, event), None)
        _mark(db, d, event, "coach", getattr(body, f"corrected_{event}"), user.id)
    if body.measurement is not None:
        _put_measurement(db, d, body.measurement)
    db.commit()
    db.refresh(d)
    return d


def correct(db: Session, user: User, delivery_id: str, body: CorrectionIn, if_match: int | None) -> Delivery:
    """The coach nudged AH or BR on the phone."""
    d = need(owned(db, Delivery, delivery_id, user, write=True))
    check_version(d, if_match)
    for v in (body.corrected_ah, body.corrected_br):
        if v is not None and not d.window_start <= v <= d.window_end:
            raise _bad("Frame is outside the delivery window.")
    d.corrected_ah, d.corrected_br = body.corrected_ah, body.corrected_br
    _mark(db, d, "ah", "coach", body.corrected_ah, user.id)
    _mark(db, d, "br", "coach", body.corrected_br, user.id)
    if body.measurement is not None:
        _put_measurement(db, d, body.measurement)
    bump(d)
    db.commit()
    db.refresh(d)
    return d


def put_measurement(db: Session, user: User, delivery_id: str, m: MeasurementIn) -> Delivery:
    """The phone measured the delivery again (new policy or algorithm). Only the measurement changes: no
    marks, no corrected frames and no version check, since nothing the coach or admin set is touched."""
    d = need(owned(db, Delivery, delivery_id, user, write=True))
    if (m.ah, m.br) != (d.final_ah if d.label_ah is None else d.label_ah, d.final_br if d.label_br is None else d.label_br):
        raise _bad("The measurement is for other frames than this delivery's.")
    _put_measurement(db, d, m)
    db.commit()
    db.refresh(d)
    return d


def review(db: Session, admin: User, delivery_id: str, body: ReviewIn) -> Delivery:
    """Admin confirms the AH/BR label and sorts the clip into clean, degraded or reject (UC5, FR-M1-03)."""
    d = need(owned(db, Delivery, delivery_id, admin, write=False))
    if not (d.window_start <= body.ah <= d.window_end and d.window_start <= body.br <= d.window_end):
        raise _bad("Frame is outside the delivery window.")
    now = datetime.now(UTC)
    d.reviews.append(Review(reviewer_id=admin.id, ah=body.ah, br=body.br, bin=body.bin, at=now))
    _mark(db, d, "ah", "admin", body.ah, admin.id)
    _mark(db, d, "br", "admin", body.br, admin.id)
    d.label_ah, d.label_br, d.bin = body.ah, body.br, body.bin
    d.reviewed_at, d.reviewed_by = now, admin.id
    if body.measurement is not None and (body.measurement.ah, body.measurement.br) == (body.ah, body.br):
        _put_measurement(db, d, body.measurement)
    bump(d)
    audit.record(db, admin, "delivery.review", "delivery", d.id, ah=body.ah, br=body.br, bin=body.bin)
    db.commit()
    db.refresh(d)
    return d


def store_frames(db: Session, user: User, delivery_id: str, data: bytes) -> Delivery:
    d = need(owned(db, Delivery, delivery_id, user, write=True))
    try:
        n = media.store_frames(d.id, data, d.window_end - d.window_start + 1)
    except media.BadUpload as e:
        raise _bad(str(e))
    d.frames_uploaded = n
    db.commit()
    return d


def delete(db: Session, user: User, delivery_id: str) -> None:
    d = owned(db, Delivery, delivery_id, user, write=user.role != "admin")
    if d is None:
        return
    tombstone(db, "deliveries", d)
    db.delete(d)
    audit.record(db, user, "delivery.delete", "delivery", delivery_id)
    db.commit()
    media.delete_frames(delivery_id)
