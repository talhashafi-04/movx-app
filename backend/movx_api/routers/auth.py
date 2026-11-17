from datetime import UTC, datetime, timedelta

from fastapi import APIRouter, HTTPException, Request, status
from sqlalchemy import select

from .. import audit
from ..config import get_settings
from ..deps import DB, CurrentUser
from ..models import RefreshToken, User
from ..ratelimit import login_limiter
from ..schemas import LoginIn, PasswordChangeIn, RefreshIn, RegisterIn, TokensOut, UserOut
from ..security import access_token, hash_password, hash_refresh, needs_rehash, new_refresh_token, verify_password

router = APIRouter(prefix="/auth", tags=["auth"])


def _aware(d: datetime) -> datetime:
    return d if d.tzinfo else d.replace(tzinfo=UTC)


def _issue(db, user: User) -> TokensOut:
    s = get_settings()
    token, digest = new_refresh_token()
    db.add(RefreshToken(user_id=user.id, token_hash=digest,
                        expires_at=datetime.now(UTC) + timedelta(days=s.refresh_token_days)))
    return TokensOut(access_token=access_token(user.id, user.role), refresh_token=token,
                     expires_in=s.access_token_minutes * 60, user=UserOut.model_validate(user))


@router.post("/register", status_code=status.HTTP_201_CREATED, response_model=UserOut)
def register(body: RegisterIn, db: DB, request: Request):
    """A coach signs up. The account waits for an admin to approve it before it can sign in."""
    ip = request.client.host if request.client else "?"
    if not login_limiter.allow(f"register:{ip}", get_settings().login_attempts_per_minute):
        raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS, "Too many attempts. Wait a minute and try again.")
    email = body.email.lower()
    if db.scalar(select(User).where(User.email == email)):
        raise HTTPException(status.HTTP_409_CONFLICT, "An account with this email already exists.")
    user = User(email=email, name=body.name.strip(), academy=body.academy.strip(),
                password_hash=hash_password(body.password), role="coach", status="pending")
    db.add(user)
    db.flush()
    audit.record(db, user, "user.register", "user", user.id)
    db.commit()
    return user


@router.post("/login", response_model=TokensOut)
def login(body: LoginIn, db: DB, request: Request):
    ip = request.client.host if request.client else "?"
    email = body.email.lower()
    limit = get_settings().login_attempts_per_minute
    if not (login_limiter.allow(f"login-ip:{ip}", limit * 3) and login_limiter.allow(f"login:{email}", limit)):
        raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS, "Too many attempts. Wait a minute and try again.")
    user = db.scalar(select(User).where(User.email == email))
    if not verify_password(body.password, user.password_hash if user else None):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Wrong email or password.")
    if user.status == "pending":
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Your account is waiting for an admin to approve it.")
    if user.status == "disabled":
        raise HTTPException(status.HTTP_403_FORBIDDEN, "This account has been disabled. Contact your admin.")
    if needs_rehash(user.password_hash):
        user.password_hash = hash_password(body.password)
    user.last_login_at = datetime.now(UTC)
    out = _issue(db, user)
    audit.record(db, user, "user.login", "user", user.id)
    db.commit()
    return out


@router.post("/refresh", response_model=TokensOut)
def refresh(body: RefreshIn, db: DB):
    """Swaps a refresh token for a new pair. Each refresh token works once (rotation)."""
    row = db.scalar(select(RefreshToken).where(RefreshToken.token_hash == hash_refresh(body.refresh_token)))
    now = datetime.now(UTC)
    if row is None or row.revoked_at is not None or _aware(row.expires_at) < now:
        if row is not None and row.revoked_at is not None:
            # A used token came back: someone may have copied it. Sign the user out everywhere.
            for t in db.scalars(select(RefreshToken).where(RefreshToken.user_id == row.user_id, RefreshToken.revoked_at.is_(None))):
                t.revoked_at = now
            db.commit()
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Session expired. Sign in again.")
    user = db.get(User, row.user_id)
    if user is None or user.status != "active":
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "This account can't sign in.")
    row.revoked_at = now
    out = _issue(db, user)
    db.commit()
    return out


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
def logout(body: RefreshIn, db: DB):
    row = db.scalar(select(RefreshToken).where(RefreshToken.token_hash == hash_refresh(body.refresh_token)))
    if row is not None and row.revoked_at is None:
        row.revoked_at = datetime.now(UTC)
        db.commit()


@router.get("/me", response_model=UserOut)
def me(user: CurrentUser):
    return user


@router.post("/password", status_code=status.HTTP_204_NO_CONTENT)
def change_password(body: PasswordChangeIn, user: CurrentUser, db: DB):
    if not verify_password(body.current_password, user.password_hash):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Current password is wrong.")
    user.password_hash = hash_password(body.new_password)
    user.must_change_password = False
    audit.record(db, user, "user.password_change", "user", user.id)
    db.commit()
