import os
import uuid

import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text


@pytest.fixture()
def client(tmp_path, monkeypatch):
    url = os.environ.get("MOVX_TEST_DATABASE_URL", f"sqlite:///{tmp_path}/test.db")
    if url.startswith("postgresql"):
        eng = create_engine(url)
        with eng.begin() as c:
            c.execute(text("drop schema public cascade; create schema public"))
        eng.dispose()
    monkeypatch.setenv("MOVX_DATABASE_URL", url)
    monkeypatch.setenv("MOVX_MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("MOVX_JWT_SECRET", "test-secret-test-secret-test-secret")
    from movx_api import config, db
    config.get_settings.cache_clear()
    db.reset_engine()
    command.upgrade(Config(os.path.join(os.path.dirname(__file__), "..", "alembic.ini")), "head")
    from movx_api.main import create_app
    from movx_api.ratelimit import login_limiter
    login_limiter.clear()
    with TestClient(create_app()) as c:
        yield c
    db.reset_engine()


def auth(token):
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def admin(client):
    os.environ["MOVX_ADMIN_PASSWORD"] = "admin-pass-123"
    from movx_api.cli import create_admin
    create_admin("admin@example.com", "Admin")
    r = client.post("/api/v1/auth/login", json={"email": "admin@example.com", "password": "admin-pass-123"})
    assert r.status_code == 200, r.text
    return r.json()


def make_coach(client, admin, email="coach@example.com", name="Coach"):
    r = client.post("/api/v1/auth/register", json={"email": email, "password": "coach-pass-123", "name": name})
    assert r.status_code == 201, r.text
    uid = r.json()["id"]
    r = client.patch(f"/api/v1/users/{uid}", json={"status": "active"}, headers=auth(admin["accessToken"]))
    assert r.status_code == 200, r.text
    r = client.post("/api/v1/auth/login", json={"email": email, "password": "coach-pass-123"})
    assert r.status_code == 200, r.text
    return r.json()


@pytest.fixture()
def coach(client, admin):
    return make_coach(client, admin)


def new_id():
    return str(uuid.uuid4())


def bowler(client, tok, consent=True, alias="Ali", research=True):
    bid = new_id()
    r = client.put(f"/api/v1/bowlers/{bid}", json={"alias": alias, "consent": consent, "consentResearch": research},
                   headers=auth(tok))
    assert r.status_code == 200, r.text
    return bid


def delivery_body(bowler_id, **kw):
    ws, we = 270, 280
    body = dict(bowlerId=bowler_id, createdAt=1763300000000, frameCount=808, width=848, height=478,
                windowStart=ws, windowEnd=we, ah=272, br=277, ahScore=0.9, brScore=0.9, ahSpread=0, brSpread=1,
                minScore=0.5, maxSpread=2, keypoints=[1.0] * ((we - ws + 1) * 51))
    body.update(kw)
    return body
