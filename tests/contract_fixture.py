"""Deterministic localhost pages used by the native Chromium SDK contract run."""

from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread


START_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>Riarc Contract Start</title></head>
<body><h1 id=page>start</h1><a id=next href=/next>next</a>
<button id=popup onclick=\"window.open('/popup','riarc-contract-popup','width=360,height=240')\">popup</button>
<script>window.riarcContract = { page: 'start', callbackValue: 'js-callback-ok' };</script>
</body></html>"""

NEXT_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>Riarc Contract Next</title></head>
<body><h1 id=page>next</h1><a href=/start>start</a></body></html>"""

POPUP_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>Riarc Fixture Popup</title></head>
<body><h1 id=page>popup</h1></body></html>"""


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self) -> None:  # noqa: N802 - BaseHTTPRequestHandler API
        pages = {
            "/": (START_HTML, "text/html; charset=utf-8"),
            "/start": (START_HTML, "text/html; charset=utf-8"),
            "/next": (NEXT_HTML, "text/html; charset=utf-8"),
            "/popup": (POPUP_HTML, "text/html; charset=utf-8"),
            "/favicon.ico": (b"", "image/x-icon"),
        }
        body, content_type = pages.get(self.path.split("?", 1)[0], (b"not found", "text/plain"))
        self.send_response(200 if content_type != "text/plain" else 404)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, _format: str, *_args: object) -> None:
        pass


class ContractFixture:
    """Context manager serving the fixture on an ephemeral loopback port."""

    def __init__(self) -> None:
        self._server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
        self._thread = Thread(target=self._server.serve_forever, daemon=True)

    @property
    def base_url(self) -> str:
        host, port = self._server.server_address
        return f"http://{host}:{port}"

    def __enter__(self) -> "ContractFixture":
        self._thread.start()
        return self

    def __exit__(self, *_exc: object) -> None:
        self._server.shutdown()
        self._server.server_close()
        self._thread.join(timeout=2)
