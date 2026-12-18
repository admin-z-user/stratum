"""STRATUM cloud backend: authenticated session archive and audio storage."""
from __future__ import annotations

import asyncio
import ipaddress
import json
import os
import socket
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from contextlib import asynccontextmanager
from typing import Annotated, Any

from fastapi import Depends, FastAPI, HTTPException, Path, Query, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, field_validator
from sqlalchemy import update
from starlette.concurrency import run_in_threadpool
from starlette.requests import ClientDisconnect
from sqlalchemy import func, select, text

import storage

# Test runners can preload an unrelated site-packages module named ``auth``.
# Force this application's sibling module without masking other import errors.
_external_auth = sys.modules.get("auth")
if _external_auth is not None:
    _auth_file = getattr(_external_auth, "__file__", "") or ""
    if os.path.normcase(os.path.abspath(_auth_file)) != os.path.normcase(os.path.abspath(os.path.join(os.path.dirname(__file__), "auth.py"))):
        del sys.modules["auth"]
import auth
from auth import API_TOKEN, JWT_AUDIENCE, JWT_ISSUER, Principal, authenticate, identity_from_body
from db import DATABASE_URL, ClearMarker, SessionLocal, SessionRow, init_db, lock_clear_marker, upsert_session
from schemas import (
    AUDIO_UPLOAD_CONCURRENCY,
    DEVELOPMENT,
    ENV,
    MAX_AUDIO_BYTES,
    MAX_RECORD_BYTES,
    MAX_REQUEST_BYTES,
    env_int,
    valid_id,
)

APP_VERSION = "0.3.0"
CORS_ORIGINS = [o.strip() for o in os.environ.get("CORS_ORIGINS", "http://localhost").split(",") if o.strip()]


def validated_client_uid(client_uid: str = Path(min_length=3, max_length=64)) -> str:
    try:
        return valid_id(client_uid, name="client_uid")
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


ClientUID = Annotated[str, Depends(validated_client_uid)]
Identity = Annotated[Principal, Depends(authenticate)]
BodyIdentity = Annotated[Principal, Depends(identity_from_body)]


class RecordIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    client_uid: str = Field(min_length=3, max_length=64)
    # Accepted only for ENV=development compatibility. Never an authority in production.
    user_id: str = Field(default="local", min_length=1, max_length=64)
    tree_version: str = Field(default="v1", pattern=r"^[A-Za-z0-9._-]{1,32}$")
    record: dict[str, Any]

    @field_validator("client_uid", "user_id")
    @classmethod
    def safe_id(cls, value: str, info) -> str:
        try:
            return valid_id(value, name=info.field_name)
        except ValueError as exc:
            raise ValueError(str(exc)) from exc

    @field_validator("record")
    @classmethod
    def validate_record(cls, record: dict[str, Any]) -> dict[str, Any]:
        ts = record.get("ts")
        if isinstance(ts, bool) or not isinstance(ts, int) or not 1 <= ts <= 9_999_999_999_999:
            raise ValueError("record.ts must be an integer between 1 and 9999999999999")
        for name in ("deepest", "asked"):
            value = record.get(name, 0)
            if isinstance(value, bool) or not isinstance(value, int) or not 0 <= value <= 100_000:
                raise ValueError(f"record.{name} must be an integer between 0 and 100000")
        cut_name = record.get("cutName", "")
        if not isinstance(cut_name, str) or len(cut_name) > 64:
            raise ValueError("record.cutName must be a string of at most 64 characters")
        try:
            encoded = json.dumps(record, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8")
        except (TypeError, ValueError) as exc:
            raise ValueError("record must contain finite JSON values") from exc
        if len(encoded) > MAX_RECORD_BYTES:
            raise ValueError(f"serialized record exceeds {MAX_RECORD_BYTES} bytes")
        return record


class ChatIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    system: str = Field(default="", max_length=8000)
    user: str = Field(min_length=1, max_length=20000)
    max_tokens: int = Field(default=1600, ge=64, le=8192)
    temperature: float = Field(default=0.0, ge=0.0, le=2.0)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    init_db()
    storage.check_ready()
    yield


app = FastAPI(title="STRATUM Cloud", version=APP_VERSION, lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS,
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["Content-Type", "X-API-Token", "Authorization"],
)


@app.middleware("http")
async def limit_requests(request: Request, call_next):
    # Audio has its own streaming limit after authentication and admission.
    if request.method == "PUT" and request.url.path.startswith("/api/audio/"):
        try:
            return await call_next(request)
        except ClientDisconnect:
            return Response(status_code=499)
    return await stream_body_limit(request, call_next)


async def stream_body_limit(request: Request, call_next):
    """Buffer once, enforce a hard byte limit, then replay the ASGI receive."""
    content_length = request.headers.get("content-length")
    if content_length:
        try:
            if int(content_length) < 0 or int(content_length) > MAX_REQUEST_BYTES:
                return JSONResponse(status_code=413, content={"detail": "request body too large"})
        except ValueError:
            return JSONResponse(status_code=400, content={"detail": "invalid Content-Length"})

    original_receive = request.receive
    chunks = []
    received = 0
    while True:
        message = await original_receive()
        if message["type"] == "http.disconnect":
            return Response(status_code=499)
        if message["type"] != "http.request":
            continue
        received += len(message.get("body", b""))
        if received > MAX_REQUEST_BYTES:
            return JSONResponse(status_code=413, content={"detail": "request body too large"})
        chunks.append(message.get("body", b""))
        if not message.get("more_body", False):
            break
    body = b"".join(chunks)
    request._body = body
    delivered = False

    async def replay_receive():
        nonlocal delivered
        if delivered:
            return {"type": "http.disconnect"}
        delivered = True
        return {"type": "http.request", "body": body, "more_body": False}

    request._receive = replay_receive
    return await call_next(request)


@app.get("/health")
def health(response: Response) -> dict[str, Any]:
    db_kind = "mysql" if DATABASE_URL.startswith("mysql") else "sqlite"
    try:
        with SessionLocal() as db:
            db.execute(text("SELECT 1"))
            n = db.scalar(select(func.count()).select_from(SessionRow).where(SessionRow.ts > 0)) or 0
        storage.check_ready()
    except Exception:
        response.status_code = 503
        return {"status": "degraded", "version": APP_VERSION, "db": db_kind, "storage": storage.backend_name(), "sessions": -1}
    return {"status": "ok", "version": APP_VERSION, "db": db_kind, "storage": storage.backend_name(), "sessions": n}


@app.post("/api/sessions")
def push_session(payload: RecordIn, principal: BodyIdentity) -> dict[str, Any]:
    rec = payload.record
    fields = {
        "ts": rec["ts"],
        "deepest": rec.get("deepest", 0),
        "cut_name": rec.get("cutName", ""),
        "asked": rec.get("asked", 0),
        "payload": json.dumps(rec, ensure_ascii=False, allow_nan=False, separators=(",", ":")),
    }
    with SessionLocal() as db:
        if rec["ts"] <= lock_clear_marker(db, principal.user_id).before:
            raise HTTPException(status_code=410, detail="session predates last clear")
        row = upsert_session(db, principal.user_id, payload.client_uid, payload.tree_version, fields)
        if row.ts == 0:
            raise HTTPException(status_code=410, detail="session was deleted")
        return {"ok": True, "client_uid": row.client_uid, "ts": row.ts}


def _row_for(db, user_id: str, client_uid: str) -> SessionRow | None:
    return db.scalar(select(SessionRow).where(SessionRow.user_id == user_id, SessionRow.client_uid == client_uid))


@app.get("/api/sessions")
def list_sessions(principal: Identity, limit: int = Query(default=50, ge=1, le=500),
                  known: str = Query(default="", max_length=1300)) -> dict[str, Any]:
    with SessionLocal() as db:
        rows = db.scalars(select(SessionRow).where(
            SessionRow.user_id == principal.user_id, SessionRow.ts > 0
        ).order_by(SessionRow.ts.desc(), SessionRow.id.desc()).limit(limit)).all()
        deleted, present = [], []
        marker = db.get(ClearMarker, principal.user_id)
        before = marker.before if marker else 0
        if known:
            statuses = db.execute(select(SessionRow.client_uid, SessionRow.ts).where(
                SessionRow.user_id == principal.user_id, SessionRow.client_uid.in_(known.split(",")),
            ))
            for uid, ts in statuses:
                (deleted if ts == 0 else present).append(uid)
    items = []
    for row in rows:
        try:
            rec = json.loads(row.payload)
        except (TypeError, ValueError):
            continue
        items.append({"client_uid": row.client_uid, "ts": row.ts, "tree_version": row.tree_version, "audio_key": row.audio_key, "record": rec})
    return {"ok": True, "user_id": principal.user_id, "count": len(items), "items": items,
            "deleted": deleted, "present": present, "cleared_before": before}


@app.get("/api/sessions/{client_uid}")
def get_session(client_uid: ClientUID, principal: Identity) -> dict[str, Any]:
    with SessionLocal() as db:
        row = _row_for(db, principal.user_id, client_uid)
        if row is None or row.ts == 0:
            raise HTTPException(status_code=404, detail="not found")
        return {"ok": True, "client_uid": client_uid, "record": json.loads(row.payload)}


def _lock_writes(db) -> None:
    # SQLite ignores SELECT FOR UPDATE. Reserve the writer before reading the row.
    if db.get_bind().dialect.name == "sqlite":
        db.execute(text("BEGIN IMMEDIATE"))


def _locked_row(db, user_id: str, client_uid: str) -> SessionRow | None:
    _lock_writes(db)
    return db.scalar(select(SessionRow).where(
        SessionRow.user_id == user_id, SessionRow.client_uid == client_uid
    ).with_for_update())


def _delete_referenced_audio(row: SessionRow) -> None:
    if row.audio_key:
        if row.audio_delete_key:
            raise HTTPException(status_code=503, detail="previous audio cleanup pending")
        row.audio_delete_key = row.audio_key
        row.audio_key = ""
        row.audio_bytes = 0


def _retry_pending_audio(user_id: str, client_uid: str | None = None) -> int:
    """Delete outside the DB lock. A concurrent replacement must keep its own pending key."""
    with SessionLocal() as db:
        query = select(SessionRow.id, SessionRow.audio_delete_key).where(
            SessionRow.user_id == user_id, SessionRow.audio_delete_key != ""
        )
        if client_uid is not None:
            query = query.where(SessionRow.client_uid == client_uid)
        pending = db.execute(query).all()
    if not pending:
        return 0
    count = 0
    failed = False
    for row_id, key in pending:
        try:
            count += int(storage.delete(key))
        except Exception:
            failed = True
            continue
        with SessionLocal() as db:
            db.execute(update(SessionRow).where(
                SessionRow.id == row_id, SessionRow.audio_delete_key == key
            ).values(audio_delete_key=""))
            db.commit()
    if failed:
        raise HTTPException(status_code=503, detail="audio cleanup incomplete; retry")
    return count


def _mark_session_deleted(row: SessionRow) -> None:
    _delete_referenced_audio(row)
    row.ts = 0
    row.payload = '{"deleted":true}'
    row.deepest = 0
    row.asked = 0
    row.cut_name = ""


# Keep empty tombstones so offline clients cannot recreate deleted sessions.
@app.delete("/api/sessions")
def clear_sessions(principal: Identity, confirm: bool = Query(default=False),
                   before: int | None = Query(default=None, gt=0, le=9_999_999_999_999)) -> dict[str, Any]:
    if not confirm:
        raise HTTPException(status_code=400, detail="confirm=true is required")
    deleted_audio = _retry_pending_audio(principal.user_id)
    with SessionLocal() as db:
        marker = lock_clear_marker(db, principal.user_id)
        if before is not None:
            marker.before = max(marker.before, before)
        query = select(SessionRow).where(SessionRow.user_id == principal.user_id, SessionRow.ts > 0)
        if before is not None:
            query = query.where(SessionRow.ts <= before)
        rows = db.scalars(query.with_for_update()).all()
        for row in rows:
            _mark_session_deleted(row)
        db.commit()
    deleted_audio += _retry_pending_audio(principal.user_id)
    return {"ok": True, "deleted": len(rows), "audio_deleted": deleted_audio, "audio_delete_failed": 0}


@app.delete("/api/sessions/{client_uid}")
def delete_session(client_uid: ClientUID, principal: Identity) -> dict[str, Any]:
    count = _retry_pending_audio(principal.user_id, client_uid)
    with SessionLocal() as db:
        row = _locked_row(db, principal.user_id, client_uid)
        if row is None:
            # A DELETE can arrive before an in-flight client's first POST.
            row = SessionRow(user_id=principal.user_id, client_uid=client_uid)
            _mark_session_deleted(row)
            db.add(row)
            db.commit()
            return {"ok": True, "deleted": False, "audio_deleted": bool(count)}
        if row.ts == 0:
            return {"ok": True, "deleted": False, "audio_deleted": bool(count)}
        _mark_session_deleted(row)
        db.commit()
    count += _retry_pending_audio(principal.user_id, client_uid)
    return {"ok": True, "deleted": True, "audio_deleted": bool(count)}


_audio_slots = asyncio.Semaphore(AUDIO_UPLOAD_CONCURRENCY)


def _audio_target(user_id: str, client_uid: str) -> str:
    _retry_pending_audio(user_id, client_uid)
    with SessionLocal() as db:
        row = _row_for(db, user_id, client_uid)
        if row is None:
            raise HTTPException(status_code=404, detail="session not found")
        if row.ts == 0:
            raise HTTPException(status_code=410, detail="session was deleted")
        return row.audio_key


def _publish_audio(user_id: str, client_uid: str, old_key: str, path: str, size: int) -> dict[str, Any]:
    key, mode = storage.put_file(user_id, client_uid, path)
    try:
        with SessionLocal() as db:
            row = _locked_row(db, user_id, client_uid)
            if row is None or row.ts == 0:
                raise HTTPException(status_code=410, detail="session was deleted")
            if row.audio_key != old_key or row.audio_delete_key:
                raise HTTPException(status_code=409, detail="audio changed during upload")
            row.audio_delete_key = old_key
            row.audio_key = key
            row.audio_bytes = size
            db.commit()
    except Exception:
        storage.delete(key)
        raise
    if old_key:
        try:
            _retry_pending_audio(user_id, client_uid)
        except HTTPException:
            # The old key is durable. Retry before the next replacement or deletion.
            pass
    return {"ok": True, "mode": mode, "audio_key": key, "bytes": size}


@app.put("/api/audio/{client_uid}")
async def upload_audio(request: Request, client_uid: ClientUID, principal: Identity) -> dict[str, Any]:
    length = request.headers.get("content-length")
    if length is not None:
        try:
            if not 0 <= int(length) <= MAX_AUDIO_BYTES:
                raise HTTPException(status_code=413, detail="audio too large")
        except ValueError as exc:
            raise HTTPException(status_code=400, detail="invalid Content-Length") from exc
    if _audio_slots.locked():
        raise HTTPException(status_code=429, detail="too many concurrent audio uploads", headers={"Retry-After": "1"})
    async with _audio_slots:
        old_key = await run_in_threadpool(_audio_target, principal.user_id, client_uid)
        total = 0
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "upload.wav")
            with open(path, "wb") as tmp:
                async for chunk in request.stream():
                    total += len(chunk)
                    if total > MAX_AUDIO_BYTES:
                        raise HTTPException(status_code=413, detail="audio too large")
                    if chunk:
                        await run_in_threadpool(tmp.write, chunk)
            if total == 0:
                raise HTTPException(status_code=400, detail="empty body")
            return await run_in_threadpool(_publish_audio, principal.user_id, client_uid, old_key, path, total)


