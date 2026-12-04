"""Every revision upgrades and downgrades with data in it (architecture review: each revision is tested
before release). Seeds 0003-era rows, then upgrade head, downgrade 0001, upgrade head. Runs on SQLite, and
on PostgreSQL in CI through MOVX_TEST_DATABASE_URL."""

import json
import os

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

INI = os.path.join(os.path.dirname(__file__), "..", "alembic.ini")


def test_round_trip_keeps_and_backfills_data(client):
    url = os.environ["MOVX_DATABASE_URL"]
    cfg = Config(INI)
    command.downgrade(cfg, "0003")
    eng = create_engine(url)
    kp = json.dumps([1.0] * 51)
    with eng.begin() as c:
        c.execute(text("insert into users (id, email, name, academy, password_hash, role, status, must_change_password, created_at) "
                       "values ('u1', 'c@x', 'C', '', 'x', 'coach', 'active', false, '2026-01-01'), "
                       "('u2', 'a@x', 'A', '', 'x', 'admin', 'active', false, '2026-01-01')"))
        c.execute(text("insert into bowlers (id, coach_id, alias, arm, style, under18, consent, notes, created_at, updated_at) "
                       "values ('b1', 'u1', 'B', 'right', 'pace', false, true, '', '2026-01-01', '2026-01-01')"))
        cols = ("id, coach_id, bowler_id, recorded_at, source, frame_count, width, height, window_start, window_end, ah, br, "
                "ah_score, br_score, ah_spread, br_spread, min_score, max_spread, pass2_model, accelerator, pass1_ms, pass2_ms, "
                "app_version, keypoints, frames_uploaded, created_at, updated_at")
        vals = ("'u1', 'b1', '2026-01-01', '', 10, 1, 1, 5, 5, 5, 5, 0.9, 0.9, 0, 0, 0.5, 4, '', '', 0, 0, '', :kp, 0, "
                "'2026-01-01', '2026-01-02'")
        c.execute(text(f"insert into deliveries ({cols}) values ('d1', {vals})"), {"kp": kp})
        c.execute(text(f"insert into deliveries ({cols}) values ('d2', {vals})"), {"kp": kp})
        c.execute(text("update deliveries set corrected_ah = 5, label_ah = 5, label_br = 5, bin = 'clean', "
                       "reviewed_at = '2026-01-03', reviewed_by = 'u2' where id = 'd1'"))
    command.upgrade(cfg, "head")
    with eng.connect() as c:
        assert c.execute(text("select count(*) from event_marks")).scalar() == 7  # 2 x 2 model, 1 coach, 2 admin
        assert c.execute(text("select count(*) from reviews")).scalar() == 1
        assert c.execute(text("select count(*) from delivery_keypoints")).scalar() == 2
        assert c.execute(text("select min(version) from deliveries")).scalar() == 1
    command.downgrade(cfg, "0001")
    with eng.connect() as c:
        row = c.execute(text("select corrected_ah, label_ah, bin, keypoints from deliveries where id = 'd1'")).one()
        assert row[0] == 5 and row[1] == 5 and row[2] == "clean" and row[3] is not None
    command.upgrade(cfg, "head")
    with eng.connect() as c:
        assert c.execute(text("select count(*) from event_marks")).scalar() == 7
    eng.dispose()
