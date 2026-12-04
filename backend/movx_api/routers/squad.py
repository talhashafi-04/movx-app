"""Bowlers and net sessions. A coach sees and edits only their own; an admin can read everyone's.
The rules live in services/squad.py; this module only speaks HTTP."""

from datetime import UTC
from typing import Annotated

from fastapi import APIRouter, Header, Path, Query, Response, status
from sqlalchemy import select

from ..deps import DB, CurrentUser
from ..models import Bowler, DeletedRow, NetSession
from ..schemas import BowlerIn, BowlerOut, SessionIn, SessionOut
from ..services import squad
from ..services.rows import parse_if_match, since

router = APIRouter(tags=["squad"])
# Ids are made on the phone. Annotated, so each path parameter gets its own copy of the rule.
ClientId = Annotated[str, Path(pattern=r"^[A-Za-z0-9_.-]{1,64}$")]
IfMatch = Annotated[str | None, Header(alias="If-Match")]
UpdatedSince = Annotated[int | None, Query(alias="updatedSince", description="Only rows changed after this time (ms)")]


def _bowler_out(b: Bowler) -> BowlerOut:
    return BowlerOut.model_validate(b).model_copy(update={"coach_name": b.coach.name if b.coach else ""})


@router.get("/bowlers", response_model=list[BowlerOut])
def list_bowlers(db: DB, user: CurrentUser, updated_since: UpdatedSince = None):
    q = select(Bowler).order_by(Bowler.alias)
    if user.role != "admin":
        q = q.where(Bowler.coach_id == user.id)
    if updated_since is not None:
        q = q.where(Bowler.updated_at > since(updated_since))
    return [_bowler_out(b) for b in db.scalars(q)]


@router.put("/bowlers/{bowler_id}", response_model=BowlerOut)
def put_bowler(body: BowlerIn, db: DB, user: CurrentUser, bowler_id: ClientId, response: Response,
               if_match: IfMatch = None):
    """Create or update (the id comes from the phone, so retries are safe). If-Match: the version last seen."""
    b = squad.put_bowler(db, user, bowler_id, body, parse_if_match(if_match))
    response.headers["ETag"] = f'"{b.version}"'
    return _bowler_out(b)


@router.delete("/bowlers/{bowler_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_bowler(db: DB, user: CurrentUser, bowler_id: ClientId):
    squad.delete_bowler(db, user, bowler_id)


@router.get("/deleted")
def list_deleted(db: DB, user: CurrentUser, updated_since: UpdatedSince = None):
    """Bowlers, sessions and deliveries deleted since a time (ms), for delta pulls. Own rows only."""
    q = select(DeletedRow).where(DeletedRow.coach_id == user.id).order_by(DeletedRow.id)
    if updated_since is not None:
        q = q.where(DeletedRow.deleted_at > since(updated_since))
    return [{"table": r.table_name, "id": r.row_id, "deletedAt": int(r.deleted_at.timestamp() * 1000)
             if r.deleted_at.tzinfo else int(r.deleted_at.replace(tzinfo=UTC).timestamp() * 1000)}
            for r in db.scalars(q)]


@router.get("/sessions", response_model=list[SessionOut])
def list_sessions(db: DB, user: CurrentUser, updated_since: UpdatedSince = None):
    q = select(NetSession).order_by(NetSession.started_at.desc())
    if user.role != "admin":
        q = q.where(NetSession.coach_id == user.id)
    if updated_since is not None:
        q = q.where(NetSession.updated_at > since(updated_since))
    return list(db.scalars(q))


@router.put("/sessions/{session_id}", response_model=SessionOut)
def put_session(body: SessionIn, db: DB, user: CurrentUser, session_id: ClientId, response: Response,
                if_match: IfMatch = None):
    s = squad.put_session(db, user, session_id, body, parse_if_match(if_match))
    response.headers["ETag"] = f'"{s.version}"'
    return s


@router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_session(db: DB, user: CurrentUser, session_id: ClientId):
    squad.delete_session(db, user, session_id)
