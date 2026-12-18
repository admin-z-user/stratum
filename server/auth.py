"""Fail-closed authentication and legacy development identity handling."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import time
from dataclasses import dataclass
from typing import Any

from fastapi import Depends, HTTPException, Request

from schemas import DEVELOPMENT, valid_id

JWT_SECRET = os.environ.get("JWT_SECRET", "")
JWT_ISSUER = os.environ.get("JWT_ISSUER", "stratum")
JWT_AUDIENCE = os.environ.get("JWT_AUDIENCE", "stratum-client")
JWT_LEEWAY = int(os.environ.get("JWT_LEEWAY", "30"))
API_TOKEN = os.environ.get("API_TOKEN", "")
LOCAL_USER_ID = os.environ.get("LOCAL_USER_ID", "local")

if not DEVELOPMENT:
    if not JWT_SECRET or len(JWT_SECRET.encode("utf-8")) < 32:
        raise RuntimeError("production requires JWT_SECRET with at least 32 UTF-8 bytes")
else:
    # Explicit ENV=development is required before this fallback is ever used.
    JWT_SECRET = JWT_SECRET or "stratum-development-secret-not-for-production"


@dataclass(frozen=True)
class Principal:
    user_id: str
    auth_type: str


def _b64url_decode(value: str) -> bytes:
    if not value or any(c not in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_" for c in value):
        raise ValueError("invalid base64url")
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


def _json_segment(value: str) -> dict[str, Any]:
    data = json.loads(_b64url_decode(value).decode("utf-8"))
    if not isinstance(data, dict):
        raise ValueError("JWT segment is not an object")
    return data


def decode_user_jwt(token: str) -> str:
    """Validate a compact HS256 user token without a third-party JWT package."""
    try:
        parts = token.split(".")
        if len(parts) != 3:
            raise ValueError("not a compact JWS")
        header = _json_segment(parts[0])
        payload = _json_segment(parts[1])
        signature = _b64url_decode(parts[2])
        # Crit is rejected rather than silently ignoring an unknown extension.
        if header.get("alg") != "HS256" or header.get("typ", "JWT") != "JWT" or "crit" in header:
            raise ValueError("unexpected JWT header")
        signed = (parts[0] + "." + parts[1]).encode("ascii")
        expected = hmac.new(JWT_SECRET.encode("utf-8"), signed, hashlib.sha256).digest()
        if not hmac.compare_digest(signature, expected):
            raise ValueError("bad signature")

        now = time.time()
        exp = payload.get("exp")
        if isinstance(exp, bool) or not isinstance(exp, (int, float)) or now >= exp + JWT_LEEWAY:
            raise ValueError("missing or expired exp")
        if payload.get("iss") != JWT_ISSUER:
            raise ValueError("bad issuer")
        audience = payload.get("aud")
        if isinstance(audience, str):
            audience_ok = hmac.compare_digest(audience, JWT_AUDIENCE)
        elif isinstance(audience, list) and all(isinstance(item, str) for item in audience):
            audience_ok = any(hmac.compare_digest(item, JWT_AUDIENCE) for item in audience)
        else:
            audience_ok = False
        if not audience_ok:
            raise ValueError("bad audience")
        subject = payload.get("sub")
        return valid_id(subject, name="JWT sub")
    except (ValueError, TypeError, UnicodeError, json.JSONDecodeError) as exc:
        raise HTTPException(status_code=401, detail="invalid or expired user token") from exc


def _unauthorized(detail: str = "authentication required") -> HTTPException:
    return HTTPException(status_code=401, detail=detail, headers={"WWW-Authenticate": "Bearer"})


def authenticate(request: Request) -> Principal:
    # If configured, this service credential is additional, never a user identity.
    if API_TOKEN and not secrets.compare_digest(request.headers.get("x-api-token", ""), API_TOKEN):
        raise _unauthorized("invalid service credential")

    authorization = request.headers.get("authorization", "")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() == "bearer" and token.strip():
        return Principal(decode_user_jwt(token.strip()), "jwt")

    if not DEVELOPMENT:
        raise _unauthorized("a user Bearer JWT is required")

    # Development-only compatibility with the existing HarmonyOS client.
    # In production no query/body value can select a user, even on a token failure.
    user_id = request.query_params.get("user_id", LOCAL_USER_ID)
    # JSON compatibility is handled by identity_from_body after size limiting.
    try:
        return Principal(valid_id(user_id, name="user_id"), "development")
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


async def identity_from_body(request: Request, principal: Principal = Depends(authenticate)) -> Principal:
    """Use legacy JSON user_id only for explicit local development."""
    if not DEVELOPMENT or principal.auth_type == "jwt":
        return principal
    if request.method in {"POST", "PATCH"} and request.headers.get("content-type", "").split(";", 1)[0].strip().lower() == "application/json":
        try:
            body = await request.json()
        except (ValueError, json.JSONDecodeError):
            return principal
        if isinstance(body, dict):
            try:
                return Principal(valid_id(body.get("user_id", principal.user_id), name="user_id"), "development")
            except ValueError as exc:
                raise HTTPException(status_code=422, detail=str(exc)) from exc
    return principal
