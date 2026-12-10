import pytest
from fastapi.testclient import TestClient

from app import main

client = TestClient(main.app)


def _boom():
    raise RuntimeError("db down")


def test_health_ok(monkeypatch):
    monkeypatch.delenv("FAIL_HEALTH", raising=False)
    monkeypatch.setenv("APP_VERSION", "t1")
    monkeypatch.setattr(main, "check_db", lambda: None)
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok", "version": "t1"}


def test_health_db_down(monkeypatch):
    monkeypatch.delenv("FAIL_HEALTH", raising=False)
    monkeypatch.setattr(main, "check_db", _boom)
    r = client.get("/health")
    assert r.status_code == 503
    assert r.json()["status"] == "db_unavailable"


def test_health_forced_failure(monkeypatch):
    monkeypatch.setenv("FAIL_HEALTH", "true")
    monkeypatch.setattr(main, "check_db", lambda: None)
    assert client.get("/health").status_code == 500


def test_items(monkeypatch):
    monkeypatch.setattr(main, "fetch_items", lambda: [{"id": 1, "name": "a"}])
    r = client.get("/items")
    assert r.status_code == 200
    assert r.json() == [{"id": 1, "name": "a"}]


def test_root_greeting():
    r = client.get("/")
    assert r.status_code == 200
    assert r.json()["message"] == "Hello from v2"
