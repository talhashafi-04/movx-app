"""1.16: row versions with If-Match (TC-25), delta pulls, keypoints table, AH/BR mark history and reviews,
and the minimum app version."""

import time

from conftest import auth, bowler, delivery_body, make_coach

V = "/api/v1"


def test_tc25_stale_write_gets_409_and_fresh_one_wins(client, admin, coach):
    """Two phones of one coach edit the same bowler: the second, still holding version 1, must not overwrite."""
    h = auth(coach["accessToken"])
    bid = bowler(client, coach["accessToken"])
    first = client.get(f"{V}/bowlers", headers=h).json()[0]
    assert first["version"] == 1
    r = client.put(f"{V}/bowlers/{bid}", json={"alias": "Phone A", "consent": True},
                   headers={**h, "If-Match": '"1"'})
    assert r.status_code == 200 and r.json()["version"] == 2 and r.headers["etag"] == '"2"'
    r = client.put(f"{V}/bowlers/{bid}", json={"alias": "Phone B", "consent": True}, headers={**h, "If-Match": "1"})
    assert r.status_code == 409
    detail = r.json()["detail"]
    assert detail["code"] == "version_conflict" and detail["version"] == 2
    assert client.get(f"{V}/bowlers", headers=h).json()[0]["alias"] == "Phone A"
    # After pulling version 2, phone B's write goes through.
    assert client.put(f"{V}/bowlers/{bid}", json={"alias": "Phone B", "consent": True},
                      headers={**h, "If-Match": "2"}).json()["version"] == 3
    # Pre-1.16 phones send no If-Match and keep last-write-wins.
    assert client.put(f"{V}/bowlers/{bid}", json={"alias": "Old phone", "consent": True}, headers=h).status_code == 200
    assert client.put(f"{V}/bowlers/{bid}", json={"alias": "x"}, headers={**h, "If-Match": "abc"}).status_code == 400


def test_delivery_versions_on_upload_and_correction(client, admin, coach):
    h = auth(coach["accessToken"])
    bid = bowler(client, coach["accessToken"])
    r = client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h)
    assert r.status_code == 200 and r.json()["version"] == 1
    r = client.patch(f"{V}/deliveries/d1/correction", json={"correctedAh": 273}, headers={**h, "If-Match": "1"})
    assert r.status_code == 200 and r.json()["version"] == 2
    r = client.patch(f"{V}/deliveries/d1/correction", json={"correctedAh": 274}, headers={**h, "If-Match": "1"})
    assert r.status_code == 409
    assert client.get(f"{V}/deliveries/d1", headers=h).json()["correctedAh"] == 273


def test_updated_since_returns_only_changed_rows(client, admin, coach):
    h = auth(coach["accessToken"])
    tok = coach["accessToken"]
    a = bowler(client, tok, alias="A")
    sid = "s1"
    client.put(f"{V}/sessions/{sid}", json={"startedAt": "2026-12-04T10:00:00Z"}, headers=h)
    client.put(f"{V}/deliveries/d1", json=delivery_body(a), headers=h)
    time.sleep(0.01)
    mark = int(time.time() * 1000)
    time.sleep(0.01)
    b = bowler(client, tok, alias="B")
    client.put(f"{V}/deliveries/d2", json=delivery_body(b), headers=h)
    assert [x["id"] for x in client.get(f"{V}/bowlers?updatedSince={mark}", headers=h).json()] == [b]
    assert client.get(f"{V}/sessions?updatedSince={mark}", headers=h).json() == []
    assert [x["id"] for x in client.get(f"{V}/deliveries?updatedSince={mark}", headers=h).json()] == ["d2"]
    assert len(client.get(f"{V}/bowlers", headers=h).json()) == 2


def test_keypoints_live_in_their_own_table(client, admin, coach):
    from movx_api.db import session
    from movx_api.models import Delivery, DeliveryKeypoints
    h = auth(coach["accessToken"])
    bid = bowler(client, coach["accessToken"])
    body = delivery_body(bid)
    client.put(f"{V}/deliveries/d1", json=body, headers=h)
    with session() as db:
        assert db.get(Delivery, "d1").keypoints is None
        assert db.get(DeliveryKeypoints, "d1").keypoints == body["keypoints"]
    assert client.get(f"{V}/deliveries/d1", headers=h).json()["keypoints"] == body["keypoints"]
    assert "keypoints" not in client.get(f"{V}/deliveries", headers=h).json()[0]


