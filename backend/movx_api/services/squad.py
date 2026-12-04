"""Bowlers and net sessions: create or update by the phone's id, delete with everything that hangs off them."""

from datetime import UTC, datetime

from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import audit, media
from ..models import Bowler, Delivery, NetSession, User
from ..schemas import BowlerIn, SessionIn
from .rows import bump, check_version, owned, tombstone


def put_bowler(db: Session, user: User, bowler_id: str, body: BowlerIn, if_match: int | None) -> Bowler:
    b = owned(db, Bowler, bowler_id, user, write=True)
    check_version(b, if_match)
    data = body.model_dump()
    if data["consent"] and data["consent_at"] is None:
        data["consent_at"] = b.consent_at if b and b.consent_at else datetime.now(UTC)
    if not data["consent"]:
        data["consent_at"] = None
    if b is None:
        b = Bowler(id=bowler_id, coach_id=user.id, version=1, **data)
        db.add(b)
        audit.record(db, user, "bowler.create", "bowler", bowler_id, consent=data["consent"])
    else:
        if b.consent != data["consent"]:
            audit.record(db, user, "bowler.consent", "bowler", bowler_id, consent=data["consent"])
        for k, v in data.items():
            setattr(b, k, v)
        bump(b)
    db.commit()
    db.refresh(b)
    return b


def delete_bowler(db: Session, user: User, bowler_id: str) -> None:
    """Removes the bowler with all their deliveries and frames (e.g. when consent is withdrawn)."""
    b = owned(db, Bowler, bowler_id, user, write=user.role != "admin")
    if b is None:
        return
    deliveries = list(db.scalars(select(Delivery).where(Delivery.bowler_id == b.id)))
    for d in deliveries:
        tombstone(db, "deliveries", d)
        db.delete(d)
    tombstone(db, "bowlers", b)
    db.delete(b)
    audit.record(db, user, "bowler.delete", "bowler", bowler_id, deliveries=len(deliveries))
    db.commit()
    for d in deliveries:  # files only after the rows are gone for good
        media.delete_frames(d.id)


def put_session(db: Session, user: User, session_id: str, body: SessionIn, if_match: int | None) -> NetSession:
    s = owned(db, NetSession, session_id, user, write=True)
    check_version(s, if_match)
    if s is None:
        s = NetSession(id=session_id, coach_id=user.id, version=1, **body.model_dump())
        db.add(s)
    else:
        for k, v in body.model_dump().items():
            setattr(s, k, v)
        bump(s)
    db.commit()
    db.refresh(s)
    return s


def delete_session(db: Session, user: User, session_id: str) -> None:
    """Deletes the session only; its deliveries stay, no longer grouped."""
    s = owned(db, NetSession, session_id, user, write=True)
    if s is not None:
        tombstone(db, "sessions", s)
        db.delete(s)
        db.commit()
