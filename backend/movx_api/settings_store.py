from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from . import media
from .models import Delivery, Setting, User
from .schemas import ScreeningSettings

KEY = "screening"


def screening(db: Session) -> ScreeningSettings:
    row = db.get(Setting, KEY)
    return ScreeningSettings.model_validate(row.value) if row else ScreeningSettings()


def save_screening(db: Session, value: ScreeningSettings, user: User) -> ScreeningSettings:
    """Each save is a new policy version, so every result can name the policy it was analysed with."""
    row = db.get(Setting, KEY)
    value = value.model_copy(update={"version": screening(db).version + 1})
    data = value.model_dump()
    if row is None:
        db.add(Setting(key=KEY, value=data, updated_by=user.id))
    else:
        row.value = data
        row.updated_by = user.id
    return value


def purge_frames(db: Session, days: int) -> int:
    """Deletes the delivery-window frames of deliveries recorded more than [days] ago (FR-M10-05).
    Keypoints and the measurement stay, so lists, trends and the labels export keep working. Returns how many."""
    if days <= 0:
        return 0
    cut = datetime.now(UTC) - timedelta(days=days)
    n = 0
    for d in db.scalars(select(Delivery).where(Delivery.recorded_at < cut, Delivery.frames_deleted_at.is_(None),
                                               Delivery.frames_uploaded > 0)):
        media.delete_frames(d.id)
        d.frames_uploaded = 0
        d.frames_deleted_at = datetime.now(UTC)
        n += 1
    return n