@app.get("/api/audio/{client_uid}")
def download_audio(client_uid: ClientUID, principal: Identity) -> Response:
    with SessionLocal() as db:
        row = _row_for(db, principal.user_id, client_uid)
        if row is None or row.ts == 0 or (not row.audio_key and not row.audio_delete_key):
            raise HTTPException(status_code=404, detail="audio not found")
        if not row.audio_key:
            raise HTTPException(status_code=410, detail="audio deletion is pending cleanup")
        key = row.audio_key
    try:
        data = storage.get(key)
    except (FileNotFoundError, RuntimeError) as exc:
        raise HTTPException(status_code=404, detail="audio object not found") from exc
    return Response(content=data, media_type="audio/wav")


@app.delete("/api/audio/{client_uid}")
def delete_audio(client_uid: ClientUID, principal: Identity) -> dict[str, Any]:
    count = _retry_pending_audio(principal.user_id, client_uid)
    with SessionLocal() as db:
        row = _locked_row(db, principal.user_id, client_uid)
        if row is None or row.ts == 0:
            raise HTTPException(status_code=404, detail="session not found")
        if not row.audio_key:
            return {"ok": True, "deleted": bool(count)}
        _delete_referenced_audio(row)
        db.commit()
    count += _retry_pending_audio(principal.user_id, client_uid)
    return {"ok": True, "deleted": bool(count)}


