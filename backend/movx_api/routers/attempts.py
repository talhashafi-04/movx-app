"""Rejected and failed analyses from the phones (FR-M5-04), without frames: how often the app declines to
measure, and why, is the coverage half of "reject rather than guess"."""
from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, HTTPException, Path, Query, status
from sqlalchemy import select

from ..deps import DB, AdminUser, CurrentUser
from ..models import Attempt, Bowler
from ..schemas import AttemptIn, AttemptOut

router = APIRouter(prefix="/attempts", tags=["attempts"])
ClientId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.-]{1,64}$")]


def _out(a: Attempt) -> AttemptOut:
    return AttemptOut(id=a.id, coach_id=a.coach_id, bowler_id=a.bowler_id, created_at=int(a.created_at.timestamp() * 1000),
                      code=a.code, stage=a.stage, message=a.message, detail=a.detail, pass2_model=a.pass2_model,
                      policy_version=a.policy_version, app_version=a.app_version)


@router.put("/{attempt_id}", response_model=AttemptOut)
def put_attempt(body: AttemptIn, db: DB, user: CurrentUser, attempt_id: ClientId):
    """Safe to retry. The bowler is dropped if it isn't this coach's (e.g. not synced yet)."""
    if user.role != "coach":
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only coaches send attempts.")
    a = db.get(Attempt, attempt_id)
    if a is not None and a.coach_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    b = db.get(Bowler, body.bowler_id) if body.bowler_id else None
    values = dict(bowler_id=b.id if b is not None and b.coach_id == user.id else None,
                  created_at=datetime.fromtimestamp(body.created_at / 1000, UTC), code=body.code, stage=body.stage or "",
                  message=body.message or "", detail=body.detail or "", pass2_model=body.pass2_model or "",
                  policy_version=body.policy_version, app_version=body.app_version or "")
    if a is None:
        a = Attempt(id=attempt_id, coach_id=user.id, **values)
        db.add(a)
    else:
        for k, v in values.items():
            setattr(a, k, v)
    db.commit()
    return _out(a)


@router.get("", response_model=list[AttemptOut])
def list_attempts(db: DB, admin: AdminUser, limit: int = Query(default=200, ge=1, le=1000)):
    return [_out(a) for a in db.scalars(select(Attempt).order_by(Attempt.created_at.desc()).limit(limit))]
