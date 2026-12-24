"""The HTTP server of the local tools."""

import http.server
import socketserver


class LocalServer(http.server.ThreadingHTTPServer):
    """Serves this machine alone, on a free port of 127.0.0.1."""

    def __init__(self, handler) -> None:
        super().__init__(("127.0.0.1", 0), handler)

    def server_bind(self) -> None:
        # HTTPServer also looks up the name of the address, and can wait half a minute for it.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


def history_path(path, headers, page, exists):
    """Only document navigations may fall back to the entry, never missing assets."""
    import re
    base = re.search(rb"""(?i)<base\s[^>]*href\s*=\s*["'](/[^"']*)["']""", page)
    if base:
        prefix = base[1].decode().rstrip("/") + "/"
        if path.startswith(prefix):
            path = "/" + path[len(prefix):]
    if not exists(path) and headers.get("Sec-Fetch-Dest", "document") == "document" and (
        "text/html" in headers.get("Accept", "") and not path.startswith("/js/")
        and not re.search(r"\.(wasm|m?js|css|woff2?|ttf|otf)$", path, re.I)
    ):
        return "/index.html"
    return path


class SiteHandler(http.server.SimpleHTTPRequestHandler):
    def send_head(self):
        from pathlib import Path
        root = Path(self.directory)
        if (root / "js/history.mjs").is_file():
            self.path = history_path(self.path.partition("?")[0], self.headers,
                                     (root / "index.html").read_bytes(),
                                     lambda name: Path(self.translate_path(name)).exists())
        return super().send_head()

    def end_headers(self):
        # A framed page that comes back to the app's own origin could lift its sandbox (docs/web-page.md).
        self.send_header("Content-Security-Policy", "frame-ancestors 'none'")
        super().end_headers()
