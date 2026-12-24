"""Run the actual desktop MoonBit port against disposable loopback servers."""
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import base64
import hashlib
import os
import gzip
import socket
import sys
import ssl
import subprocess
import tempfile
import threading
import time
import zlib

WINDOWS = sys.platform == "win32"
LINUX = sys.platform == "linux"
ROOT = Path(__file__).resolve().parents[1]
BIG = bytes(8 << 20)
cancel_seen = threading.Event()
paused = threading.Event()
EXPECTED_CLOSE = (0x88, b"\x0b\xb9bye")
close_seen = {mode: threading.Event() for mode in (2, 6, 18, 19)}
wrong_close = []


def check_closes():
    # A handler assertion alone only fails its server thread.
    missing = [mode for mode, seen in close_seen.items() if not seen.wait(1)]
    assert not missing and not wrong_close, (missing, wrong_close)


def make_burst():
    # Feed more than the entire decoded window in a single socket write.
    stream = zlib.compressobj(wbits=31)
    return b"".join(stream.compress(bytes([i]) * (1 << 20)) for i in range(70)) + stream.flush(zlib.Z_FINISH if WINDOWS or LINUX else zlib.Z_SYNC_FLUSH)


BURST = make_burst()
resume_ids = []


class Handler(BaseHTTPRequestHandler):
    manual_count = 0
    protocol_version = "HTTP/1.1"
    other = ""
    grow: Path

    def log_message(self, format, *args):
        pass

    def send(self, body, status=200, **fields):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        for key, value in fields.items():
            self.send_header(key.replace("_", "-"), value)
        self.end_headers()
        self.wfile.write(body)

    def handle_expect_100(self):
        if self.path == "/generate/early":
            self.close_connection = True
            self.send(b"early", 413, Connection="close")
            return False
        return super().handle_expect_100()

    def do_POST(self):
        if self.path.startswith("/generate/"):
            if self.path.endswith("/early"):
                self.close_connection = True
                return self.send(b"early", 413, Connection="close")
            if self.path == "/generate/drain":
                self.send(b"early", 413)
                # A half-duplex client may finish its body before reading the response.
                while line := self.rfile.readline():
                    size = int(line, 16)
                    if len(self.rfile.read(size)) != size or not self.rfile.readline() or not size:
                        break
                return
            if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                body = b""
                while size := int(self.rfile.readline(), 16):
                    body += self.rfile.read(size)
                    assert self.rfile.read(2) == b"\r\n"
                assert self.rfile.readline() == b"\r\n"
            else:
                body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            if self.path.endswith(("/cancel", "/timeout", "/source", "/short", "/limit")):
                return
            assert body == b"a\0b\xffc!", body
            if self.path.endswith(("/again", "/once")):
                return self.send(b"", 307, Location="/generate/known")
            return self.send(b"yes")
        if self.path.startswith("/up/"):
            if self.path == "/up/empty":
                assert self.headers.get("Content-Length","0") == "0"
                return self.send(b"")
            size = int(self.headers["Content-Length"])
            if self.path == "/up/large":
                assert size == 1 << 30
                block = bytes(1 << 20)
                for _ in range(1024):
                    assert self.rfile.read(len(block)) == block
            elif self.path == "/up/grow":
                assert self.rfile.read(1)
                with open(self.grow, "ab") as f:
                    f.write(b"!")
                self.rfile.read(size-1)
            else:
                payload = self.rfile.read(size)
                if self.path == "/up/manual":
                    Handler.manual_count += 1
                    assert payload == b"a\0\xffbc"
                    return self.send(b"see notes", 307, Location="../notes?id=7")
                if self.path == "/up/get":
                    assert payload == b"a\0\xffbc"
                    return self.send(b"", 303, Location="/up/after")
                if self.path == "/up/replay":
                    assert payload == b"a\0\xffbc"
                    return self.send(b"", 307, Location="/up/file")
                if self.path == "/up/form":
                    boundary = b"--" + self.headers["Content-Type"].split("boundary=")[1].encode()
                    assert len(boundary) == 34 and payload.split(boundary) == [
                        b"", b'\r\nContent-Disposition: form-data; name="x%0D%0A%22"\r\n\r\na\r\nb\r\n',
                        b'\r\nContent-Disposition: form-data; name="pic"; filename="a%22%0A"\r\n'
                        b'Content-Type: application/octet-stream\r\n\r\na\0\xffbc\r\n', b"--\r\n"]
                elif self.path == "/up/range":
                    assert payload == b"\0\xffb"
                else:
                    assert self.path == "/up/file" and payload == b"a\0\xffbc"
            return self.send(b"")
        if self.path in ("/post303", "/post307", "/cross307"):
            assert self.rfile.read(int(self.headers["Content-Length"])) == b"abc"
            if self.path == "/cross307":
                return self.send(b"", 307, Location=self.other + "/foreign")
            return self.send(b"", int(self.path[-3:]), Location="target")
        if self.path == "/target":
            assert self.headers.get("Content-Type") == "text/plain"
            return self.send(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.path == "/echo"
        self.send(self.rfile.read(int(self.headers["Content-Length"])), Set_Cookie="test=yes")

    def socket_peer(self, mode):
        # Only the short, fixed test messages below. All transports use OS codecs.
        self.connection.settimeout(5)
        self.close_connection = True
        assert self.headers["X-Probe"] == (None if "--socket-web" in sys.argv or mode == 16 else "local")
        assert self.headers.get("Sec-WebSocket-Protocol", "").replace(" ", "") == ("" if mode == 16 else "unused,chat")
        if mode == 9:
            return time.sleep(.5)
        if mode in (20, 21):
            return self.send(b"", 401 if mode == 20 else 404)
        if mode == 23:
            assert self.path == "/socket/23?left=a%2Fb&right=ok", self.path
        if mode == 13:
            return self.send(b"", 302, Location=self.other + "/socket-redirect")
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        if mode != 16:
            self.send_header("Sec-WebSocket-Protocol", "chat")
        self.end_headers()

        def read():
            while True:
                pair = self.rfile.read(2)
                if not pair:
                    return None
                op, n = pair
                assert 128 <= n < 254
                mask = self.rfile.read(4)
                data = bytes(b ^ mask[i%4] for i, b in enumerate(self.rfile.read(n-128)))
                if op != 0x89:
                    return op, data
                self.wfile.write(bytes([0x8a, len(data)]) + data)

        def expect_close():
            frame = read()
            if frame != EXPECTED_CLOSE:
                wrong_close.append((mode, frame))
            close_seen[mode].set()
            print(f"[ws-peer] mode={mode} close={frame!r}", flush=True)
            assert frame == EXPECTED_CLOSE, (mode, frame)

        peer = b"\x88\x06\x0b\xbapeer"
        if mode == 17:
            time.sleep(3)
            self.wfile.write(b"\x81\x05awake" + peer)
        if mode in (18, 19):
            if mode == 18:
                for i in range(100):
                    item = read()
                    assert item == (0x81, str(i).encode()), (i, item)
            expect_close()
            if mode == 18:
                return self.wfile.write(b"\x88\x05\x0b\xb9bye")
            return time.sleep(12)  # Outlast even the test driver without replying or closing.
        if mode == 16:
            self.wfile.write(b"\x81\x00\x82\x00" + peer)
        if mode == 15:
            return
        if mode == 3:
            assert read() == (0x81, "hi👋".encode())
        if mode in (3, 4, 5, 6, 7):
            self.wfile.write(b"\x01\x03hi\xf0\x80\x03\x9f\x91\x8b")
        if mode in (2, 6):
            expect_close()
            return self.wfile.write(b"\x88\x05\x0b\xb9bye")
        if mode in (3, 7):
            assert read() == (0x82, b"\0\xff")
            self.wfile.write(b"\x82\x02\0\xff" + peer)
        if mode == 8:
            self.wfile.write(b"\x82\x41" + bytes(65))
        if mode in (22, 24, 27):
            self.wfile.write(b"\x82\x07" + (b"" if mode == 24 else b"cut"))
            if mode == 27:
                import struct
                self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            return
        if mode in (25, 26):
            self.wfile.write(bytes([mode-24, 2]) + b"ab\x00\x02cd\x80\x00\x81\x02ok" + peer)
        if mode in (10, 23):
            self.wfile.write(peer)
        if mode == 11:
            self.wfile.write(b"\x81\x01\xff")
        if mode == 12:
            self.wfile.write((b"\x82\x14" + bytes(20)) * 2)
        read()

    def do_GET(self):
        if self.path == "/route":
            assert "Proxy-Authorization" not in self.headers and "Authorization" not in self.headers
            return self.send(b"local")
        if self.path == "/up/after":
            assert not self.headers["Content-Type"] and self.headers.get("Content-Length","0") == "0"
            return self.send(b"")
        if self.path == "/identity-ok":
            assert self.headers.get("Accept-Encoding") == "identity"
            return self.send(BIG)
        if self.path == "/identity":
            assert self.headers.get("Accept-Encoding") == "identity"
            return self.send(gzip.compress(b"encoded"), Content_Encoding="gzip")
        if self.path == "/favicon.ico":
            return self.send(b"", 204)
        if self.path == "/socket-redirect":
            assert not self.headers["X-Probe"]
            return self.send(b"", 403)
        if self.path == "/socket-test":
            return self.send(b"socket", Content_Type="text/html")
        if self.path.startswith("/socket/"):
            assert not self.headers.get("Cookie")
            return self.socket_peer(int(self.path.partition("?")[0].split("/")[-1]))
        if "Cookie" in self.headers:
            return self.send(b"", 400)
        if self.path.startswith("/chain/"):
            count = int(self.path.split("/")[-1])
            return self.send(b"", 302, Location=str(count-1) if count else "/image")
        if self.path == "/image":
            return self.send(bytes.fromhex("89504e470d0a1a0a0000000d494844520000000800000004080600000000000000"),
                             Content_Type="image/png", Cache_Control="max-age=60", Vary="Accept-Encoding")
        if self.path == "/loop":
            return self.send(b"", 302, Location="/loop")
        if self.path == "/target":
            assert self.headers.get("Authorization") == "Bearer test"
            assert "Content-Type" not in self.headers
            return self.send(b"ok")
        if self.path == "/cross":
            return self.send(b"", 302, Location=self.other + "/foreign")
        if self.path == "/foreign":
            assert not any(k in self.headers for k in ("Authorization", "X-Token", "Last-Event-ID", "Cookie"))
            assert self.headers["Accept"] == "image/png"
            return self.send(b"ok")
        if self.path in ("/slow-hop", "/slower-hop"):
            time.sleep(0.2)
            return self.send(b"", 302, Location="/slower-hop" if self.path == "/slow-hop" else "/image")
        if self.path == "/cost":
            return self.send(b"12345678", 302, Location="/image")
        if self.path == "/unchanged":
            self.send_response(304)
            self.send_header("Content-Length", "5")
            return self.end_headers()
        if self.path == "/big":
            return self.send(BIG)
        if self.path == "/headers":
            return self.send(b"", Large="a" * 1000)
        if self.path == "/manual":
            return self.send(b"see notes", 307, Location="../notes?id=7", **{"Set-Cookie": "session=fake"})
        if self.path == "/jump":
            return self.send(b"", 302, Location="/big")
        if self.path == "/events":
            if self.headers.get("Accept") != "text/event-stream":
                return self.send(b"", 400)
            cursor = self.headers.get("Last-Event-ID")
            if cursor is None:
                wire = "retry:250\nid:值\ndata:👋\n\n".encode()
                return self.send(wire, Content_Type="text/event-stream")
            resume_ids.append(cursor.encode("latin1"))
            print("SSE resume octets", resume_ids[-1].hex(), flush=True)
            return self.send(b"", 204 if resume_ids[-1] == "值".encode() else 400)
        self.close_connection = True
        if self.path == "/slow":
            time.sleep(0.5)
            return self.send(b"")
        if self.path == "/field":
            return self.wfile.write(b"HTTP/1.1 200 OK\r\nBad Name: no\r\n\r\n")
        if self.path == "/bad":
            return self.wfile.write(b"HTTP/1.1 xyz invalid\r\nBroken\r\n\r\n")
        if self.path == "/overflow":
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\n"
                             b"Content-Type: application/octet-stream\r\nConnection: close\r\n\r\n" + BURST)
            # WinHTTP and libsoup stop reading at 1 MiB, then drains the entire burst.
            if WINDOWS or LINUX:
                return
            # No gzip trailer or EOF on macOS. The client must close the stream.
            self.connection.settimeout(5)
            self.connection.recv(1)
            return
        if self.path == "/cut":
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 409600\r\n\r\n")
            self.wfile.write(bytes(307200))
            time.sleep(0.06)
            self.connection.shutdown(socket.SHUT_WR)
            return
        self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n")
        if self.path == "/limit":
            return self.wfile.write(b"123456789")
        if self.path == "/stall":
            self.wfile.write(bytes(65536))
            time.sleep(1)
            return
        if self.path == "/paced":
            self.connection.settimeout(0.25)
            written = 0
            try:
                while True:
                    self.wfile.write(bytes(65536))
                    written += 65536
                    time.sleep(0.002)
            except TimeoutError:
                print("HTTP_SERVER_PAUSED bytes", written, flush=True)
                paused.set()
                self.connection.settimeout(3)
                self.connection.recv(1)
            return
        if self.path == "/endless":
            try:
                while True:
                    self.wfile.write(bytes(8192))
                    time.sleep(0.005)
            except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError):
                cancel_seen.set()
            return
        raise AssertionError(self.path)


