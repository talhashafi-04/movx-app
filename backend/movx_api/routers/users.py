from datetime import UTC, datetime

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, select

from .. import audit
from ..deps import DB, AdminUser
from ..models import Bowler, Delivery, RefreshToken, User
from ..schemas import CoachOut, TemporaryPasswordOut, UserCreateIn, UserPatchIn
from ..security import hash_password, temporary_password

router = APIRouter(prefix="/users", tags=["users (admin)"])


def _with_counts(db, users: list[User]) -> list[CoachOut]:
    ids = [u.id for u in users]
    bowlers = dict(db.execute(select(Bowler.coach_id, func.count()).where(Bowler.coach_id.in_(ids)).group_by(Bowler.coach_id)).all())
    deliveries = dict(db.execute(select(Delivery.coach_id, func.count()).where(Delivery.coach_id.in_(ids)).group_by(Delivery.coach_id)).all())
    return [CoachOut.model_validate(u).model_copy(update={"bowlers": bowlers.get(u.id, 0), "deliveries": deliveries.get(u.id, 0)}) for u in users]


@router.get("", response_model=list[CoachOut])
def list_users(db: DB, admin: AdminUser, role: str | None = None,
               status_: str | None = Query(default=None, alias="status")):
    q = select(User).order_by(User.status != "pending", User.name)
    if role:
        q = q.where(User.role == role)
    if status_:
        q = q.where(User.status == status_)
    return _with_counts(db, list(db.scalars(q)))


@router.post("", status_code=status.HTTP_201_CREATED, response_model=TemporaryPasswordOut)
def create_user(body: UserCreateIn, db: DB, admin: AdminUser):
    """Admin adds a coach or admin directly. They sign in with the temporary password and must change it."""
    email = body.email.lower()
    if db.scalar(select(User).where(User.email == email)):
        raise HTTPException(status.HTTP_409_CONFLICT, "An account with this email already exists.")
    pw = temporary_password()
    user = User(email=email, name=body.name, academy=body.academy, role=body.role, status="active",
                password_hash=hash_password(pw), must_change_password=True)
    db.add(user)
    db.flush()
    audit.record(db, admin, "user.create", "user", user.id, role=body.role)
    db.commit()
    return TemporaryPasswordOut(temporary_password=pw)


def _get(db, user_id: str) -> User:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No such user.")
    return user


def _revoke_all(db, user: User):
    now = datetime.now(UTC)
    for t in db.scalars(select(RefreshToken).where(RefreshToken.user_id == user.id, RefreshToken.revoked_at.is_(None))):
        t.revoked_at = now


@router.patch("/{user_id}", response_model=CoachOut)
def update_user(user_id: str, body: UserPatchIn, db: DB, admin: AdminUser):
    user = _get(db, user_id)
    changes = body.model_dump(exclude_none=True)
    if user.id == admin.id and (changes.get("status", "active") != "active" or changes.get("role", "admin") != "admin"):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "You can't disable or demote your own account.")
    for k, v in changes.items():
        setattr(user, k, v)
    if changes.get("status") == "disabled":
        _revoke_all(db, user)
    audit.record(db, admin, "user.update", "user", user.id, **changes)
    db.commit()
    return _with_counts(db, [user])[0]


@router.post("/{user_id}/reset-password", response_model=TemporaryPasswordOut)
def reset_password(user_id: str, db: DB, admin: AdminUser):
    user = _get(db, user_id)
    pw = temporary_password()
    user.password_hash = hash_password(pw)
    user.must_change_password = True
    _revoke_all(db, user)
    audit.record(db, admin, "user.reset_password", "user", user.id)
    db.commit()
    return TemporaryPasswordOut(temporary_password=pw)