# ---- MaaS proxy: fixed origin, no credential forwarding on redirects ----
MAAS_BASE_URL = os.environ.get("MAAS_BASE_URL", "https://api.modelarts-maas.com/v2").rstrip("/")
MAAS_MODEL = os.environ.get("MAAS_MODEL", "deepseek-v4.1-flash-1017")
MAAS_API_KEY = os.environ.get("MAAS_API_KEY", "")
MAAS_MAX_RESPONSE_BYTES = env_int("MAAS_MAX_RESPONSE_BYTES", 1024 * 1024, minimum=1024, maximum=8 * 1024 * 1024)


def _validate_maas_url(url: str) -> None:
    parsed = urllib.parse.urlsplit(url)
    host = parsed.hostname or ""
    local = host == "localhost" or host == "127.0.0.1" or host == "::1"
    if parsed.scheme != "https" and not (auth.DEVELOPMENT and parsed.scheme == "http" and local):
        raise RuntimeError("MAAS_BASE_URL requires HTTPS (HTTP localhost is development-only)")
    if parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise RuntimeError("MAAS_BASE_URL cannot contain credentials, query or fragment")
    if not DEVELOPMENT:
        try:
            addresses = socket.getaddrinfo(host, parsed.port or 443, type=socket.SOCK_STREAM)
            if any(ipaddress.ip_address(item[4][0]).is_private or ipaddress.ip_address(item[4][0]).is_loopback or ipaddress.ip_address(item[4][0]).is_link_local for item in addresses):
                raise RuntimeError("production MAAS_BASE_URL cannot target a private or local address")
        except socket.gaierror as exc:
            raise RuntimeError("MAAS_BASE_URL hostname cannot be resolved") from exc


