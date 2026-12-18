"""Isolated server fixtures.

The application reads configuration while importing, so every app test gets a
fresh module graph, database, and storage directory.  Nothing here contacts a
real database, object store, model endpoint, or other external service.
"""
from __future__ import annotations

import importlib
import base64
import hashlib
import hmac
import json
import os
import sys
import socket
from collections.abc import Callable, Iterator
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import ModuleType

import pytest
from fastapi.testclient import TestClient


SERVER_DIR = Path(__file__).resolve().parents[1]
TEST_SECRET = "unit-test-secret-with-at-least-32-bytes"


class Server:
    def __init__(self, app_module: ModuleType, client: TestClient, issuer: str, audience: str):
        self.app = app_module
        self.client = client
        self.issuer = issuer
        self.audience = audience

    def token(
        self,
        sub: str = "alice",
        *,
        secret: str = TEST_SECRET,
        expires_in: int = 3600,
        **claims: object,
    ) -> str:
        now = datetime.now(timezone.utc)
        payload: dict[str, object] = {
            "sub": sub,
            "iat": int(now.timestamp()),
            "exp": int((now + timedelta(seconds=expires_in)).timestamp()),
        }
        payload["iss"] = self.issuer
        payload["aud"] = self.audience
        payload.update(claims)
        header = {"alg": "HS256", "typ": "JWT"}
        segments = [
            base64.urlsafe_b64encode(
                json.dumps(part, separators=(",", ":")).encode()
            ).rstrip(b"=").decode()
            for part in (header, payload)
        ]
        signed = ".".join(segments).encode("ascii")
        signature = base64.urlsafe_b64encode(
            hmac.new(secret.encode(), signed, hashlib.sha256).digest()
        ).rstrip(b"=").decode()
        return signed.decode() + "." + signature

    def auth(self, sub: str = "alice", **claims: object) -> dict[str, str]:
        return {"Authorization": f"Bearer {self.token(sub, **claims)}"}


@pytest.fixture
def load_server(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> Iterator[Callable[..., Server]]:
    loaded: list[str] = []
    servers: list[Server] = []

    def load(*, env: str | None = "development", **overrides: str | None) -> Server:
        for name in ("app", "auth", "schemas", "db", "storage"):
            if name in sys.modules:
                monkeypatch.delitem(sys.modules, name)
            loaded.append(name)

        database = tmp_path / f"{env}-{len(loaded)}.sqlite3"
        audio = tmp_path / f"audio-{len(loaded)}"
        settings: dict[str, str | None] = {
            "ENV": env,
            "JWT_SECRET": TEST_SECRET,
            "JWT_ISSUER": "stratum-tests",
            "JWT_AUDIENCE": "stratum-client",
            "API_TOKEN": None,
            "DATABASE_URL": f"sqlite:///{database.as_posix()}",
            "LOCAL_STORAGE_DIR": str(audio),
            "OBS_ACCESS_KEY": None,
            "OBS_SECRET_KEY": None,
            "OBS_BUCKET": None,
            "OBS_ENDPOINT": None,
            "MAAS_API_KEY": "server-only-key",
            "MAAS_BASE_URL": "https://upstream.invalid/v2",
            "MAX_AUDIO_BYTES": "64",
            "HTTP_PROXY": None,
            "HTTPS_PROXY": None,
            "ALL_PROXY": None,
            "http_proxy": None,
            "https_proxy": None,
            "all_proxy": None,
            "NO_PROXY": "127.0.0.1,localhost",
            "no_proxy": "127.0.0.1,localhost",
        }
        settings.update(overrides)
        if env == "development":
            settings["MAAS_BASE_URL"] = "http://127.0.0.1:1/v2"
        if env == "development" and overrides.get("JWT_SECRET", TEST_SECRET) is None:
            settings["JWT_ISSUER"] = None
            settings["JWT_AUDIENCE"] = None
        for key, value in settings.items():
            if value is None:
                monkeypatch.delenv(key, raising=False)
            else:
                monkeypatch.setenv(key, value)

        # Production import validates upstream DNS. Return a fixed public IP so
        # loading configuration never performs real DNS or network activity.
        if env != "development":
            monkeypatch.setattr(
                socket,
                "getaddrinfo",
                lambda *args, **kwargs: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("8.8.8.8", 443))],
            )
        monkeypatch.syspath_prepend(str(SERVER_DIR))
        app_module = importlib.import_module("app")
        client = TestClient(app_module.app, follow_redirects=False)
        client.__enter__()
        result = Server(
            app_module,
            client,
            str(settings["JWT_ISSUER"] or "stratum"),
            str(settings["JWT_AUDIENCE"] or "stratum-client"),
        )
        servers.append(result)
        return result

    yield load

    # TestClient owns startup/shutdown and all requests are synchronous.
    for result in reversed(servers):
        result.client.close()


@pytest.fixture
def server(load_server: Callable[..., Server]) -> Server:
    return load_server(env="production")


def record(ts: int = 1_700_000_000_000, **changes: object) -> dict[str, object]:
    value: dict[str, object] = {
        "ts": ts,
        "deepest": 3,
        "cutName": "contract-test",
        "asked": 7,
        "levels": [1, 2],
        "frags": [],
        "weak": [],
    }
    value.update(changes)
    return value


def session_payload(
    client_uid: str = "session-0001", user_id: str = "ignored-by-production", **changes: object
) -> dict[str, object]:
    value: dict[str, object] = {
        "client_uid": client_uid,
        "user_id": user_id,
        "tree_version": "v-test",
        "record": record(),
    }
    value.update(changes)
    return value
