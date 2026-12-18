from __future__ import annotations

from conftest import Server, session_payload


WAV = b"RIFF" + b"\x18\x00\x00\x00" + b"WAVEfmt contract-test-audio"


def create_session(server: Server, client_uid: str = "session-0001") -> None:
    response = server.client.post(
        "/api/sessions",
        headers=server.auth("alice"),
        json=session_payload(client_uid=client_uid),
    )
    assert response.status_code == 200, response.text


def test_audio_upload_download_delete_round_trip(server: Server) -> None:
    create_session(server)

    uploaded = server.client.put(
        "/api/audio/session-0001",
        headers={**server.auth("alice"), "Content-Type": "audio/wav"},
        content=WAV,
    )
    assert uploaded.status_code == 200, uploaded.text
    body = uploaded.json()
    assert body["ok"] is True
    assert body["bytes"] == len(WAV)
    assert body["audio_key"]
    assert ".." not in body["audio_key"].replace("...", "")
    assert not body["audio_key"].startswith(("/", "\\"))

    downloaded = server.client.get(
        "/api/audio/session-0001", headers=server.auth("alice")
    )
    assert downloaded.status_code == 200
    assert downloaded.content == WAV
    assert downloaded.headers["content-type"].startswith("audio/wav")

    deleted = server.client.delete(
        "/api/audio/session-0001", headers=server.auth("alice")
    )
    assert deleted.status_code == 200, deleted.text
    assert server.client.get(
        "/api/audio/session-0001", headers=server.auth("alice")
    ).status_code == 404
    repeated = server.client.delete(
        "/api/audio/session-0001", headers=server.auth("alice")
    )
    assert repeated.status_code == 200
    assert repeated.json()["deleted"] is False
    # Audio deletion must leave the measurement itself available.
    assert server.client.get(
        "/api/sessions/session-0001", headers=server.auth("alice")
    ).status_code == 200


def test_upload_requires_an_existing_session(server: Server) -> None:
    response = server.client.put(
        "/api/audio/does-not-exist", headers=server.auth("alice"), content=WAV
    )
    assert response.status_code == 404, response.text
    assert server.client.get(
        "/api/audio/does-not-exist", headers=server.auth("alice")
    ).status_code == 404


def test_audio_over_configured_limit_returns_413_and_is_not_saved(server: Server) -> None:
    create_session(server)
    response = server.client.put(
        "/api/audio/session-0001",
        headers=server.auth("alice"),
        content=b"x" * 65,  # Fixture sets MAX_AUDIO_BYTES=64.
    )
    assert response.status_code == 413, response.text
    assert server.client.get(
        "/api/audio/session-0001", headers=server.auth("alice")
    ).status_code == 404


def test_audio_exactly_at_limit_is_accepted(server: Server) -> None:
    create_session(server)
    content = b"x" * 64
    response = server.client.put(
        "/api/audio/session-0001", headers=server.auth("alice"), content=content
    )
    assert response.status_code == 200, response.text
    assert server.client.get(
        "/api/audio/session-0001", headers=server.auth("alice")
    ).content == content
