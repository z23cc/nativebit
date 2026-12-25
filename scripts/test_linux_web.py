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


def run(binary):
    with tempfile.TemporaryDirectory() as tmp, http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server) as srv:
        Server.denied_hit.clear()
        cert = Path(tmp) / "cert.pem"
        key = Path(tmp) / "key.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                        "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
                        "-days", "1", "-keyout", key, "-out", cert], check=True, stderr=subprocess.PIPE)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
        srv.socket = tls.wrap_socket(srv.socket, server_side=True)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        try:
            env = dict(os.environ, HOME=tmp, XDG_CACHE_HOME=tmp, XDG_DATA_HOME=tmp,
                       GSETTINGS_BACKEND="memory", GST_AUDIO_SINK="fakesink",
                       PULSE_SERVER="unix:" + tmp + "/absent", LIBGL_ALWAYS_SOFTWARE="1")
            subprocess.run([binary, "https://127.0.0.1:%d" % srv.server_port, cert],
                           env=env, check=True, timeout=50)
            assert not Server.denied_hit.is_set()
            assert not list(Path(tmp).glob(".nativebit-*"))
        finally:
            srv.shutdown()


if __name__ == "__main__":
    run(sys.argv[1])
