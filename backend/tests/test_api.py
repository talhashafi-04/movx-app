import io
import zipfile

from conftest import auth, bowler, delivery_body, make_coach, new_id

V = "/api/v1"
JPEG = b"\xff\xd8\xff\xe0" + b"0" * 100


def test_health(client):
    assert client.get("/healthz").json()["status"] == "ok"


def test_register_waits_for_approval(client, admin):
    r = client.post(f"{V}/auth/register", json={"email": "New@Example.com", "password": "longenough1", "name": "N"})
    assert r.status_code == 201 and r.json()["status"] == "pending" and r.json()["email"] == "new@example.com"
    r = client.post(f"{V}/auth/login", json={"email": "new@example.com", "password": "longenough1"})
    assert r.status_code == 403 and "approve" in r.json()["detail"]
    assert client.post(f"{V}/auth/register", json={"email": "new@example.com", "password": "longenough1", "name": "N"}).status_code == 409
    assert client.post(f"{V}/auth/register", json={"email": "x@example.com", "password": "short", "name": "N"}).status_code == 422


def test_login_errors_and_rate_limit(client, admin):
    r = client.post(f"{V}/auth/login", json={"email": "admin@example.com", "password": "wrong-password"})
    assert r.status_code == 401
    assert client.post(f"{V}/auth/login", json={"email": "nobody@example.com", "password": "x"}).status_code == 401
    codes = [client.post(f"{V}/auth/login", json={"email": "admin@example.com", "password": "wrong"}).status_code for _ in range(12)]
    assert 429 in codes


def test_requires_token(client):
    assert client.get(f"{V}/bowlers").status_code == 401
    assert client.get(f"{V}/bowlers", headers=auth("garbage")).status_code == 401


def test_refresh_rotation_and_reuse(client, coach):
    r = client.post(f"{V}/auth/refresh", json={"refreshToken": coach["refreshToken"]})
    assert r.status_code == 200
    new = r.json()
    # The old token was used once already: reusing it signs the user out everywhere.
    assert client.post(f"{V}/auth/refresh", json={"refreshToken": coach["refreshToken"]}).status_code == 401
    assert client.post(f"{V}/auth/refresh", json={"refreshToken": new["refreshToken"]}).status_code == 401


def test_logout(client, coach):
    assert client.post(f"{V}/auth/logout", json={"refreshToken": coach["refreshToken"]}).status_code == 204
    assert client.post(f"{V}/auth/refresh", json={"refreshToken": coach["refreshToken"]}).status_code == 401


def test_coaches_only_see_their_own(client, admin, coach):
    other = make_coach(client, admin, "other@example.com", "Other")
    bid = bowler(client, coach["accessToken"])
    assert [b["id"] for b in client.get(f"{V}/bowlers", headers=auth(coach["accessToken"])).json()] == [bid]
    assert client.get(f"{V}/bowlers", headers=auth(other["accessToken"])).json() == []
    # Other coach can't overwrite or delete it.
    assert client.put(f"{V}/bowlers/{bid}", json={"alias": "x"}, headers=auth(other["accessToken"])).status_code == 404
    client.delete(f"{V}/bowlers/{bid}", headers=auth(other["accessToken"]))
    assert len(client.get(f"{V}/bowlers", headers=auth(coach["accessToken"])).json()) == 1
    # Admin sees everyone's, with the coach's name.
    allb = client.get(f"{V}/bowlers", headers=auth(admin["accessToken"])).json()
    assert allb[0]["coachName"] == "Coach"
    did = new_id()
    assert client.put(f"{V}/deliveries/{did}", json=delivery_body(bid), headers=auth(coach["accessToken"])).status_code == 200
    assert client.get(f"{V}/deliveries/{did}", headers=auth(other["accessToken"])).status_code == 404
    assert client.get(f"{V}/deliveries", headers=auth(other["accessToken"])).json() == []
    assert len(client.get(f"{V}/deliveries", headers=auth(admin["accessToken"])).json()) == 1


