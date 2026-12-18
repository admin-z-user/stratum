"""SQLite/MySQL persistence and dialect-native atomic session upsert."""
from __future__ import annotations

import os
from datetime import datetime, timezone
from typing import Any

from sqlalchemy import BigInteger, DateTime, Index, Integer, String, Text, UniqueConstraint, case, create_engine, inspect, select
from sqlalchemy.dialects.mysql import MEDIUMTEXT, insert as mysql_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column, sessionmaker

DATABASE_URL = os.environ.get("DATABASE_URL", "sqlite:///./data/dev.db")
connect_args = {"check_same_thread": False} if DATABASE_URL.startswith("sqlite") else {}
engine = create_engine(DATABASE_URL, connect_args=connect_args, pool_pre_ping=True, pool_recycle=1800, future=True)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


ID_TYPE = String(64).with_variant(String(64, collation="utf8mb4_bin"), "mysql")


class ClearMarker(Base):
    __tablename__ = "session_clears"

    user_id: Mapped[str] = mapped_column(ID_TYPE, primary_key=True)
    before: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)


class SessionRow(Base):
    __tablename__ = "sessions"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[str] = mapped_column(ID_TYPE, nullable=False, default="local")
    client_uid: Mapped[str] = mapped_column(ID_TYPE, nullable=False)
    ts: Mapped[int] = mapped_column(BigInteger, nullable=False)
    deepest: Mapped[int] = mapped_column(Integer, default=0)
    cut_name: Mapped[str] = mapped_column(String(64), default="")
    asked: Mapped[int] = mapped_column(Integer, default=0)
    tree_version: Mapped[str] = mapped_column(String(32), default="v1")
    payload: Mapped[str] = mapped_column(Text().with_variant(MEDIUMTEXT, "mysql"), nullable=False)
    audio_key: Mapped[str] = mapped_column(String(256), default="")
    audio_delete_key: Mapped[str] = mapped_column(String(256), default="")
    audio_bytes: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc).replace(tzinfo=None))

    __table_args__ = (
        UniqueConstraint("user_id", "client_uid", name="uq_user_client"),
        Index("ix_user_ts", "user_id", "ts"),
    )


def init_db() -> None:
    if DATABASE_URL.startswith("sqlite"):
        os.makedirs("./data", exist_ok=True)
    Base.metadata.create_all(engine)
    with engine.begin() as conn:
        columns = {col["name"]: col["type"] for col in inspect(conn).get_columns("sessions")}
        if "audio_delete_key" not in columns:
            conn.exec_driver_sql("ALTER TABLE sessions ADD COLUMN audio_delete_key VARCHAR(256) NOT NULL DEFAULT ''")
        if engine.dialect.name == "mysql":
            for name in ("user_id", "client_uid"):
                if not (columns[name].collation or "").endswith(("_bin", "_cs")):
                    raise RuntimeError(f"migrate sessions.{name} to a case-sensitive collation before startup")


def lock_clear_marker(db: Session, user_id: str) -> ClearMarker:
    """Serialize bounded clears and delayed uploads for a single owner."""
    if engine.dialect.name == "mysql":
        stmt = mysql_insert(ClearMarker).values(user_id=user_id, before=0)
        db.execute(stmt.on_duplicate_key_update(user_id=user_id))
    else:
        stmt = sqlite_insert(ClearMarker).values(user_id=user_id, before=0)
        db.execute(stmt.on_conflict_do_nothing())
    return db.execute(select(ClearMarker).where(ClearMarker.user_id == user_id).with_for_update()).scalar_one()


def upsert_session(db: Session, user_id: str, client_uid: str, tree_version: str, fields: dict[str, Any]) -> SessionRow:
    """One statement avoids the select-then-insert race on concurrent retries.

    audio_key/audio_bytes are intentionally not included: uploading a session
    must not detach an already uploaded recording.
    """
    values = {"user_id": user_id, "client_uid": client_uid, "tree_version": tree_version, **fields}
    update = {key: fields[key] for key in ("ts", "deepest", "cut_name", "asked", "payload")}
    update["tree_version"] = tree_version
    if engine.dialect.name == "sqlite":
        statement = sqlite_insert(SessionRow).values(**values)
        statement = statement.on_conflict_do_update(
            index_elements=["user_id", "client_uid"], set_=update, where=SessionRow.ts > 0
        )
    elif engine.dialect.name == "mysql":
        statement = mysql_insert(SessionRow).values(**values)
        statement = statement.on_duplicate_key_update(**{
            key: case((SessionRow.ts > 0, value), else_=getattr(SessionRow, key))
            for key, value in update.items()
        })
    else:
        raise RuntimeError(f"unsupported database dialect: {engine.dialect.name}")
    db.execute(statement)
    db.commit()
    row = db.scalar(select(SessionRow).where(SessionRow.user_id == user_id, SessionRow.client_uid == client_uid))
    if row is None:  # defensive: a committed upsert must be readable
        raise RuntimeError("session upsert did not produce a row")
    return row
