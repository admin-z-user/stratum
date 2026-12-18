from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor

from conftest import Server, record, session_payload


def test_concurrent_upserts_keep_one_row(server: Server) -> None:
    def push(revision: int):
        payload = session_payload(
            client_uid="same-client-uid",
            record=record(asked=revision, deepest=revision),
        )
        response = server.client.post(
            "/api/sessions", headers=server.auth("alice"), json=payload
        )
        return response.status_code, response.text

    with ThreadPoolExecutor(max_workers=8) as executor:
        results = list(executor.map(push, range(24)))

    assert all(status == 200 for status, _ in results), results
    response = server.client.get("/api/sessions", headers=server.auth("alice"))
    assert response.status_code == 200
    body = response.json()
    assert body["count"] == 1, body
    assert body["items"][0]["client_uid"] == "same-client-uid"
    assert body["items"][0]["record"]["asked"] in range(24)

