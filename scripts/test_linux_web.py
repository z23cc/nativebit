"""Exercise the real GTK view against a disposable loopback HTTPS origin."""
import http.server
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading
import time

import web_files


class Server(http.server.BaseHTTPRequestHandler):
    denied_hit = threading.Event()

    def log_message(self, format, *args):
        pass

    def do_POST(self):
        self.do_GET()

    def do_GET(self):
        if self.path.startswith("/h/"):
            web_files.note(self, self.path[3:])
            return
        if self.path == "/download-link":
            self.send_response(302)
            self.send_header("Location", "/d/hop?via")
            self.end_headers()
            return
        if self.path.startswith("/d/"):
            web_files.send(self, self.path[3:])
            return
        if self.path.startswith("/hop"):
            self.send_response(302)
            self.send_header("Location", "/hop2" if self.path == "/hop" else "/arrive")
            self.end_headers()
            return
        if self.path == "/empty":
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/slow":
            time.sleep(3)
        if self.path == "/forbidden":
            self.denied_hit.set()
        html = f"""<!doctype html><title>{self.path}</title>
            <style>body {{ background: #68b89c }}</style>
            <button>NativeBit WebKit</button><a href="/link">link</a>"""
        if self.path == "/static":
            html += "<script>document.title='script ran'</script>"
        if self.path == "/frame":
            html += '<iframe src="/inner"></iframe>'
        if self.path == "/inner":
            html += "<script>top.location='/forbidden'</script>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(html)))
        self.end_headers()
        try:
            self.wfile.write(html.encode())
        except OSError:
            pass


def check_headers(first, second):
    a, b = (f"127.0.0.1:{site.server_port}" for site in (first, second))
    fresh = f"{a} page secret Bearer t"
    hop = f"{a} hop secret Bearer t"
    docs = {}
    for key, log in web_files.seen.items():
        docs[key] = []
        for line in log:
            if line.split()[1] in ("page", "hop"):
                docs[key].append(line)
            else:
                assert line.endswith(" None None"), line
    for key in ("app", "script", "history"):
        rows = docs[key]
        assert rows[0] == fresh and len(rows) >= 2, rows
        assert all(row == f"{a} page None None" for row in rows[1:]), rows
    assert docs["same"] == [hop, fresh]
    assert docs["cross"] == [hop, f"{b} page None None"]
    assert docs["away"] == [hop, hop, f"{b} page None None"]
    assert docs["home"] == [hop, f"{b} hop None None", f"{a} page None None"]
    assert docs["forbidden"] == [hop]


def run(binary):
    def server():
        return http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)

    with tempfile.TemporaryDirectory() as tmp, server() as srv, server() as other:
        Server.denied_hit.clear()
        web_files.seen.clear()
        cert = Path(tmp) / "cert.pem"
        key = Path(tmp) / "key.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                        "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
                        "-days", "1", "-keyout", key, "-out", cert], check=True, stderr=subprocess.PIPE)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
        for site in (srv, other):
            site.socket = tls.wrap_socket(site.socket, server_side=True)
            threading.Thread(target=site.serve_forever, daemon=True).start()
        try:
            env = dict(os.environ, HOME=tmp, XDG_CACHE_HOME=tmp, XDG_DATA_HOME=tmp,
                       GSETTINGS_BACKEND="memory", GST_AUDIO_SINK="fakesink",
                       PULSE_SERVER="unix:" + tmp + "/absent", LIBGL_ALWAYS_SOFTWARE="1",
                       MESA_SHADER_CACHE_DISABLE="true")
            subprocess.run([binary, "https://127.0.0.1:%d" % srv.server_port, cert,
                            "https://127.0.0.1:%d" % other.server_port],
                           env=env, check=True, timeout=50)
            assert not Server.denied_hit.is_set()
            check_headers(srv, other)
            assert not list(Path(tmp).glob(".nativebit-*"))
        finally:
            srv.shutdown()
            other.shutdown()


if __name__ == "__main__":
    run(sys.argv[1])
