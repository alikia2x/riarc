"""Deterministic localhost pages used by the native Chromium SDK contract run."""

from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import base64
import struct
import zlib


START_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><meta name="theme-color" content="#123456"><link rel=icon href=/favicon.png><title>Riarc Contract Start</title></head>
<body><h1 id=page>start</h1><a id=next href=/next>next</a>
<button id=popup onclick=\"window.open('/popup','riarc-contract-popup','width=360,height=240')\">popup</button>
<script>window.riarcContract = { page: 'start', callbackValue: 'js-callback-ok' };</script>
</body></html>"""

NEXT_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><link rel=icon href=/favicon.png><title>Riarc Contract Next</title></head>
<body style="background-color:#202428"><h1 id=page>next</h1><a href=/start>start</a><div style="height:1600px"></div></body></html>"""

POPUP_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><link rel=icon href=/favicon.png><title>Riarc Fixture Popup</title></head>
<body><h1 id=page>popup</h1></body></html>"""

AUTH_OK_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc Auth OK</title></head>
<body><h1 id=page>auth-ok</h1></body></html>"""

BEFOREUNLOAD_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc BeforeUnload</title></head>
<body><h1 id=page>beforeunload</h1>
<script>
window.addEventListener('beforeunload', function(e) {
  e.preventDefault();
  e.returnValue = '';
});
</script></body></html>"""

SAVE_PAGE_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc Save Page</title></head>
<body><h1 id=page>save-page-marker</h1><p>Saved cleanly by Wave 2A.</p></body></html>"""

WAVE2A_MEDIA_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc Wave 2A Media</title></head>
<body style="margin:0;padding:0;">
<img id=img src="/favicon.png" width="128" height="128" style="display:block;position:absolute;left:0;top:0;">
<a id=lnk href="/favicon.png" style="display:block;position:absolute;left:140px;top:0;width:120px;height:60px;background:#ccc;">download</a>
<iframe id=sub src="/popup" style="position:absolute;left:280px;top:0;width:120px;height:120px;border:0;"></iframe>
<textarea id=txt spellcheck="true" style="position:absolute;left:0;top:140px;width:240px;height:60px;">teh</textarea>
</body></html>"""

LOGIN_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc Wave 2B Login</title></head>
<body>
<form id=login-form method="post" action="/login-submit">
  <input id=username type="text" name="username" autocomplete="username">
  <input id=password type="password" name="password" autocomplete="current-password">
  <button id=submit type="submit">Log in</button>
</form>
</body></html>"""

LOGIN_DONE_HTML = b"""<!doctype html>
<html><head><meta charset=utf-8><title>RiArc Wave 2B Login Done</title></head>
<body><h1 id=page>login-done</h1></body></html>"""


def _favicon_png() -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data)))

    pixels = (b"\x00" + bytes((66, 172, 118, 255)) * 32) * 32
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


FAVICON_PNG = _favicon_png()


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self) -> None:  # noqa: N802 - BaseHTTPRequestHandler API
        route = self.path.split("?", 1)[0]
        if route in {"/auth", "/auth-cancel"}:
            expected = "Basic " + base64.b64encode(b"riarc:wave2a").decode("ascii")
            auth_header = self.headers.get("Authorization", "")
            if route == "/auth" and auth_header == expected:
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(AUTH_OK_HTML)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(AUTH_OK_HTML)
                return
            body = b"auth required"
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="RiArc Smoke"')
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return
        pages = {
            "/": (START_HTML, "text/html; charset=utf-8"),
            "/start": (START_HTML, "text/html; charset=utf-8"),
            "/next": (NEXT_HTML, "text/html; charset=utf-8"),
            "/popup": (POPUP_HTML, "text/html; charset=utf-8"),
            "/beforeunload": (BEFOREUNLOAD_HTML, "text/html; charset=utf-8"),
            "/save-page": (SAVE_PAGE_HTML, "text/html; charset=utf-8"),
            "/wave2a-media": (WAVE2A_MEDIA_HTML, "text/html; charset=utf-8"),
            "/login": (LOGIN_HTML, "text/html; charset=utf-8"),
            "/login-done": (LOGIN_DONE_HTML, "text/html; charset=utf-8"),
            "/favicon.ico": (FAVICON_PNG, "image/png"),
            "/favicon.png": (FAVICON_PNG, "image/png"),
        }
        body, content_type = pages.get(route, (b"not found", "text/plain"))
        self.send_response(200 if content_type != "text/plain" else 404)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:  # noqa: N802 - BaseHTTPRequestHandler API
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length > 0:
            self.rfile.read(length)
        route = self.path.split("?", 1)[0]
        if route == "/login-submit":
            self.send_response(303)
            self.send_header("Location", "/login-done")
            self.send_header("Content-Length", "0")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return
        body = b"not found"
        self.send_response(404)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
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
