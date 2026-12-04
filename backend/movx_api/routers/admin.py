import csv
import io

from fastapi import APIRouter, Query
from fastapi.responses import Response
from sqlalchemy import and_, func, select
from sqlalchemy.orm import joinedload

from .. import audit
from ..deps import DB, AdminUser, CurrentUser
from ..models import AuditEvent, Bowler, Delivery, User
from ..schemas import AuditOut, CountItem, OverviewOut, ScreeningSettings
from ..settings_store import save_screening, screening
from .deliveries import flagged

router = APIRouter(tags=["settings and admin"])


@router.get("/settings/screening", response_model=ScreeningSettings)
def get_screening(db: DB, user: CurrentUser):
    """Thresholds every phone uses for "Check" (FR-M5-03). Any signed-in user can read them."""
    return screening(db)


@router.put("/settings/screening", response_model=ScreeningSettings)
def put_screening(body: ScreeningSettings, db: DB, admin: AdminUser):
    save_screening(db, body, admin)
    audit.record(db, admin, "settings.screening", "settings", "screening", **body.model_dump())
    db.commit()
    return body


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
    )


@router.get("/admin/labels.csv", response_class=Response)
def labels_csv(db: DB, admin: AdminUser):
    """Confirmed labels, one row per reviewed delivery (same frame columns as data/labels.csv, plus the bin)."""
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["delivery_id", "coach", "bowler", "recorded_at", "ah_frame", "br_frame", "detected_ah", "detected_br", "bin", "reviewed_by"])
    q = (select(Delivery).where(Delivery.reviewed_at.is_not(None))
         .options(joinedload(Delivery.bowler), joinedload(Delivery.coach), joinedload(Delivery.reviewer))
         .order_by(Delivery.recorded_at))
    for d in db.scalars(q).unique():
        w.writerow([d.id, d.coach.name, d.bowler.alias, d.recorded_at.isoformat(), d.label_ah, d.label_br, d.ah, d.br,
                    d.bin, d.reviewer.name if d.reviewer else ""])
    return Response(out.getvalue(), media_type="text/csv",
                    headers={"Content-Disposition": 'attachment; filename="movx-labels.csv"'})


@router.get("/admin/audit", response_model=list[AuditOut])
def audit_log(db: DB, admin: AdminUser, limit: int = Query(default=100, ge=1, le=1000)):
    rows = db.execute(select(AuditEvent, User.name).outerjoin(User, User.id == AuditEvent.user_id)
                      .order_by(AuditEvent.id.desc()).limit(limit)).all()
    return [AuditOut(at=e.at, user_name=name or "", action=e.action, target_type=e.target_type,
                     target_id=e.target_id, detail=e.detail or {}) for e, name in rows]