def test_marks_and_reviews_keep_history(client, admin, coach):
    h, ha = auth(coach["accessToken"]), auth(admin["accessToken"])
    bid = bowler(client, coach["accessToken"])
    client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h)
    client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h)  # a retried upload adds nothing
    client.patch(f"{V}/deliveries/d1/correction", json={"correctedAh": 273}, headers=h)
    client.patch(f"{V}/deliveries/d1/correction", json={"correctedAh": 274}, headers=h)
    client.post(f"{V}/deliveries/d1/review", json={"ah": 274, "br": 277, "bin": "clean"}, headers=ha)
    client.post(f"{V}/deliveries/d1/review", json={"ah": 275, "br": 277, "bin": "degraded"}, headers=ha)
    hist = client.get(f"{V}/deliveries/d1/history", headers=h).json()
    ah = [(m["source"], m["frame"]) for m in hist["marks"] if m["event"] == "ah"]
    assert ah == [("model", 272), ("coach", 273), ("coach", 274), ("admin", 274), ("admin", 275)]
    assert [(r["ah"], r["bin"]) for r in hist["reviews"]] == [(274, "clean"), (275, "degraded")]
    d = client.get(f"{V}/deliveries/d1", headers=h).json()
    assert d["correctedAh"] == 275 and d["bin"] == "degraded"  # the row still carries the latest for old phones
    other = make_coach(client, admin, "other@example.com", "Other")
    assert client.get(f"{V}/deliveries/d1/history", headers=auth(other["accessToken"])).status_code == 404


def test_minimum_app_version_answers_426(client, admin, coach, monkeypatch):
    from movx_api import config
    from movx_api.main import create_app
    from fastapi.testclient import TestClient
    monkeypatch.setenv("MOVX_MIN_APP_VERSION", "1.16.0")
    config.get_settings.cache_clear()
    with TestClient(create_app()) as c:
        h = auth(coach["accessToken"])
        r = c.get(f"{V}/bowlers", headers=h)  # an old phone sends no version
        assert r.status_code == 426 and r.json()["detail"]["code"] == "update_required"
        assert c.get(f"{V}/bowlers", headers={**h, "X-Movx-App": "1.15.0+15"}).status_code == 426
        assert c.get(f"{V}/bowlers", headers={**h, "X-Movx-App": "1.16.0+16"}).status_code == 200
        assert c.get(f"{V}/bowlers", headers={**h, "X-Movx-App": "1.17.2"}).status_code == 200
        assert c.get("/healthz").status_code == 200
    config.get_settings.cache_clear()


def test_deletions_reach_delta_pulls(client, admin, coach):
    h = auth(coach["accessToken"])
    bid = bowler(client, coach["accessToken"])
    client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h)
    client.put(f"{V}/sessions/s1", json={"startedAt": "2026-12-04T10:00:00Z"}, headers=h)
    mark = int(time.time() * 1000) - 1
    client.delete(f"{V}/bowlers/{bid}", headers=h)
    client.delete(f"{V}/sessions/s1", headers=h)
    gone = {(r["table"], r["id"]) for r in client.get(f"{V}/deleted?updatedSince={mark}", headers=h).json()}
    assert gone == {("bowlers", bid), ("deliveries", "d1"), ("sessions", "s1")}
    other = make_coach(client, admin, "o2@example.com", "O2")
    assert client.get(f"{V}/deleted", headers=auth(other["accessToken"])).json() == []


def test_coach_change_after_review_needs_the_new_version(client, admin, coach):
    """Architecture review 1: a review bumps the version; a stale correction gets 409, a fresh one works."""
    h, ha = auth(coach["accessToken"]), auth(admin["accessToken"])
    bid = bowler(client, coach["accessToken"])
    v = client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h).json()["version"]
    reviewed = client.post(f"{V}/deliveries/d1/review", json={"ah": 273, "br": 277, "bin": "clean"}, headers=ha).json()
    assert reviewed["version"] == v + 1
    assert client.get(f"{V}/deliveries", headers=h).json()[0]["version"] == v + 1  # the phone's merge reads this
    r = client.put(f"{V}/deliveries/d1", json=delivery_body(bid, deliveryType="Yorker"), headers={**h, "If-Match": str(v)})
    assert r.status_code == 409
    r = client.put(f"{V}/deliveries/d1", json=delivery_body(bid, deliveryType="Yorker"), headers={**h, "If-Match": str(v + 1)})
    assert r.status_code == 200 and r.json()["deliveryType"] == "Yorker"


def test_remeasure_touches_only_the_measurement(client, admin, coach):
    """Architecture review A: a re-measurement after a policy change must not add coach marks or move frames."""
    h, ha = auth(coach["accessToken"]), auth(admin["accessToken"])
    bid = bowler(client, coach["accessToken"])
    client.put(f"{V}/deliveries/d1", json=delivery_body(bid), headers=h)
    client.post(f"{V}/deliveries/d1/review", json={"ah": 273, "br": 277, "bin": "clean"}, headers=ha)
    before = client.get(f"{V}/deliveries/d1/history", headers=h).json()
    m = {"algorithm": "elbow-2d-3", "ah": 273, "br": 277, "value": 7.5, "verdict": "clear", "policyVersion": 4}
    r = client.put(f"{V}/deliveries/d1/measurement", json=m, headers=h)
    assert r.status_code == 200 and r.json()["measurement"]["value"] == 7.5
    assert client.get(f"{V}/deliveries/d1/history", headers=h).json() == before
    from movx_api.db import session
    from movx_api.models import Delivery
    with session() as db:
        d = db.get(Delivery, "d1")
        assert (d.corrected_ah, d.corrected_br, d.label_ah) == (None, None, 273)
    assert client.put(f"{V}/deliveries/d1/measurement", json={**m, "ah": 272}, headers=h).status_code == 422
