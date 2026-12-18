from __future__ import annotations

from pathlib import Path

import pytest

from conftest import Server, session_payload


def test_query_and_body_cannot_override_jwt_identity(server: Server) -> None:
    response = server.client.post(
        "/api/sessions?user_id=bob",
        headers=server.auth("alice"),
        json=session_payload(user_id="bob"),
    )
    assert response.status_code == 200, response.text

    alice = server.client.get(
        "/api/sessions?user_id=bob", headers=server.auth("alice")
    )
    bob = server.client.get(
        "/api/sessions?user_id=alice", headers=server.auth("bob")
    )
    assert alice.status_code == bob.status_code == 200
    assert alice.json()["user_id"] == "alice"
    assert alice.json()["count"] == 1
    assert bob.json()["count"] == 0

    assert server.client.get(
        "/api/sessions/session-0001?user_id=alice", headers=server.auth("bob")
    ).status_code == 404
    assert server.client.get(
        "/api/sessions/session-0001?user_id=bob", headers=server.auth("alice")
    ).status_code == 200


def test_cross_user_cannot_delete_session_or_audio(server: Server) -> None:
    assert server.client.post(
        "/api/sessions", headers=server.auth("alice"), json=session_payload()
    ).status_code == 200
    wav = b"RIFF" + b"private-alice-audio" + b"WAVE"
    assert server.client.put(
        "/api/audio/session-0001", headers=server.auth("alice"), content=wav
    ).status_code == 200

    assert server.client.get(
        "/api/audio/session-0001", headers=server.auth("bob")
    ).status_code == 404
    assert server.client.delete(
        "/api/audio/session-0001", headers=server.auth("bob")
    ).status_code == 404
    # Deletion may be idempotent, but it must not delete another user's row.
    assert server.client.delete(
        "/api/sessions/session-0001", headers=server.auth("bob")
    ).status_code in (200, 404)

    assert server.client.get(
        "/api/sessions/session-0001", headers=server.auth("alice")
    ).status_code == 200
    downloaded = server.client.get(
        "/api/audio/session-0001", headers=server.auth("alice")
    )
    assert downloaded.status_code == 200
    assert downloaded.content == wav


def test_same_client_uid_is_scoped_per_user(server: Server) -> None:
    for user, cut_name in (("alice", "alice-record"), ("bob", "bob-record")):
        payload = session_payload()
        payload["record"] = dict(payload["record"], cutName=cut_name)
        response = server.client.post(
            "/api/sessions", headers=server.auth(user), json=payload
        )
        assert response.status_code == 200

    for user, cut_name in (("alice", "alice-record"), ("bob", "bob-record")):
        response = server.client.get(
            "/api/sessions/session-0001", headers=server.auth(user)
        )
        assert response.status_code == 200
        assert response.json()["record"]["cutName"] == cut_name


@pytest.mark.parametrize(
    "client_uid",
    [
        "..%2F..%2Foutside",
        "..%5C..%5Coutside",
        "%2Ftmp%2Foutside",
        "valid..%2F..%2Foutside",
    ],
)
def test_path_traversal_client_uid_is_rejected_before_storage(
    server: Server, monkeypatch: pytest.MonkeyPatch, client_uid: str
) -> None:
    import storage

    calls: list[tuple[str, str, str]] = []

    def forbidden_put(user_id: str, uid: str, source: str) -> tuple[str, str]:
        calls.append((user_id, uid, source))
        return "unexpected.wav", "local"

    monkeypatch.setattr(storage, "put_file", forbidden_put)
    response = server.client.put(
        f"/api/audio/{client_uid}", headers=server.auth("alice"), content=b"RIFF-data-WAVE"
    )
    assert response.status_code in (400, 404, 422), response.text
    assert calls == []


@pytest.mark.parametrize("identity", ["../../outside", "..\\..\\outside", "/tmp/outside"])
def test_path_traversal_legacy_user_id_is_rejected(
    load_server, identity: str
) -> None:
    server = load_server(env="development", API_TOKEN="dev-token")
    auth = {"X-API-Token": "dev-token"}

    response = server.client.post(
        "/api/sessions", headers=auth, json=session_payload(user_id=identity)
    )
    assert response.status_code in (400, 422), response.text

    created = server.client.post(
        "/api/sessions", headers=auth, json=session_payload(client_uid="known-session")
    )
    assert created.status_code == 200, created.text
    response = server.client.put(
        "/api/audio/known-session",
        params={"user_id": identity},
        headers=auth,
        content=b"RIFF-data-WAVE",
    )
    assert response.status_code in (400, 404, 422), response.text