_validate_maas_url(MAAS_BASE_URL)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_maas_opener = urllib.request.build_opener(_NoRedirect())


@app.post("/api/chat")
def chat(payload: ChatIn, principal: Identity) -> dict[str, Any]:
    if not MAAS_API_KEY:
        raise HTTPException(status_code=503, detail="upstream MAAS_API_KEY is not configured")
    body = json.dumps({
        "model": MAAS_MODEL,
        "temperature": payload.temperature,
        "max_tokens": payload.max_tokens,
        "stream": False,
        "messages": ([{"role": "system", "content": payload.system}] if payload.system else []) + [{"role": "user", "content": payload.user}],
    }, ensure_ascii=False).encode("utf-8")
    url = MAAS_BASE_URL + "/chat/completions"
    _validate_maas_url(url)
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json", "Authorization": "Bearer " + MAAS_API_KEY}, method="POST")
    try:
        with _maas_opener.open(req, timeout=45) as resp:
            data_bytes = resp.read(MAAS_MAX_RESPONSE_BYTES + 1)
            if len(data_bytes) > MAAS_MAX_RESPONSE_BYTES:
                raise HTTPException(status_code=502, detail="upstream response too large")
            data = json.loads(data_bytes.decode("utf-8"))
    except urllib.error.HTTPError as exc:
        # Includes all redirects: no cross-origin Authorization forwarding.
        if 300 <= exc.code < 400:
            raise HTTPException(status_code=502, detail="upstream redirects are not allowed") from exc
        raise HTTPException(status_code=502, detail=f"upstream HTTP {exc.code}") from exc
    except HTTPException:
        raise
    except (urllib.error.URLError, TimeoutError, UnicodeError, ValueError) as exc:
        raise HTTPException(status_code=502, detail="upstream unavailable or invalid") from exc
    try:
        content = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as exc:
        raise HTTPException(status_code=502, detail="invalid upstream response") from exc
    if not isinstance(content, str) or not content:
        raise HTTPException(status_code=502, detail="empty upstream content")
    return {"ok": True, "content": content}


if __name__ == "__main__":
    import uvicorn
    uvicorn.run("app:app", host="0.0.0.0", port=int(os.environ.get("PORT", "8080")), reload=DEVELOPMENT)
