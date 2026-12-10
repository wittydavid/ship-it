import os
import threading

import psycopg
from fastapi import FastAPI
from fastapi.responses import JSONResponse

app = FastAPI()
_init_lock = threading.Lock()
_initialized = False


def _connect():
    return psycopg.connect(
        host=os.environ.get("DB_HOST", "localhost"),
        port=int(os.environ.get("DB_PORT", "5432")),
        dbname=os.environ.get("DB_NAME", "app"),
        user=os.environ.get("DB_USER", "app"),
        password=os.environ["DB_PASSWORD"],
        connect_timeout=2,
    )


def _init_schema(conn):
    """Idempotent schema + seed, run once after the first successful connection."""
    global _initialized
    with _init_lock:
        if _initialized:
            return
        conn.execute(
            "CREATE TABLE IF NOT EXISTS items "
            "(id serial primary key, name text not null)"
        )
        if conn.execute("SELECT count(*) FROM items").fetchone()[0] == 0:
            conn.execute(
                "INSERT INTO items (name) VALUES ('alpha'), ('bravo'), ('charlie')"
            )
        conn.commit()
        _initialized = True


def check_db() -> None:
    """Raise if the database is unreachable."""
    with _connect() as conn:
        conn.execute("SELECT 1")
        _init_schema(conn)


def fetch_items() -> list[dict]:
    with _connect() as conn:
        _init_schema(conn)
        rows = conn.execute("SELECT id, name FROM items ORDER BY id").fetchall()
    return [{"id": r[0], "name": r[1]} for r in rows]


@app.get("/health")
def health():
    version = os.environ.get("APP_VERSION", "dev")
    if os.environ.get("FAIL_HEALTH", "").lower() == "true":
        return JSONResponse({"status": "forced_failure", "version": version}, 500)
    try:
        check_db()
    except Exception:
        return JSONResponse({"status": "db_unavailable", "version": version}, 503)
    return {"status": "ok", "version": version}


@app.get("/items")
def items():
    try:
        return fetch_items()
    except Exception:
        return JSONResponse({"status": "db_unavailable"}, 503)


@app.get("/")
def root():
    return {"service": "ship-it", "message": "Hello from v2"}