def test_sessions_and_delivery_link(client, admin, coach):
    t = coach["accessToken"]
    sid, bid = new_id(), bowler(client, t)
    r = client.put(f"{V}/sessions/{sid}", json={"startedAt": "2026-11-17T10:00:00Z", "location": "Main nets"}, headers=auth(t))
    assert r.status_code == 200 and r.json()["endedAt"] is None
    r = client.put(f"{V}/sessions/{sid}", json={"startedAt": "2026-11-17T10:00:00Z", "endedAt": "2026-11-17T11:00:00Z"},
                   headers=auth(t))
    assert r.json()["endedAt"] is not None
    assert [s["id"] for s in client.get(f"{V}/sessions", headers=auth(t)).json()] == [sid]
    # A delivery can only point at a session the server has.
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid, sessionId="nope"), headers=auth(t)).status_code == 409
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid, sessionId=sid), headers=auth(t)).status_code == 200
    assert client.get(f"{V}/deliveries", params={"sessionId": sid}, headers=auth(t)).json()[0]["sessionId"] == sid
    assert client.put(f"{V}/sessions/bad id!", json={"startedAt": "2026-11-17T10:00:00Z"}, headers=auth(t)).status_code in (404, 422)
    assert client.delete(f"{V}/sessions/{sid}", headers=auth(t)).status_code == 204
    assert client.get(f"{V}/sessions", headers=auth(t)).json() == []


def test_consent_required_for_upload(client, coach):
    t = coach["accessToken"]
    bid = bowler(client, t, consent=False)
    r = client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid), headers=auth(t))
    assert r.status_code == 409 and "consent" in r.json()["detail"]
    r = client.put(f"{V}/bowlers/{bid}", json={"alias": "Ali", "consent": True}, headers=auth(t))
    assert r.json()["consentAt"] is not None
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid), headers=auth(t)).status_code == 200


def test_delivery_validation(client, coach):
    t = coach["accessToken"]
    bid = bowler(client, t)
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid, ah=100), headers=auth(t)).status_code == 422
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid, keypoints=[1.0] * 51), headers=auth(t)).status_code == 422
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body("nope"), headers=auth(t)).status_code == 409
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid, sessionId="nope"), headers=auth(t)).status_code == 409
    assert client.put(f"{V}/deliveries/bad%2Fid", json=delivery_body(bid), headers=auth(t)).status_code in (404, 422)


def test_upload_is_idempotent_and_correctable(client, coach):
    t = coach["accessToken"]
    bid, did = bowler(client, t), new_id()
    for _ in range(2):
        assert client.put(f"{V}/deliveries/{did}", json=delivery_body(bid), headers=auth(t)).status_code == 200
    assert len(client.get(f"{V}/deliveries", headers=auth(t)).json()) == 1
    r = client.patch(f"{V}/deliveries/{did}/correction", json={"correctedBr": 278}, headers=auth(t))
    assert r.json()["correctedBr"] == 278
    assert client.patch(f"{V}/deliveries/{did}/correction", json={"correctedBr": 999}, headers=auth(t)).status_code == 422


def _zip(files):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        for name, data in files.items():
            z.writestr(name, data)
    return buf.getvalue()


