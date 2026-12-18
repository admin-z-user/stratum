from __future__ import annotations

import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Requests:
    def __init__(self) -> None:
        self.headers: list[dict[str, str]] = []


def test_cross_origin_redirect_is_not_followed_with_authorization(load_server) -> None:
    # Development explicitly permits loopback HTTP for a controlled local
    # upstream; the service credential behavior is the same redirect handler.
    server = load_server(env="development")
    destination = Requests()
    origin = Requests()

    class DestinationHandler(BaseHTTPRequestHandler):
        def do_POST(self):  # noqa: N802 - stdlib callback name
            destination.headers.append(dict(self.headers))
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"choices": []}')

        def log_message(self, *args):
            pass

    target = ThreadingHTTPServer(("127.0.0.1", 0), DestinationHandler)
    target_thread = threading.Thread(target=target.serve_forever, daemon=True)
    target_thread.start()

    class OriginHandler(BaseHTTPRequestHandler):
        def do_POST(self):  # noqa: N802 - stdlib callback name
            origin.headers.append(dict(self.headers))
            self.send_response(307)
            self.send_header(
                "Location",
                f"http://127.0.0.1:{target.server_port}/stolen-chat-request",
            )
            self.end_headers()

        def log_message(self, *args):
            pass

    source = ThreadingHTTPServer(("127.0.0.1", 0), OriginHandler)
    source_thread = threading.Thread(target=source.serve_forever, daemon=True)
    source_thread.start()
    try:
        server.app.MAAS_BASE_URL = f"http://127.0.0.1:{source.server_port}/v2"
        response = server.client.post(
            "/api/chat", headers=server.auth("alice"), json={"user": "redirect test"}
        )

        assert response.status_code == 502, response.text
        assert len(origin.headers) == 1
        assert origin.headers[0].get("Authorization") == "Bearer server-only-key"
        assert destination.headers == [], "cross-origin redirect must not receive service credentials"
    finally:
        source.shutdown()
        target.shutdown()
        source.server_close()
        target.server_close()
        source_thread.join(timeout=5)
        target_thread.join(timeout=5)