class Server(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        if not isinstance(sys.exc_info()[1], (ConnectionResetError, ConnectionAbortedError, BrokenPipeError)):
            super().handle_error(request, client_address)


class LocalProxy(Handler):
    # A closed fixture, never a forwarder. Accept only the loopback test destination.
    ws_seen = connected = leaked = False
    refused = challenged = 0
    target = 0

    def authorized(self):
        if self.headers.get("Proxy-Authorization") == "Basic " + base64.b64encode(b"alice:v:1").decode():
            return True
        if "Proxy-Authorization" in self.headers:
            LocalProxy.refused += 1
        self.send(b"", 407, Proxy_Authenticate='Basic realm="loopback"')
        return False

    def do_POST(self):
        assert self.path.endswith(("/auth-once", "/auth-again"))
        data = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.authorized():
            assert self.path.endswith("/auth-again")
            self.send(b"proxy" if data == b"body" else b"missing")

    def do_CONNECT(self):
        if not self.authorized():
            return
        origin = "origin.nativebit.invalid"
        assert self.path == f"{origin}:{self.target}"
        LocalProxy.connected = True
        self.send_response_only(200)
        self.end_headers()
        self.tunnel = True

    def do_GET(self):
        if "Authorization" in self.headers or (getattr(self, "tunnel", False) and "Proxy-Authorization" in self.headers):
            LocalProxy.leaked = True
        if not getattr(self, "tunnel", False):
            if not self.authorized():
                return
            host = "origin.nativebit.invalid" if WINDOWS else "127.0.0.1"
            assert self.path.startswith(f"http://{host}:{self.target}/")
        if self.path.endswith("/origin-auth"):
            LocalProxy.challenged += 1
            return self.send(b"denied", 401, WWW_Authenticate='Basic realm="origin"')
        if self.path.endswith("/socket/0"):
            LocalProxy.ws_seen = True
            return self.socket_peer(0)
        if self.path.endswith("/redirect-local"):
            return self.send(b"", 302, Location=f"http://127.0.0.1:{self.target}/route")
        if self.path.endswith("/route-switch"):
            return self.send(b"", 302, Location=f"http://localhost:{self.target}/route")
        return self.send(b"proxy")


class LocalSocks(Handler):
    def handle(self):
        read = self.rfile.read
        if read(1) != b"\x05":
            return
        assert 2 in read(read(1)[0])
        self.wfile.write(b"\x05\x02")
        assert read(1) == b"\x01"
        assert read(read(1)[0]) == b"alice" and read(read(1)[0]) == b"v:1"
        self.wfile.write(b"\x01\x00")
        assert read(3) == b"\x05\x01\x00"
        kind = read(1)[0]
        destination = read(4 if kind == 1 else read(1)[0])
        assert destination in ((b"127.0.0.1", socket.inet_aton("127.0.0.1")) if LINUX else (b"origin.nativebit.invalid",))
        assert int.from_bytes(read(2), "big") == LocalProxy.target
        self.wfile.write(b"\x05\x00\x00\x01" + bytes(6))
        self.handle_one_request()

    def do_GET(self):
        assert "Proxy-Authorization" not in self.headers and "Authorization" not in self.headers
        self.send(b"socks")


def proxy_check(exe, port):
    LocalProxy.target = port
    with Server(("127.0.0.1", 0), LocalProxy) as proxy, Server(("127.0.0.1", 0), LocalSocks) as socks:
        for host in (proxy, socks):
            threading.Thread(target=host.serve_forever, daemon=True).start()
        try:
            run = subprocess.run([exe, "--proxy", str(port), str(proxy.server_port), str(socks.server_port)],
                                 timeout=60)
            checks = {"client": run.returncode == 0, "WebSocket": LINUX or LocalProxy.ws_seen,
                      "CONNECT": LINUX or WINDOWS or LocalProxy.connected,
                      "origin credentials": not LocalProxy.leaked,
                      # CFNetwork can retry the GET once without credentials on a fresh tunnel.
                      "origin challenge": LocalProxy.challenged in ((1,) if WINDOWS or LINUX else (1, 2)),
                      "wrong password": LocalProxy.refused == 1 if WINDOWS else LocalProxy.refused > 0}
            failed = [name for name, passed in checks.items() if not passed]
            assert not failed, f"proxy failures: {failed}"
            print("HTTP_PROXY_PASS", flush=True)
        finally:
            proxy.shutdown()
            socks.shutdown()


def check_link_table():
    # Force the same host context into a minimal app, with and without the
    # HTTP archive member. Compare actual dynamic links and imported symbols.
    lib = ROOT / "_build/macos/libnb_host_macos.a"
    with tempfile.TemporaryDirectory() as tmp:
        stripped = Path(tmp) / "without.a"
        stripped.write_bytes(lib.read_bytes())
        def members(path):
            return subprocess.check_output(["/usr/bin/ar", "-t", path], text=True).splitlines()

        expected = members(lib)
        expected.remove("nb_http.o")
        expected.remove("nb_socket.o")
        expected.remove("nb_tcp.o")
        subprocess.run(["/usr/bin/ar", "-d", stripped, "nb_http.o", "nb_socket.o", "nb_tcp.o"], check=True)
        assert members(stripped) == expected, "failed to isolate the HTTP archive member"

        def links(archive):
            exe = Path(tmp) / "app"
            flags = []
            for name in "Foundation AppKit Metal QuartzCore CoreText CoreGraphics ImageIO UniformTypeIdentifiers".split():
                flags += ["-framework", name]
            subprocess.run(["clang", "-x", "c", "-", "-x", "none", archive, *flags, "-o", exe],
                           input=b"extern long nb_host_app_create(void); int main(void){return !nb_host_app_create();}", check=True)
            symbols = subprocess.check_output(["/usr/bin/nm", exe])
            assert b"nb_http_" not in symbols and b"NBHTTP" not in symbols
            assert b"nb_ws_" not in symbols and b"NBSocket" not in symbols
            assert b"nb_tcp_" not in symbols and b"NbTcp" not in symbols
            return subprocess.check_output(["otool", "-L", exe]), subprocess.check_output(["/usr/bin/nm", "-u", exe])
        actual = links(lib)
        assert b"/Network.framework/" not in actual[0]
        assert links(stripped) == actual
        print("HTTP_EMPTY_APP_LINKS_UNCHANGED", flush=True)


def main():
    if "--socket-web" in sys.argv:
        with Server(("127.0.0.1", 0), Handler) as server:
            Handler.other = f"http://127.0.0.1:{server.server_port}"
            threading.Thread(target=server.serve_forever, daemon=True).start()
            subprocess.run(["node", "scripts/test_socket.mjs", Handler.other], cwd=ROOT, check=True, timeout=90)
            check_closes()
        return
    if not WINDOWS and not LINUX:
        check_link_table()
    name = "win" if WINDOWS else "mac"
    lib = "_build/windows/obj/nb_win_http.obj" if WINDOWS else "_build/macos/libnb_host_macos.a"
    if LINUX:
        from nativebit import build_linux_http
        name, lib = "linux", build_linux_http(ROOT)
        includes = subprocess.check_output(["pkg-config", "--cflags-only-I", "glib-2.0"], text=True)
        paths = [i[2:] for i in includes.split()]
        if os.getenv("C_INCLUDE_PATH"):
            paths.append(os.environ["C_INCLUDE_PATH"])
        os.environ["C_INCLUDE_PATH"] = os.pathsep.join(paths)
    exe = ROOT / f"_build/native/release/build/z23cc/nativebit_tests/http_desktop/{name}/{name}.exe"
    # Moon cannot see native inputs named only in cc-link-flags.
    inputs = [ROOT / lib]
    if WINDOWS:
        inputs.extend(ROOT / f"_build/windows/obj/nb_win_{name}.obj" for name in ("socket", "tcp"))
    if exe.exists() and exe.stat().st_mtime < max(p.stat().st_mtime for p in inputs):
        exe.unlink()
    subprocess.run(["moon", "build", "--release", "--target", "native", "--deny-warn", f"tests/http_desktop/{name}"],
                   cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) if WINDOWS else Path(tmp) / (".cache" if LINUX else "Library/Caches")
        root.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, LOCALAPPDATA=tmp, HOME=tmp, XDG_CACHE_HOME=str(root))
        subprocess.run([exe, "--cache", "write"], check=True, env=env, timeout=10)
        folder = root / "nb-nativebit.picture.test.pictures"
        file, = folder.iterdir()
        assert len(file.stem) == 32 and file.suffix == ".nbp"
        assert len(bytes.fromhex(file.stem)) == 16
        assert b"private" not in file.read_bytes()
        file.write_bytes(file.read_bytes()[:-1] + b"?")
        subprocess.run([exe, "--cache", "damage"], check=True, env=env, timeout=10)
        assert not list(folder.iterdir())
    with tempfile.TemporaryDirectory() as tmp, Server(("127.0.0.1", 0), Handler) as server, \
            Server(("127.0.0.1", 0), Handler) as tls, Server(("127.0.0.1", 0), Handler) as other:
        Handler.other = f"http://127.0.0.1:{other.server_port}"
        key, cert = Path(tmp) / "key.pem", Path(tmp) / "cert.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                        "-subj", "/CN=127.0.0.1", "-keyout", key, "-out", cert], check=True, stderr=subprocess.PIPE)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        if not LINUX:  # no TCP host there yet
            from tcp_loopback import tcp_check
            tcp_check(exe, context)
        if "--tcp-only" in sys.argv:
            return
        tls.socket = context.wrap_socket(tls.socket, server_side=True)
        for host in (server, tls, other):
            threading.Thread(target=host.serve_forever, daemon=True).start()
        try:
            if "--socket-only" not in sys.argv:
                try:
                    proxy_check(exe, server.server_port)
                finally:
                    if "--proxy-only" not in sys.argv:
                        subprocess.run([exe, "--source", str(server.server_port)], check=True, timeout=40)
                if "--proxy-only" in sys.argv or "--source-only" in sys.argv:
                    return
                file = Path(tmp) / "附件"
                file.write_bytes(b"a\0\xffbc")
                Handler.grow = file.with_suffix(".grow")
                for path, size in [(Handler.grow, 1 << 24), (file.with_suffix(".big"), 1 << 30)]:
                    with path.open("wb") as f:
                        f.truncate(size)
                (Path(tmp) / "boundary.bin").write_bytes(bytes(48) + b"0123456789abcdef" * 2 + bytes(16))
                subprocess.run([exe, "--upload", str(server.server_port)], cwd=tmp, check=True, timeout=140)
                assert Handler.manual_count == 1
                if "--upload-only" in sys.argv:
                    return
            subprocess.run([exe, "--socket", str(server.server_port), str(tls.server_port)], check=True, timeout=45)
            check_closes()
            if "--socket-only" in sys.argv:
                return
            (Path(tmp) / (".cache" if LINUX else "Library/Caches")).mkdir(parents=True)
            subprocess.run([exe, "--cache", str(server.server_port)], check=True, timeout=10,
                           env=dict(os.environ, LOCALAPPDATA=tmp, HOME=tmp, XDG_CACHE_HOME=""))
            subprocess.run([exe, str(server.server_port), str(tls.server_port)], check=True, timeout=45)
            assert paused.is_set(), "server saw no backpressure"
            assert cancel_seen.wait(2), "server did not observe cancellation"
            assert resume_ids == ["值".encode()]
            print("HTTP_CANCEL_TLS_UTF8_PASS")
        finally:
            server.shutdown()
            tls.shutdown()
            other.shutdown()


if __name__ == "__main__":
    main()
