from sqlalchemy.orm import Session

from .models import Setting, User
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
