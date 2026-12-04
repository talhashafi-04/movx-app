"""Shared row rules: ownership, row versions (If-Match / 409) and delta pulls."""

from datetime import UTC, datetime

from fastapi import HTTPException, status
from sqlalchemy.orm import Session

from ..models import User


def owned(db: Session, model, obj_id: str, user: User, *, write: bool):
    """The row if this user may see it (write=False) or change it (write=True); None if it doesn't exist."""
    obj = db.get(model, obj_id)
    if obj is None:
        return None
    if obj.coach_id != user.id and not (user.role == "admin" and not write):
        # Another coach's record: answer as if it did not exist.
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found.")
    return obj


def parse_if_match(header: str | None) -> int | None:
    """If-Match carries the row version the phone last saw, as 7 or "7". None when absent (pre-1.16 phones)."""
    if header is None or header.strip() in ("", "*"):
        return None
    try:
        return int(header.strip().strip('"').removeprefix("W/").strip('"'))
    except ValueError:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "If-Match must be a row version number.")


def check_version(obj, expected: int | None) -> None:
    """409 when the row changed since the phone last saw it, so two phones can't silently overwrite each other."""
    if obj is not None and expected is not None and obj.version != expected:
        raise HTTPException(status.HTTP_409_CONFLICT, {
            "code": "version_conflict",
            "message": "This was changed on another device. Your copy was updated to the latest one.",
            "version": obj.version,
        })


def tombstone(db: Session, table: str, obj) -> None:
    """Note a deletion so the owner's other phones drop their copy on their next delta pull."""
    from ..models import DeletedRow
    db.add(DeletedRow(table_name=table, row_id=obj.id, coach_id=obj.coach_id))


def bump(obj) -> None:
    obj.version = (obj.version or 0) + 1


def since(ms: int | None) -> datetime | None:
    return None if ms is None else datetime.fromtimestamp(ms / 1000, UTC)