def test_frames(client, admin, coach):
    t = coach["accessToken"]
    bid, did = bowler(client, t), new_id()
    client.put(f"{V}/deliveries/{did}", json=delivery_body(bid), headers=auth(t))
    body = _zip({f"{i:05d}.jpg": JPEG for i in range(11)} | {"../evil.jpg": JPEG, "notes.txt": b"x"})
    r = client.put(f"{V}/deliveries/{did}/frames", content=body, headers=auth(t) | {"content-type": "application/zip"})
    assert r.status_code == 200 and r.json()["framesUploaded"] == 11
    r = client.get(f"{V}/deliveries/{did}/frames/00003.jpg", headers=auth(t))
    assert r.status_code == 200 and r.content == JPEG and r.headers["content-type"] == "image/jpeg"
    assert client.get(f"{V}/deliveries/{did}/frames/00003.jpg", headers=auth(admin["accessToken"])).status_code == 200
    other = make_coach(client, admin, "o2@example.com", "O2")
    assert client.get(f"{V}/deliveries/{did}/frames/00003.jpg", headers=auth(other["accessToken"])).status_code == 404
    bad = _zip({"00000.jpg": b"not a jpeg"})
    assert client.put(f"{V}/deliveries/{did}/frames", content=bad, headers=auth(t)).status_code == 422
    assert client.put(f"{V}/deliveries/{did}/frames", content=b"not a zip", headers=auth(t)).status_code == 422
    outside = _zip({"00050.jpg": JPEG})
    assert client.put(f"{V}/deliveries/{did}/frames", content=outside, headers=auth(t)).status_code == 422


def test_review_and_queue(client, admin, coach):
    t, a = coach["accessToken"], admin["accessToken"]
    bid = bowler(client, t)
    ok, flagged = new_id(), new_id()
    client.put(f"{V}/deliveries/{ok}", json=delivery_body(bid), headers=auth(t))
    client.put(f"{V}/deliveries/{flagged}", json=delivery_body(bid, brScore=0.3, createdAt=1763300001000), headers=auth(t))
    q = client.get(f"{V}/deliveries?review=flagged", headers=auth(a)).json()
    assert [d["id"] for d in q] == [flagged] and q[0]["needsCheck"]
    assert client.post(f"{V}/deliveries/{flagged}/review", json={"ah": 272, "br": 278, "bin": "clean"}, headers=auth(t)).status_code == 403
    r = client.post(f"{V}/deliveries/{flagged}/review", json={"ah": 272, "br": 278, "bin": "degraded"}, headers=auth(a))
    assert r.status_code == 200 and r.json()["bin"] == "degraded" and r.json()["reviewedBy"] == "Admin"
    assert r.json()["correctedBr"] == 278  # the confirmed label is what the coach sees too
    assert client.get(f"{V}/deliveries?review=flagged", headers=auth(a)).json() == []
    assert len(client.get(f"{V}/deliveries?review=reviewed", headers=auth(a)).json()) == 1
    ov = client.get(f"{V}/admin/overview", headers=auth(a)).json()
    assert ov["deliveries"] == 2 and ov["reviewed"] == 1 and ov["toReview"] == 0
    assert {c["label"]: c["count"] for c in ov["bins"]}["Degraded"] == 1
    csv = client.get(f"{V}/admin/labels.csv", headers=auth(a))
    assert csv.status_code == 200 and flagged in csv.text and ",278," in csv.text
    assert client.get(f"{V}/admin/overview", headers=auth(t)).status_code == 403


def test_settings(client, admin, coach):
    t, a = coach["accessToken"], admin["accessToken"]
    assert client.get(f"{V}/settings/screening", headers=auth(t)).json()["minScore"] == 0.5
    body = {"minScore": 0.6, "maxSpread": 3, "pass2Model": "yolo26n-pose.tflite"}
    assert client.put(f"{V}/settings/screening", json=body, headers=auth(t)).status_code == 403
    assert client.put(f"{V}/settings/screening", json=body, headers=auth(a)).status_code == 200
    assert client.get(f"{V}/settings/screening", headers=auth(t)).json()["maxSpread"] == 3
    # A delivery uploaded without its own thresholds takes the current ones.
    bid = bowler(client, t)
    b = delivery_body(bid)
    del b["minScore"], b["maxSpread"]
    assert client.put(f"{V}/deliveries/{new_id()}", json=b, headers=auth(t)).json()["minScore"] == 0.6


