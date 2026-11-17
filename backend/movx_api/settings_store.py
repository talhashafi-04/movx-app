from sqlalchemy.orm import Session

from .models import Setting, User
from .schemas import ScreeningSettings

KEY = "screening"


def screening(db: Session) -> ScreeningSettings:
    row = db.get(Setting, KEY)
    return ScreeningSettings.model_validate(row.value) if row else ScreeningSettings()


def save_screening(db: Session, value: ScreeningSettings, user: User) -> None:
    row = db.get(Setting, KEY)
    data = value.model_dump()
    if row is None:
        db.add(Setting(key=KEY, value=data, updated_by=user.id))
    else:
        row.value = data
        row.updated_by = user.id
