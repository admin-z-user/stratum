"""Shared validation and optional .env loading for the STRATUM backend."""
from __future__ import annotations

import os
import re
from pathlib import Path

# Loading .env is optional: an absent python-dotenv must not break production.
try:
    from dotenv import load_dotenv
except ImportError:  # pragma: no cover - depends on local installation
    load_dotenv = None

if load_dotenv is not None:
    load_dotenv(Path(__file__).with_name(".env"), override=False)

ENV = os.environ.get("ENV", "production").strip().lower()
if ENV not in {"production", "development"}:
    raise RuntimeError("ENV must be exactly 'production' or 'development'")
DEVELOPMENT = ENV == "development"

# IDs are deliberately a small, ASCII-only subset. They are used in object keys.
ID_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$")


def valid_id(value: object, *, name: str = "id") -> str:
    if not isinstance(value, str) or ID_PATTERN.fullmatch(value) is None:
        raise ValueError(
            f"{name} must be 1-64 ASCII letters, digits, '.', '_', ':' or '-', "
            "and start with a letter or digit"
        )
    return value


def env_int(name: str, default: int, *, minimum: int, maximum: int) -> int:
    try:
        value = int(os.environ.get(name, str(default)))
    except ValueError as exc:
        raise RuntimeError(f"{name} must be an integer") from exc
    if not minimum <= value <= maximum:
        raise RuntimeError(f"{name} must be between {minimum} and {maximum}")
    return value


MAX_REQUEST_BYTES = env_int("MAX_REQUEST_BYTES", 17 * 1024 * 1024, minimum=1024, maximum=64 * 1024 * 1024)
MAX_RECORD_BYTES = env_int("MAX_RECORD_BYTES", 256 * 1024, minimum=1024, maximum=MAX_REQUEST_BYTES)
MAX_AUDIO_BYTES = env_int("MAX_AUDIO_BYTES", 16 * 1024 * 1024, minimum=1, maximum=MAX_REQUEST_BYTES)
AUDIO_UPLOAD_CONCURRENCY = env_int("AUDIO_UPLOAD_CONCURRENCY", 2, minimum=1, maximum=32)