def test_disable_takes_effect_at_once(client, admin, coach):
    me = client.get(f"{V}/auth/me", headers=auth(coach["accessToken"])).json()
    client.patch(f"{V}/users/{me['id']}", json={"status": "disabled"}, headers=auth(admin["accessToken"]))
    assert client.get(f"{V}/bowlers", headers=auth(coach["accessToken"])).status_code == 401
    assert client.post(f"{V}/auth/refresh", json={"refreshToken": coach["refreshToken"]}).status_code == 401
    r = client.post(f"{V}/auth/login", json={"email": "coach@example.com", "password": "coach-pass-123"})
    assert r.status_code == 403


def test_admin_cannot_lock_self_out(client, admin):
    me = client.get(f"{V}/auth/me", headers=auth(admin["accessToken"])).json()
    assert client.patch(f"{V}/users/{me['id']}", json={"status": "disabled"}, headers=auth(admin["accessToken"])).status_code == 400


def test_admin_creates_coach_and_resets_password(client, admin):
    a = admin["accessToken"]
    r = client.post(f"{V}/users", json={"email": "made@example.com", "name": "Made"}, headers=auth(a))
    pw = r.json()["temporaryPassword"]
    r = client.post(f"{V}/auth/login", json={"email": "made@example.com", "password": pw})
    assert r.status_code == 200 and r.json()["user"]["mustChangePassword"]
    tok = r.json()["accessToken"]
    assert client.post(f"{V}/auth/password", json={"currentPassword": pw, "newPassword": "brand-new-pass"}, headers=auth(tok)).status_code == 204
    assert client.get(f"{V}/auth/me", headers=auth(tok)).json()["mustChangePassword"] is False
    users = client.get(f"{V}/users", headers=auth(a)).json()
    uid = next(u["id"] for u in users if u["email"] == "made@example.com")
    pw2 = client.post(f"{V}/users/{uid}/reset-password", headers=auth(a)).json()["temporaryPassword"]
    assert client.post(f"{V}/auth/login", json={"email": "made@example.com", "password": "brand-new-pass"}).status_code == 401
    assert client.post(f"{V}/auth/login", json={"email": "made@example.com", "password": pw2}).status_code == 200


def test_delete_bowler_removes_deliveries_and_frames(client, coach, tmp_path):
    t = coach["accessToken"]
    bid, did = bowler(client, t), new_id()
    client.put(f"{V}/deliveries/{did}", json=delivery_body(bid), headers=auth(t))
    client.put(f"{V}/deliveries/{did}/frames", content=_zip({"00000.jpg": JPEG}), headers=auth(t))
    assert (tmp_path / "media" / "deliveries" / did).is_dir()
    assert client.delete(f"{V}/bowlers/{bid}", headers=auth(t)).status_code == 204
    assert client.get(f"{V}/deliveries", headers=auth(t)).json() == []
    assert not (tmp_path / "media" / "deliveries" / did).exists()


def test_audit_log(client, admin, coach):
    log = client.get(f"{V}/admin/audit", headers=auth(admin["accessToken"])).json()
    assert {"user.register", "user.update", "user.login"} <= {e["action"] for e in log}


def test_old_uploads_rejudged_with_current_settings(client, admin, coach):
    """Revamp Decision 7: an unreviewed delivery is judged with today's thresholds, not the ones it was uploaded with."""
    t, a = coach["accessToken"], admin["accessToken"]
    bid, did = bowler(client, t), new_id()
    s = client.get(f"{V}/settings/screening", headers=auth(a)).json()
    assert s["maxSpread"] == 4  # the default from the 26 held-out clips
    client.put(f"{V}/settings/screening", json=s | {"maxSpread": 2}, headers=auth(a))
    client.put(f"{V}/deliveries/{did}", json=delivery_body(bid, ahSpread=4, brSpread=3, maxSpread=2), headers=auth(t))
    assert [d["id"] for d in client.get(f"{V}/deliveries?review=flagged", headers=auth(a)).json()] == [did]
    assert client.put(f"{V}/settings/screening", json=s | {"maxSpread": 5}, headers=auth(a)).status_code == 200
    assert client.get(f"{V}/deliveries?review=flagged", headers=auth(a)).json() == []
    d = client.get(f"{V}/deliveries/{did}", headers=auth(t)).json()
    assert d["needsCheck"] is False and d["maxSpread"] == 2  # the stored value stays for the audit trail
    assert client.get(f"{V}/admin/overview", headers=auth(a)).json()["toReview"] == 0


