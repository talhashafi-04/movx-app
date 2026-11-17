"""Bowlers and net sessions. A coach sees and edits only their own; an admin can read everyone's."""

from datetime import UTC, datetime
from typing import Annotated

from fastapi import APIRouter, HTTPException, Path, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import audit, media
from ..deps import DB, CurrentUser
from ..models import Bowler, Delivery, NetSession, User
from ..schemas import BowlerIn, BowlerOut, SessionIn, SessionOut

router = APIRouter(tags=["squad"])
# Ids are made on the phone. Annotated, so each path parameter gets its own copy of the rule.
ClientId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.-]{1,64}$")]


def _bowler_out(b: Bowler) -> BowlerOut:
    return BowlerOut.model_validate(b).model_copy(update={"coach_name": b.coach.name if b.coach else ""})


def _owned(db: Session, model, obj_id: str, user: User, *, write: bool):
    obj = db.get(model, obj_id)
    if obj is None:
        return None
    if obj.coach_id != user.id and not (user.role == "admin" and not write):
        # Another coach's record: answer as if it did not exist.
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    return obj


@router.get("/bowlers", response_model=list[BowlerOut])
def list_bowlers(db: DB, user: CurrentUser):
    q = select(Bowler).order_by(Bowler.alias)
    if user.role != "admin":
        q = q.where(Bowler.coach_id == user.id)
    return [_bowler_out(b) for b in db.scalars(q)]


@router.put("/bowlers/{bowler_id}", response_model=BowlerOut)
def put_bowler(body: BowlerIn, db: DB, user: CurrentUser, bowler_id: ClientId):
    """Create or update (the id comes from the phone, so retries are safe)."""
    b = _owned(db, Bowler, bowler_id, user, write=True)
    data = body.model_dump()
    if data["consent"] and data["consent_at"] is None:
        data["consent_at"] = b.consent_at if b and b.consent_at else datetime.now(UTC)
    if not data["consent"]:
        data["consent_at"] = None
    if b is None:
        b = Bowler(id=bowler_id, coach_id=user.id, **data)
        db.add(b)
        audit.record(db, user, "bowler.create", "bowler", bowler_id, consent=data["consent"])
    else:
        if b.consent != data["consent"]:
            audit.record(db, user, "bowler.consent", "bowler", bowler_id, consent=data["consent"])
        for k, v in data.items():
            setattr(b, k, v)
    db.commit()
    db.refresh(b)
    return _bowler_out(b)


@router.delete("/bowlers/{bowler_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_bowler(db: DB, user: CurrentUser, bowler_id: ClientId):
    """Removes the bowler with all their deliveries and frames (e.g. when consent is withdrawn)."""
    b = _owned(db, Bowler, bowler_id, user, write=user.role != "admin")
    if b is None:
        return
    ids = list(db.scalars(select(Delivery.id).where(Delivery.bowler_id == b.id)))
    for d in db.scalars(select(Delivery).where(Delivery.bowler_id == b.id)):
        db.delete(d)
    db.delete(b)
    audit.record(db, user, "bowler.delete", "bowler", bowler_id, deliveries=len(ids))
    db.commit()
    for i in ids:
        media.delete_frames(i)


@router.get("/sessions", response_model=list[SessionOut])
def list_sessions(db: DB, user: CurrentUser):
    q = select(NetSession).order_by(NetSession.started_at.desc())
    if user.role != "admin":
        q = q.where(NetSession.coach_id == user.id)
    return list(db.scalars(q))


@router.put("/sessions/{session_id}", response_model=SessionOut)
def put_session(body: SessionIn, db: DB, user: CurrentUser, session_id: ClientId):
    s = _owned(db, NetSession, session_id, user, write=True)
    if s is None:
        s = NetSession(id=session_id, coach_id=user.id, **body.model_dump())
        db.add(s)
    else:
        for k, v in body.model_dump().items():
            setattr(s, k, v)
    db.commit()
    db.refresh(s)
    return s


@router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_session(db: DB, user: CurrentUser, session_id: ClientId):
    """Deletes the session only; its deliveries stay, no longer grouped."""
    s = _owned(db, NetSession, session_id, user, write=True)
    if s is not None:
        db.delete(s)
        db.commit()
