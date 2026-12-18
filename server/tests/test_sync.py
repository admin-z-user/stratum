import pytest

from conftest import record, session_payload


@pytest.mark.parametrize("length", [31, 32, 36, 64])
def test_full_id_audio_lifecycle(server, length):
    uid = "x" * length
    client, headers = server.client, server.auth()
    assert client.post("/api/sessions", headers=headers, json=session_payload(uid)).status_code == 200
    url = f"/api/audio/{uid}"
    assert client.put(url, headers=headers, content=b"wav").status_code == 200
    assert client.get(url, headers=headers).content == b"wav"
    assert client.delete(url, headers=headers).status_code == 200
    store = server.app.storage
    assert store._OBS_KEY.fullmatch(store._key("alice", uid))


def test_zero_timestamp_is_reserved(server):
    response = server.client.post("/api/sessions", headers=server.auth(),
                                  json=session_payload(record=record(ts=0)))
    assert response.status_code == 422


def test_clear_preserves_later_sessions_and_blocks_stale_upload(server):
    c, h = server.client, server.auth()
    first = session_payload("old", record=record(ts=100))
    later = session_payload("later", record=record(ts=101))
    for payload in [first, later]:
        assert c.post("/api/sessions", headers=h, json=payload).status_code == 200
    result = c.delete("/api/sessions?confirm=true&before=100", headers=h).json()
    assert result["deleted"] == 1
    assert result["audio_deleted"] == 0
    assert c.post("/api/sessions", headers=h, json=first).status_code == 410
    assert c.get("/api/sessions/later", headers=h).status_code == 200
    assert c.get("/api/sessions", headers=h).json()["count"] == 1


def test_single_delete_rejects_old_copy_only_for_same_owner(server):
    c, h = server.client, server.auth()
    data = session_payload("original")
    assert c.post("/api/sessions", headers=h, json=data).status_code == 200
    assert c.delete("/api/sessions/original", headers=h).status_code == 200
    assert c.post("/api/sessions", headers=h, json=data).status_code == 410
    assert c.post("/api/sessions", headers=server.auth("bob"), json=data).status_code == 200


def test_replacement_cleanup_survives_object_failure(server, monkeypatch):
    c, h = server.client, server.auth()
    storage = server.app.storage
    c.post("/api/sessions", headers=h, json=session_payload("one"))
    url = "/api/audio/one"
    assert c.put(url, headers=h, content=b"old").status_code == 200
    with monkeypatch.context() as scope:
        def fail(key):
            raise OSError("storage offline")
        scope.setattr(storage, "delete", fail)
        assert c.put(url, headers=h, content=b"new").status_code == 200
        assert c.get(url, headers=h).content == b"new"
    assert c.delete("/api/sessions?confirm=true", headers=h).status_code == 200
    assert not list(storage.LOCAL_DIR.glob("*.wav"))


def test_delete_during_upload_cannot_publish_audio(server, monkeypatch):
    c, h = server.client, server.auth()
    module = server.app
    c.post("/api/sessions", headers=h, json=session_payload("race"))
    original = module.storage.put_file

    def interleave(*args):
        result = original(*args)
        with module.SessionLocal() as db:
            row = module._row_for(db, "alice", "race")
            module._mark_session_deleted(row)
            db.commit()
        return result

    monkeypatch.setattr(module.storage, "put_file", interleave)
    assert c.put("/api/audio/race", headers=h, content=b"audio").status_code in (409, 410)
    assert c.get("/api/audio/race", headers=h).status_code in (404, 410)
    assert not list(module.storage.LOCAL_DIR.glob("*.wav"))


def test_known_rows_report_only_current_users_ids(server):
    c, h = server.client, server.auth()
    for uid, ts in [("older", 1), ("newer", 2), ("gone", 3)]:
        c.post("/api/sessions", headers=h, json=session_payload(uid, record=record(ts)))
    c.delete("/api/sessions/gone", headers=h)
    path = "/api/sessions?known=older,gone&limit=1"
    data = c.get(path, headers=h).json()
    assert data["deleted"] == ["gone"]
    assert data["present"] == ["older"]
    assert data["items"][0]["client_uid"] == "newer"
    other = c.get(path, headers=server.auth("bob")).json()
    assert other["present"] == other["deleted"] == []


def test_delete_before_first_upload_does_not_revive(server):
    c, h = server.client, server.auth()
    assert c.delete("/api/sessions/queued", headers=h).status_code == 200
    assert c.post("/api/sessions", headers=h, json=session_payload("queued")).status_code == 410


def test_clear_before_delayed_upload_is_monotonic(server):
    c, h = server.client, server.auth()
    for ts in (500, 300):
        assert c.delete(f"/api/sessions?confirm=true&before={ts}", headers=h).status_code == 200
    data = session_payload("delayed", record=record(400))
    assert c.post("/api/sessions", headers=h, json=data).status_code == 410
    assert c.post("/api/sessions", headers=server.auth("bob"), json=data).status_code == 200


def test_dev_clear_is_scoped_to_device(load_server):
    c = load_server(env="development").client
    for owner in ["local", "device-a"]:
        assert c.post("/api/sessions", json=session_payload("same", owner)).status_code == 200
    assert c.delete("/api/sessions?confirm=true&user_id=device-a").json()["deleted"] == 1
    assert c.get("/api/sessions?user_id=device-a").json()["count"] == 0
    assert c.get("/api/sessions").json()["count"] == 1