def _measurement(ah=272, br=277, value=4.9, verdict="clear"):
    return {"deliveryId": "x", "method": "2d", "algorithm": "elbow-2d-2", "ah": ah, "br": br, "value": value,
            "bandLo": 3.1, "bandHi": 6.0, "verdict": verdict, "poseModel": "yolo26x-pose_int8w.tflite", "thetaBr": 170.0}


def test_measurement_and_provenance_are_stored(client, admin, coach):
    """FR-M4-05, FR-M13-03: the phone's extension, verdict and model hashes reach the server and the overview."""
    t, a = coach["accessToken"], admin["accessToken"]
    bid, did = bowler(client, t), new_id()
    body = delivery_body(bid, measurement=_measurement(), fps=240, fpsAssumed=False, captureFps=240, policyVersion=3,
                         models={"yolo26x-pose_int8w.tflite": "ab" * 32}, appVersion="1.13.0")
    r = client.put(f"{V}/deliveries/{did}", json=body, headers=auth(t))
    assert r.status_code == 200, r.text
    d = client.get(f"{V}/deliveries/{did}", headers=auth(t)).json()
    assert d["measurement"]["value"] == 4.9 and d["measurement"]["thetaBr"] == 170.0
    assert d["policyVersion"] == 3 and d["fps"] == 240 and d["appVersion"] == "1.13.0"
    # a correction carries the new measurement
    r = client.patch(f"{V}/deliveries/{did}/correction",
                     json={"correctedBr": 278, "measurement": _measurement(br=278, value=16.2, verdict="lookCloser")}, headers=auth(t))
    assert r.json()["measurement"]["verdict"] == "lookCloser"
    ov = client.get(f"{V}/admin/overview", headers=auth(a)).json()
    assert {v["label"]: v["count"] for v in ov["verdicts"]}["Look closer"] == 1
    # an admin review carries the measurement at the confirmed frames; one at other frames is ignored
    ah = d["ah"]
    r = client.post(f"{V}/deliveries/{did}/review", headers=auth(a),
                    json={"ah": ah, "br": 279, "bin": "clean", "measurement": _measurement(ah=ah, br=279, value=17.0, verdict="lookCloser")})
    assert r.status_code == 200, r.text
    assert r.json()["measurement"]["value"] == 17.0
    r = client.post(f"{V}/deliveries/{did}/review", headers=auth(a),
                    json={"ah": ah, "br": 280, "bin": "clean", "measurement": _measurement(ah=ah, br=1, value=1.0)})
    assert r.json()["measurement"]["value"] == 17.0
    # an older phone's upload, without the new fields, still works
    assert client.put(f"{V}/deliveries/{new_id()}", json=delivery_body(bid), headers=auth(t)).status_code == 200


