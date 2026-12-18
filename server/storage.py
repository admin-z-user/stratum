"""OBS/local audio storage with validated keys and contained filesystem paths."""
from __future__ import annotations

import os
import re
import tempfile
import uuid
from pathlib import Path

from schemas import DEVELOPMENT, env_int, valid_id

LOCAL_DIR = Path(os.environ.get("LOCAL_STORAGE_DIR", "./data/audio"))
OBS_AK = os.environ.get("OBS_ACCESS_KEY", "")
OBS_SK = os.environ.get("OBS_SECRET_KEY", "")
OBS_BUCKET = os.environ.get("OBS_BUCKET", "")
OBS_ENDPOINT = os.environ.get("OBS_ENDPOINT", "")
USE_OBS = all([OBS_AK, OBS_SK, OBS_BUCKET, OBS_ENDPOINT])
if any([OBS_AK, OBS_SK, OBS_BUCKET, OBS_ENDPOINT]) and not USE_OBS:
    raise RuntimeError("OBS_ACCESS_KEY, OBS_SECRET_KEY, OBS_BUCKET and OBS_ENDPOINT must be configured together")
if USE_OBS and not DEVELOPMENT and not OBS_ENDPOINT.lower().startswith("https://"):
    raise RuntimeError("production OBS_ENDPOINT must explicitly use https://")

_LOCAL_KEY = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}__[A-Za-z0-9][A-Za-z0-9._:-]{0,63}\.wav$")
_OBS_KEY = re.compile(r"^rec/([A-Za-z0-9][A-Za-z0-9._:-]{0,63})/([A-Za-z0-9][A-Za-z0-9._:-]{0,96})\.wav$")
MAX_DOWNLOAD_BYTES = env_int("MAX_DOWNLOAD_BYTES", 16 * 1024 * 1024, minimum=1, maximum=64 * 1024 * 1024)
_client = None


def _obs():
    global _client
    if _client is None:
        from obs import ObsClient  # type: ignore

        _client = ObsClient(access_key_id=OBS_AK, secret_access_key=OBS_SK, server=OBS_ENDPOINT, timeout=30)
    return _client


def _key(user_id: str, client_uid: str) -> str:
    return f"rec/{valid_id(user_id, name='user_id')}/{valid_id(client_uid, name='client_uid')}-{uuid.uuid4().hex}.wav"


def _local_name(user_id: str, client_uid: str) -> str:
    # Windows forbids colons in local filenames. Keep validated IDs in the database.
    valid_id(user_id, name="user_id")
    valid_id(client_uid, name="client_uid")
    return f"audio__{uuid.uuid4().hex}.wav"


def _root() -> Path:
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    root = LOCAL_DIR.resolve(strict=True)
    if not root.is_dir():
        raise RuntimeError("LOCAL_STORAGE_DIR is not a directory")
    return root


def _resolve_local(key: str, *, must_exist: bool = True) -> Path:
    if not isinstance(key, str) or _LOCAL_KEY.fullmatch(key) is None:
        raise RuntimeError("invalid local audio key")
    root = _root()
    candidate = root / key
    # Resolving both the target and its parent rejects final and ancestor symlinks.
    target = candidate.resolve(strict=must_exist)
    if target.parent != root or (must_exist and not target.is_file()):
        raise RuntimeError("audio path escapes storage root")
    if candidate.is_symlink():
        raise RuntimeError("audio symlinks are not accepted")
    return target


def put_file(user_id: str, client_uid: str, src_path: str) -> tuple[str, str]:
    """Store a temporary WAV at a unique object key."""
    if USE_OBS:
        key = _key(user_id, client_uid)
        resp = _obs().putFile(OBS_BUCKET, key, src_path, headers={"Content-Type": "audio/wav"})
        if resp.status >= 300:
            raise RuntimeError(f"OBS upload failed {resp.status}")
        return key, "obs"

    key = _local_name(user_id, client_uid)
    target = _resolve_local(key, must_exist=False)
    # A temporary file in the same directory makes replacement atomic.
    fd, temp_name = tempfile.mkstemp(prefix=".upload-", suffix=".wav", dir=target.parent)
    try:
        with os.fdopen(fd, "wb") as dst, open(src_path, "rb") as src:
            while chunk := src.read(1024 * 1024):
                dst.write(chunk)
            dst.flush()
            os.fsync(dst.fileno())
        if target.is_symlink():
            raise RuntimeError("audio symlinks are not accepted")
        os.replace(temp_name, target)
    finally:
        if os.path.exists(temp_name):
            os.unlink(temp_name)
    return key, "local"


def _read_limited(path: Path) -> bytes:
    with path.open("rb") as stream:
        data = stream.read(MAX_DOWNLOAD_BYTES + 1)
    if len(data) > MAX_DOWNLOAD_BYTES:
        raise RuntimeError("audio object exceeds download limit")
    return data


def get(key: str) -> bytes:
    if key.startswith("rec/"):
        if _OBS_KEY.fullmatch(key) is None or not USE_OBS:
            raise RuntimeError("invalid OBS key or OBS is not configured")
        resp = _obs().getObject(OBS_BUCKET, key, loadStreamInMemory=False)
        if resp.status >= 300:
            raise RuntimeError(f"OBS download failed {resp.status}")
        stream = getattr(resp.body, "response", None)
        if stream is not None and hasattr(stream, "read"):
            data = stream.read(MAX_DOWNLOAD_BYTES + 1)
        else:
            body = resp.body
            data = body.read(MAX_DOWNLOAD_BYTES + 1) if hasattr(body, "read") else bytes(body)
        if len(data) > MAX_DOWNLOAD_BYTES:
            raise RuntimeError("OBS object exceeds download limit")
        return data
    return _read_limited(_resolve_local(key))


def delete(key: str) -> bool:
    """Idempotently delete an object; False means it was already absent."""
    if not key:
        return False
    if key.startswith("rec/"):
        if _OBS_KEY.fullmatch(key) is None or not USE_OBS:
            raise RuntimeError("invalid OBS key or OBS is not configured")
        resp = _obs().deleteObject(OBS_BUCKET, key)
        if resp.status >= 300 and resp.status != 404:
            raise RuntimeError(f"OBS delete failed {resp.status}")
        return resp.status != 404
    path = _resolve_local(key, must_exist=False)
    try:
        path.unlink()
        return True
    except FileNotFoundError:
        return False


def check_ready() -> None:
    if USE_OBS:
        # Bucket access is checked lazily by real operations; validate local config
        # without causing a billable OBS request on every health probe.
        if not OBS_BUCKET or not OBS_ENDPOINT:
            raise RuntimeError("OBS is not ready")
    else:
        _root()


def backend_name() -> str:
    return "obs" if USE_OBS else "local"
