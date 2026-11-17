"""Admin commands.

    python -m movx_api.cli create-admin --email you@example.com --name "Your Name"
        (asks for the password; or set MOVX_ADMIN_PASSWORD)
"""

import argparse
import getpass
import os
import sys

from sqlalchemy import select

from . import audit
from .db import session
from .models import User
from .security import hash_password


def create_admin(email: str, name: str) -> None:
    password = os.environ.get("MOVX_ADMIN_PASSWORD") or getpass.getpass("Password (8+ characters): ")
    if len(password) < 8:
        sys.exit("Password must be at least 8 characters.")
    with session() as db:
        user = db.scalar(select(User).where(User.email == email.lower()))
        if user is None:
            user = User(email=email.lower(), name=name, password_hash=hash_password(password), role="admin", status="active")
            db.add(user)
            db.flush()
            audit.record(db, None, "user.create_admin_cli", "user", user.id)
            print(f"Created admin {email}.")
        else:
            user.role, user.status, user.password_hash = "admin", "active", hash_password(password)
            audit.record(db, None, "user.promote_admin_cli", "user", user.id)
            print(f"{email} is now an active admin with the new password.")
        db.commit()


def main() -> None:
    p = argparse.ArgumentParser(prog="movx_api.cli")
    sub = p.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("create-admin", help="create or promote an admin account")
    a.add_argument("--email", required=True)
    a.add_argument("--name", default="Admin")
    args = p.parse_args()
    if args.cmd == "create-admin":
        create_admin(args.email, args.name)


if __name__ == "__main__":
    main()
