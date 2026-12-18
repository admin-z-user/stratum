from __future__ import annotations

from conftest import Server


def test_health_reports_degraded_and_503_when_database_fails(
    server: Server, monkeypatch
) -> None:
    def broken_database():
        raise RuntimeError("simulated database outage")

    monkeypatch.setattr(server.app, "SessionLocal", broken_database)
    response = server.client.get("/health")

    assert response.status_code == 503
    body = response.json()
    assert body["status"] == "degraded"
    assert "version" in body
    assert "db" in body
    assert "storage" in body

