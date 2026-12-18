from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

import pytest

from conftest import SERVER_DIR, TEST_SECRET, Server, session_payload


def test_production_without_jwt_secret_fails_closed(tmp_path: Path) -> None:
    env = os.environ.copy()
    for name in ("JWT_SECRET", "API_TOKEN", "ENV"):
        env.pop(name, None)
    env["ENV"] = "production"
    env["PYTHONPATH"] = str(SERVER_DIR)
    env["DATABASE_URL"] = f"sqlite:///{(tmp_path / 'unused.sqlite3').as_posix()}"

    result = subprocess.run(
        [sys.executable, "-c", "import app"],
        cwd=tmp_path,
        env=env,
        capture_output=True,
        text=True,
        timeout=20,
        check=False,
    )

    assert result.returncode != 0, "production must not import with authentication disabled"
    assert "JWT_SECRET" in result.stderr or "RuntimeError" in result.stderr


def test_short_production_jwt_secret_fails_closed(load_server) -> None:
    with pytest.raises(RuntimeError, match="JWT_SECRET"):
        load_server(env="production", JWT_SECRET="too-short")


def test_missing_env_defaults_to_production(load_server) -> None:
    server = load_server(env=None, API_TOKEN="service-token")
    response = server.client.get(
        "/api/sessions?user_id=legacy-user", headers={"X-API-Token": "service-token"}
    )
    assert response.status_code == 401


@pytest.mark.parametrize("env", ["", "prod", "staging"])
def test_invalid_env_fails_closed(load_server, env: str) -> None:
    with pytest.raises(RuntimeError, match="ENV"):
        load_server(env=env, API_TOKEN="service-token")


def test_development_legacy_identity_requires_configured_service_token(load_server) -> None:
    server = load_server(env="development", API_TOKEN="development-token")

    assert server.client.get("/api/sessions?user_id=legacy-user").status_code == 401
    assert server.client.get(
        "/api/sessions?user_id=legacy-user", headers={"X-API-Token": "wrong"}
    ).status_code == 401
    response = server.client.get(
        "/api/sessions?user_id=legacy-user", headers={"X-API-Token": "development-token"}
    )
    assert response.status_code == 200
    assert response.json()["user_id"] == "legacy-user"


def test_valid_hs256_token_authenticates_subject(server: Server) -> None:
    response = server.client.post(
        "/api/sessions", headers=server.auth("alice"), json=session_payload()
    )
    assert response.status_code == 200, response.text

    response = server.client.get("/api/sessions", headers=server.auth("alice"))
    assert response.status_code == 200
    assert response.json()["user_id"] == "alice"
    assert response.json()["count"] == 1


@pytest.mark.parametrize("expires_in", [-3600, -60])
def test_expired_token_is_rejected(server: Server, expires_in: int) -> None:
    response = server.client.get("/api/sessions", headers=server.auth(expires_in=expires_in))
    assert response.status_code == 401


def test_wrong_signature_is_rejected(server: Server) -> None:
    response = server.client.get(
        "/api/sessions", headers=server.auth(secret="attacker-controlled-secret")
    )
    assert response.status_code == 401


@pytest.mark.parametrize(
    "claims",
    [
        {"sub": ""},
        {"sub": None},
        {"sub": 12345},
    ],
)
def test_missing_or_invalid_subject_is_rejected(server: Server, claims: dict) -> None:
    response = server.client.get("/api/sessions", headers=server.auth(**claims))
    assert response.status_code == 401


def test_token_without_subject_is_rejected(server: Server) -> None:
    token = server.token()
    # Reuse the public token helper's claims and remove only the identity.
    import base64
    import json

    payload_segment = token.split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(payload_segment + "=" * (-len(payload_segment) % 4)))
    claims.pop("sub")
    # The helper is also the encoder; an arbitrary placeholder subject is
    # removed after encoding would invalidate the signature, so build directly.
    import hashlib
    import hmac

    def encode(part: dict) -> str:
        return base64.urlsafe_b64encode(
            json.dumps(part, separators=(",", ":")).encode()
        ).rstrip(b"=").decode()

    signing_input = encode({"alg": "HS256", "typ": "JWT"}) + "." + encode(claims)
    signature = base64.urlsafe_b64encode(
        hmac.new(TEST_SECRET.encode(), signing_input.encode(), hashlib.sha256).digest()
    ).rstrip(b"=").decode()
    token_without_sub = signing_input + "." + signature
    response = server.client.get(
        "/api/sessions", headers={"Authorization": f"Bearer {token_without_sub}"}
    )
    assert response.status_code == 401


def test_production_requires_user_jwt_even_with_service_token(load_server) -> None:
    server = load_server(env="production", API_TOKEN="service-token")
    assert server.client.get("/api/sessions").status_code == 401
    response = server.client.get(
        "/api/sessions?user_id=attacker-choice", headers={"X-API-Token": "service-token"}
    )
    assert response.status_code == 401