def test_attempts_are_logged_without_frames(client, admin, coach):
    """FR-M5-04 / TC-20: rejected runs reach the server with their reason code."""
    t, a = coach["accessToken"], admin["accessToken"]
    bid, aid = bowler(client, t), new_id()
    body = {"bowlerId": bid, "createdAt": 1763300000000, "code": "not_slow_motion", "stage": "Finding the delivery",
            "message": "This clip doesn't look like 240 fps slow motion.", "policyVersion": 1, "appVersion": "1.13.0"}
    assert client.put(f"{V}/attempts/{aid}", json=body, headers=auth(t)).status_code == 200
    assert client.put(f"{V}/attempts/{aid}", json=body, headers=auth(t)).status_code == 200  # retry is safe
    assert client.put(f"{V}/attempts/{new_id()}", json=body | {"bowlerId": "not-mine"}, headers=auth(t)).json()["bowlerId"] is None
    assert client.get(f"{V}/attempts", headers=auth(t)).status_code == 403
    rows = client.get(f"{V}/attempts", headers=auth(a)).json()
    assert len(rows) == 2 and rows[0]["code"] == "not_slow_motion"
    ov = client.get(f"{V}/admin/overview", headers=auth(a)).json()
    assert ov["attempts"] == 2 and ov["attemptReasons"][0] == {"label": "not_slow_motion", "count": 2}


def test_policy_versions_count_up(client, admin):
    a = admin["accessToken"]
    s = client.get(f"{V}/settings/screening", headers=auth(a)).json()
    assert s["version"] == 0 and s["minArmConf"] == 0.4 and s["visualOnly"] is False
    r1 = client.put(f"{V}/settings/screening", json=s | {"minArmConf": 0.6}, headers=auth(a)).json()
    r2 = client.put(f"{V}/settings/screening", json=r1 | {"visualOnly": True}, headers=auth(a)).json()
    assert (r1["version"], r2["version"]) == (1, 2) and r2["minArmConf"] == 0.6 and r2["visualOnly"] is True


def test_consent_record_research_export_and_frame_retention(client, admin, coach):
    """FR-M10-02/05/08, TC-23: the consent record round-trips, only research-consented bowlers enter the
    labels export, and old frames are deleted while keypoints and the measurement stay."""
    t, a = coach["accessToken"], admin["accessToken"]
    bid = new_id()
    r = client.put(f"{V}/bowlers/{bid}", headers=auth(t), json={
        "alias": "Junior", "under18": True, "consent": True, "consentBy": "guardian", "guardianName": "Parent",
        "childAgrees": True, "consentResearch": False})
    assert r.status_code == 200 and r.json()["consentBy"] == "guardian" and r.json()["guardianName"] == "Parent"
    assert r.json()["consentAt"] is not None and r.json()["childAgrees"] is True
    research = bowler(client, t, alias="Adult")
    ids = {}
    for b in (bid, research):
        did = new_id()
        assert client.put(f"{V}/deliveries/{did}", json=delivery_body(b, deliveryType="Bouncer", measurement=_measurement()),
                          headers=auth(t)).status_code == 200
        assert client.put(f"{V}/deliveries/{did}/frames", content=_zip({"00000.jpg": JPEG}), headers=auth(t)).status_code == 200
        client.post(f"{V}/deliveries/{did}/review", json={"ah": 272, "br": 277, "bin": "clean"}, headers=auth(a))
        ids[b] = did
    csv = client.get(f"{V}/admin/labels.csv", headers=auth(a)).text
    assert ids[research] in csv and ids[bid] not in csv
    d = client.get(f"{V}/deliveries/{ids[bid]}", headers=auth(t)).json()
    assert d["deliveryType"] == "Bouncer" and d["framesUploaded"] == 1 and not d["framesDeleted"]
    # recorded in 2025 (createdAt), so a 30-day retention deletes the frames on save
    s = client.get(f"{V}/settings/screening", headers=auth(a)).json() | {"frameDays": 30}
    assert client.put(f"{V}/settings/screening", json=s, headers=auth(a)).status_code == 200
    d = client.get(f"{V}/deliveries/{ids[bid]}", headers=auth(t)).json()
    assert d["framesDeleted"] and d["framesUploaded"] == 0 and len(d["keypoints"]) > 0 and d["measurement"]["value"] == 4.9
    assert client.get(f"{V}/deliveries/{ids[bid]}/frames/00000.jpg", headers=auth(t)).status_code == 404
    assert client.post(f"{V}/admin/purge-frames", headers=auth(a)).json() == {"deleted": 0, "days": 30}
