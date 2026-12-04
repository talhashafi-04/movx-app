import csv
import io

from fastapi import APIRouter, Query
from fastapi.responses import Response
from sqlalchemy import and_, func, select
from sqlalchemy.orm import joinedload

from .. import audit
from ..deps import DB, AdminUser, CurrentUser
from ..models import Attempt, AuditEvent, Bowler, Delivery, Measurement, User
from ..schemas import AuditOut, CountItem, OverviewOut, ScreeningSettings
from ..settings_store import purge_frames, save_screening, screening
from .deliveries import flagged

router = APIRouter(tags=["settings and admin"])


@router.get("/settings/screening", response_model=ScreeningSettings)
def get_screening(db: DB, user: CurrentUser):
    """Thresholds every phone uses for "Check" (FR-M5-03). Any signed-in user can read them."""
    return screening(db)


@router.put("/settings/screening", response_model=ScreeningSettings)
def put_screening(body: ScreeningSettings, db: DB, admin: AdminUser):
    saved = save_screening(db, body, admin)
    audit.record(db, admin, "settings.screening", "settings", "screening", **saved.model_dump())
    n = purge_frames(db, saved.frame_days)
    if n:
        audit.record(db, admin, "frames.purge", "settings", "screening", deliveries=n, days=saved.frame_days)
    db.commit()
    return saved


@router.post("/admin/purge-frames")
def purge(db: DB, admin: AdminUser):
    """Applies the frame retention period now (FR-M10-05). Safe to call any time, e.g. from a daily cron."""
    days = screening(db).frame_days
    n = purge_frames(db, days)
    if n:
        audit.record(db, admin, "frames.purge", "settings", "screening", deliveries=n, days=days)
    db.commit()
    return {"deleted": n, "days": days}


@router.get("/admin/overview", response_model=OverviewOut)
def overview(db: DB, admin: AdminUser):
    count = lambda *w: db.scalar(select(func.count()).select_from(Delivery).where(*w)) or 0  # noqa: E731
    p = screening(db)
    open_ = Delivery.reviewed_at.is_(None)
    return OverviewOut(
        deliveries=count(),
        to_review=count(flagged(p)),
        reviewed=count(Delivery.reviewed_at.is_not(None)),
        bowlers=db.scalar(select(func.count()).select_from(Bowler)) or 0,
        bowlers_without_consent=db.scalar(select(func.count()).select_from(Bowler).where(Bowler.consent.is_(False))) or 0,
        coaches_active=db.scalar(select(func.count()).select_from(User).where(User.role == "coach", User.status == "active")) or 0,
        coaches_pending=db.scalar(select(func.count()).select_from(User).where(User.status == "pending")) or 0,
        check_reasons=[
            CountItem(label="AH confidence below threshold", count=count(open_, Delivery.ah_score < p.min_score)),
            CountItem(label="BR confidence below threshold", count=count(open_, Delivery.br_score < p.min_score)),
            CountItem(label="Pose models disagree on a frame",
                      count=count(open_, (Delivery.ah_spread > p.max_spread) | (Delivery.br_spread > p.max_spread))),
            CountItem(label="Corrected by the coach",
                      count=count(Delivery.corrected_ah.is_not(None) | Delivery.corrected_br.is_not(None))),
        ],
        bins=[CountItem(label=b.capitalize(), count=count(Delivery.bin == b)) for b in ("clean", "degraded", "reject")]
        + [CountItem(label="Not reviewed", count=count(Delivery.bin.is_(None)))],
        verdicts=[CountItem(label=label, count=db.scalar(select(func.count()).select_from(Measurement).where(Measurement.verdict == v)) or 0)
                  for v, label in (("clear", "Clear"), ("lookCloser", "Look closer"), ("aboveLine", "Above the line"), ("cantTell", "Can't tell"))]
        + [CountItem(label="Not measured yet", count=count(~Delivery.measurement.has()))],
        attempts=db.scalar(select(func.count()).select_from(Attempt)) or 0,
        attempt_reasons=[CountItem(label=c, count=n) for c, n in db.execute(
            select(Attempt.code, func.count()).group_by(Attempt.code).order_by(func.count().desc()))],
    )


@router.get("/admin/labels.csv", response_class=Response)
def labels_csv(db: DB, admin: AdminUser):
    """Confirmed labels, one row per reviewed delivery (same frame columns as data/labels.csv, plus the bin)."""
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["delivery_id", "coach", "bowler", "recorded_at", "ah_frame", "br_frame", "detected_ah", "detected_br", "bin", "reviewed_by",
                "extension_2d", "verdict", "pose_model"])
    # Only deliveries of bowlers who agreed to research use enter the dataset (FR-M10-08).
    q = (select(Delivery).join(Bowler, Bowler.id == Delivery.bowler_id)
         .where(Delivery.reviewed_at.is_not(None), Bowler.consent_research.is_(True))
         .options(joinedload(Delivery.bowler), joinedload(Delivery.coach), joinedload(Delivery.reviewer),
                  joinedload(Delivery.measurement))
         .order_by(Delivery.recorded_at))
    for d in db.scalars(q).unique():
        # The extension only when it was measured at the confirmed frames.
        m = d.measurement if d.measurement and (d.measurement.ah, d.measurement.br) == (d.label_ah, d.label_br) else None
        w.writerow([d.id, d.coach.name, d.bowler.alias, d.recorded_at.isoformat(), d.label_ah, d.label_br, d.ah, d.br,
                    d.bin, d.reviewer.name if d.reviewer else "",
                    "" if m is None or m.value is None else f"{m.value:.1f}", m.verdict if m else "", d.pass2_model])
    return Response(out.getvalue(), media_type="text/csv",
                    headers={"Content-Disposition": 'attachment; filename="movx-labels.csv"'})


@router.get("/admin/audit", response_model=list[AuditOut])
def audit_log(db: DB, admin: AdminUser, limit: int = Query(default=100, ge=1, le=1000)):
    rows = db.execute(select(AuditEvent, User.name).outerjoin(User, User.id == AuditEvent.user_id)
                      .order_by(AuditEvent.id.desc()).limit(limit)).all()
    return [AuditOut(at=e.at, user_name=name or "", action=e.action, target_type=e.target_type,
                     target_id=e.target_id, detail=e.detail or {}) for e, name in rows]
