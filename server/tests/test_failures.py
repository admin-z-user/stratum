from __future__ import annotations

import asyncio
from pathlib import Path

import pytest

from conftest import Server, session_payload


def test_disconnect_during_body_returns_without_polling_again(server: Server) -> None:
    """An early client disconnect must not spin forever in the body limiter."""
    messages = iter([
        {"type": "http.request", "body": b"partial", "more_body": True},
        {"type": "http.disconnect"},
    ])

    async def receive():
        return next(messages)

    scope = {
        "type": "http", "asgi": {"version": "3.0"}, "http_version": "1.1",
        "method": "PUT", "scheme": "http", "path": "/api/audio/test-disconnect",
        "raw_path": b"/api/audio/test-disconnect", "query_string": b"",
        "root_path": "", "headers": [(b"content-type", b"audio/wav")],
        "client": ("127.0.0.1", 1), "server": ("127.0.0.1", 80),
    }
    from starlette.requests import Request
    request = Request(scope, receive)
    result = asyncio.run(server.app.stream_body_limit(request, lambda _request: None))
    assert result.status_code == 499


def test_negative_content_length_is_rejected(server: Server) -> None:
    response = server.client.put(
        "/api/audio/test-negative-length", headers={**server.auth("alice"), "Content-Length": "-1"},
        content=b"",
    )
    assert response.status_code in (400, 413)


def test_failed_audio_replacement_preserves_old_object(server: Server, monkeypatch) -> None:
    client = server.client
    headers = server.auth("alice")
    assert client.post("/api/sessions", headers=headers, json=session_payload()).status_code == 200
    assert client.put("/api/audio/session-0001", headers=headers, content=b"OLD-AUDIO").status_code == 200
    old = client.get("/api/audio/session-0001", headers=headers)
    assert old.content == b"OLD-AUDIO"

    import db
    # Fail only the route's DB session commit; the old object must remain intact.
    from sqlalchemy.orm import Session
    monkeypatch.setattr(Session, "commit", lambda self: (_ for _ in ()).throw(RuntimeError("injected commit failure")))
    with pytest.raises(RuntimeError, match="injected commit failure"):
        client.put("/api/audio/session-0001", headers=headers, content=b"NEW-AUDIO-LONGER")
    monkeypatch.undo()
    restored = client.get("/api/audio/session-0001", headers=headers)
    assert restored.status_code == 200
    assert restored.content == b"OLD-AUDIO"


def test_failed_delete_commit_preserves_live_audio_reference(server: Server, monkeypatch) -> None:
    client = server.client
    headers = server.auth("alice")
    assert client.post("/api/sessions", headers=headers, json=session_payload()).status_code == 200
    assert client.put("/api/audio/session-0001", headers=headers, content=b"OLD-AUDIO").status_code == 200

    from sqlalchemy.orm import Session
    monkeypatch.setattr(Session, "commit", lambda self: (_ for _ in ()).throw(RuntimeError("injected commit failure")))
    with pytest.raises(RuntimeError, match="injected commit failure"):
        client.delete("/api/audio/session-0001", headers=headers)
    monkeypatch.undo()
    response = client.get("/api/audio/session-0001", headers=headers)
    assert response.status_code == 200
    assert response.content == b"OLD-AUDIO"


def test_failed_object_delete_remains_retryable(server: Server, monkeypatch) -> None:
    client = server.client
    headers = server.auth("alice")
    assert client.post("/api/sessions", headers=headers, json=session_payload()).status_code == 200
    assert client.put("/api/audio/session-0001", headers=headers, content=b"OLD-AUDIO").status_code == 200
    import storage
    monkeypatch.setattr(storage, "delete", lambda key: (_ for _ in ()).throw(RuntimeError("injected object failure")))
    assert client.delete("/api/audio/session-0001", headers=headers).status_code == 503
    monkeypatch.undo()
    assert client.delete("/api/audio/session-0001", headers=headers).status_code == 200
    assert client.get("/api/audio/session-0001", headers=headers).status_code == 404
