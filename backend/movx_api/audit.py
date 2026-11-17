from sqlalchemy.orm import Session

from .models import AuditEvent, User


def record(db: Session, user: User | None, action: str, target_type: str = "", target_id: str = "", **detail) -> None:
    """Adds an audit row to the current transaction; the caller commits."""
    db.add(AuditEvent(user_id=user.id if user else None, action=action, target_type=target_type,
                      target_id=target_id, detail=detail))
