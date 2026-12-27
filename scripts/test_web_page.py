"""Offline WebKit and browser fixtures. The temporary certificate is trusted only by tests."""

import argparse
from collections import deque
import http.server
import os
import pathlib
import ssl
import subprocess
import tempfile
import threading
import time
import traceback
from local_server import LocalServer
import web_files

ROOT = pathlib.Path(__file__).resolve().parents[1]
hits = []
gates = {}


class NavigationServer(LocalServer):
    """Match the native test's uptime clock without doing I/O during the race."""

    def __init__(self, handler):
        self.connections = deque(maxlen=1024)
        self.active = {}
        super().__init__(handler)

    def record(self, request, phase):
        self.active[request].append((phase, time.monotonic_ns()))

    def get_request(self):
        sock, address = super().get_request()
        events = self.active[sock] = []
        self.connections.append((address[1], events))
        self.record(sock, "accepted")
        return sock, address

    def finish_request(self, request, client_address):
        # A speculative connection must never hold up accept on the server thread.
        self.record(request, "tls-start")
        try:
            request.do_handshake()
        except (ConnectionResetError, ssl.SSLError):
            self.record(request, "tls-aborted")
            return
        self.record(request, "tls-ready")
        super().finish_request(request, client_address)

    def close_request(self, request):
        super().close_request(request)
        self.record(request, "closed")
        del self.active[request]

    def report(self):
        # Keep port reuse and incomplete handshakes visible.
        for port, events in self.connections.copy():
            print("NAV server", port, *(f"{phase}={ns}" for phase, ns in events.copy()), flush=True)


class Handler(http.server.BaseHTTPRequestHandler):
    def handle(self):
        try:
            super().handle()
        except (ConnectionResetError, ssl.SSLError):
            # WebKit closes speculative sockets when the page changes.
            self.close_connection = True

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path == "/post-hop":
            self.send_response(303)
            self.send_header("Location", "/posted")
            self.end_headers()
            return
        self.do_GET()

    def do_GET(self):
        path = self.path
        if isinstance(self.server, NavigationServer):
            target = path if path in ("/first", "/state/start", "/next") else "other"
            self.server.record(self.request, f"GET:{target}")
        hits.append(path)
        # The text of /state/evil?hold=N waits for /release?hold=N. A gate stays open.
        gate = gates.setdefault(path.partition("?hold=")[2], threading.Event())
        if path.startswith("/release"):
            gate.set()
        # A download of the page goes on by one piece.
        web_files.step(path)
        if path.startswith("/d/"):
            return web_files.send(self, path[3:])
        if path.startswith("/h/"):
            return web_files.note(self, path[3:])
        delay = int(path.partition("?wait=")[2] or 0) / 1000 if path.startswith("/state/") else 0
        if path.startswith("/state/c/") or path.startswith(("/state/third", "/state/pending", "/state/stop")):
            time.sleep(delay)
            delay = 0
        if path == "/image":
            time.sleep(2)
        if path == "/empty":
            self.send_response(204)
            self.end_headers()
            return
        if path == "/reset":
            self.close_connection = True
            return
        if path in ("/slow", "/interrupted"):
            time.sleep(0.5)
        if path in ("/jump", "/more", "/state-redirect") or path == "/reload" and hits.count(path) > 1:
            self.send_response(302)
            self.send_header("Location", "/state/next" if path == "/state-redirect" else "/jump" if path == "/more" else "/denied")
            self.end_headers()
            return
        data = b"""<title>Report</title><a target="_blank" id="new" href="/popup">new</a>
        <a download id="download" href="/file">download</a><script>
        addEventListener('message',e=>nativebit.postMessage('echo:'+e.data))
        </script>"""
        if path.startswith("/state/evil"):
            data = b"""<title>Evil</title><script>addEventListener('message',e=>{
            nativebit.postMessage('evil:'+e.data)
            fetch('/heard?'+e.data).then(()=>nativebit.postMessage('heard:'+e.data))})</script>"""
            if path.startswith("/state/evil/rename"):
                data = b"<script>history.replaceState(null,'','/NO-PUSH')</script>" + data
        if path == "/frame":
            data = f'<title>Frame</title><iframe src="https://localhost:{self.connection.getsockname()[1]}/child"></iframe>'.encode()
        if path == "/child":
            data = b"""<body onclick="top.location='/state/frame?wait=400';setTimeout(()=>top.location='nbprobe-x:blocked',130)">
                <script>webkit.messageHandlers.gesture.postMessage('ready')</script></body>"""
        if path.startswith("/script?"):
            on = path[8:]
            data = f"""<title>Before</title><body onload="fetch('/beacon/load?{on}')">
                <script>document.title='Changed';fetch('/beacon/head?{on}')</script>
                <iframe srcdoc="<script>fetch('/beacon/frame?{on}')</script>"></iframe>
                <iframe src="/beacon-frame?{on}"></iframe>""".encode()
        if path.startswith("/beacon-frame?"):
            data = b"<script>fetch('/beacon/child'+location.search)</script>"
        if path == "/picture":
            data = b"<title>Picture</title><img src=/image>"
        if self.command == "POST":
            data = b"<title>POST</title>"
        mime = "text/html"
        if path == "/":
            data = b"<style>html,body{margin:0}canvas,#mirror{position:absolute;inset:0}</style><canvas></canvas><div id=mirror></div>"
        if path in ("/start", "/slow", "/reload"):
            data = b"""<title>Home</title><script>
            if (typeof nativebit === 'object') {
              nativebit.postMessage(window.webkit?.messageHandlers?.nb ? 'raw' : 'early')
              nativebit.postMessage('x'.repeat(16385))
              addEventListener('message',e=>nativebit.postMessage('echo:'+e.data))
            }</script><script src="/late.js"></script>
            <a id="link" href="/more">jump</a><a id="hash" href="#here">hash</a>
            <a id="new" target="_blank" href="/popup">new</a><a id="save" download href="/file">save</a>"""
        if path == "/talk":
            data = """<!doctype html><meta charset=utf-8><title>Talk</title><script>
            for (let i = 0; i < 20; i++) nativebit.postMessage('head ' + i + ' \U0001f30d')
            addEventListener('message',e=>nativebit.postMessage('echo:'+e.data))
            addEventListener('pageshow',e=>{window.kept=e.persisted})
            </script><script>nativebit.postMessage('body')</script>""".encode()
        if path == "/late.js":
            data = b"nativebit.postMessage('late')"
            mime = "text/javascript"
        if path.startswith("/js/") or path == "/app.wasm":
            if path == "/app.wasm":
                p = (
                    ROOT
                    / "_build/wasm-gc/release/build/z23cc/nativebit_tests/page_web/page_web.wasm"
                )
                mime = "application/wasm"
            else:
                name = pathlib.Path(path).name
                p = (
                    ROOT
                    / "platform/web"
                    / ("js" if name.startswith("nb_") else "")
                    / name
                )
                mime = "text/javascript"
            if p.suffix not in {".wasm", ".mjs"} or not p.is_file():
                return self.send_error(404)
            data = p.read_bytes()
        self.send_response(200)
        if path.startswith("/inline-"):
            kind = path.partition("?")[2].replace("%20", " ") or "inline"
            self.send_header("Content-Disposition", kind + '; filename="attachment.html"')
        if path == "/attachment":
            self.send_header("Content-Disposition", "attachment")
        if path != "/talk":
            self.send_header("Cache-Control", "max-age=600" if path == "/cached" else "no-store")
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        if path == "/":
            self.send_header("Content-Security-Policy", "frame-ancestors 'none'")
        self.end_headers()
        try:
            if delay:
                self.wfile.flush()
                time.sleep(delay)
            if "?hold=" in path:
                gate.wait(20)
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
            if path not in ("/slow", "/interrupted", "/image") and not path.startswith("/state/"):
                raise


def native_environment(pinned):
    env = os.environ.copy()
    for key in ("DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH", "NB_TEST_WEBKIT_ROOT"):
        env.pop(key, None)
    if pinned:
        script = "require('./bench/webkit/node_modules/playwright-core').webkit.executablePath()"
        launcher = subprocess.check_output(["node", "-p", script], text=True, cwd=ROOT).strip()
        root = pathlib.Path(launcher).resolve(strict=True).parent
        if root.name != "webkit-2413" or not (root / "WebKit.framework/WebKit").is_file():
            raise RuntimeError(f"Expected the pinned WebKit 2413 framework in {root}")
        env.update(DYLD_FRAMEWORK_PATH=str(root), DYLD_LIBRARY_PATH=str(root), NB_TEST_WEBKIT_ROOT=str(root))
    return env


def control_binary(name, tmp):
    binary = pathlib.Path(tmp) / name
    subprocess.run(
        ["xcrun", "clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "WebKit",
         f"platform/macos/native/tests/{name}.m", "-o", binary],
        check=True, timeout=30,
    )
    return binary


def download_control(port, tmp, env):
    """Compare the pair with the same WebKit outside NativeBit."""
    binary = control_binary("download_pair", tmp)
    start = len(hits)
    run = subprocess.run([binary, str(port)], env=env, stdout=subprocess.PIPE, text=True, timeout=15)
    print(run.stdout, flush=True)
    run.check_returncode()

    def events(prefix):
        return [line.removeprefix(prefix) for line in run.stdout.splitlines() if line.startswith(prefix)]

    policies = events("policy ")
    paths = [path for path in hits[start:] if path.startswith("/d/plain?control-")]
    print("Control requests", paths, flush=True)
    downloads = sorted(events("download "))
    responses = sorted(events("response "))
    requests = sorted(path.partition("?")[2] for path in paths)
    if policies == ["control-2", "control-3"] and downloads == responses == requests:
        if downloads == policies:
            return "both dispatched"
        if downloads == ["control-3"]:
            return "only the last dispatched"
    return "inconclusive"


def check_download_pair(port, folder, tmp, env):
    start = len(hits)
    try:
        subprocess.run(
            ["moon", "test", "--target", "native", "-v",
             "packages/nativebit/platform/macos/metal_tests/page_pair_wbtest.mbt"],
            env={**env, "NB_PAGE_TEST_PORT": str(port), "NB_PAGE_FOLDER": str(folder)},
            check=True,
        )
        requests = hits[start:]
        if any(requests.count(path) != 1 for path in ("/d/plain?2", "/d/plain?3")):
            raise AssertionError(requests)
        for name in ("first.txt", "last.txt"):
            if (folder / "pair" / name).read_bytes() != b"new":
                raise AssertionError(name)
    except (subprocess.CalledProcessError, AssertionError, OSError):
        print("Failed same-frame requests", hits[start:], flush=True)
        try:
            print("WKWebView control", download_control(port, tmp, env), flush=True)
        except (OSError, UnicodeError, subprocess.SubprocessError) as error:
            print("WKWebView control inconclusive", error, flush=True)
        raise


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--mac", action="store_true")
    parser.add_argument("--pinned-webkit", action="store_true", help="Run WKWebView with the locked test framework")
    parser.add_argument("--state-only", action="store_true")
    parser.add_argument("--seeds", type=int, default=4)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    if args.pinned_webkit and not args.mac:
        parser.error("--pinned-webkit requires --mac")
    with (
        tempfile.TemporaryDirectory() as tmp,
        (NavigationServer if args.mac or args.state_only else LocalServer)(Handler) as remote,
        LocalServer(Handler) as local,
    ):
        cert = pathlib.Path(tmp) / "cert.pem"
        key = cert.with_suffix(".key")
        subprocess.run(
            [
                "openssl",
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-keyout",
                key,
                "-out",
                cert,
                "-nodes",
                "-days",
                "1",
                "-subj",
                "/CN=127.0.0.1",
            ],
            check=True,
            stderr=subprocess.DEVNULL,
        )
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
        # Shake hands in the thread of the connection. A socket WebKit opens and
        # does not use would hold up all others for five seconds.
        remote.socket = tls.wrap_socket(remote.socket, server_side=True, do_handshake_on_connect=False)
        for server in [remote, local]:
            threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f"https://127.0.0.1:{remote.server_port}"
        state_error = None
        if isinstance(remote, NavigationServer):
            native = native_environment(args.pinned_webkit)
            if args.pinned_webkit:
                result = download_control(remote.server_port, tmp, native)
                if result != "both dispatched":
                    raise RuntimeError(f"Pinned WKWebView control: {result}")
            subprocess.run(["bash", "scripts/build_macos_host.sh"], check=True)
            # moon does not see a new host library, and would run the old program again.
            for old in (ROOT / "_build/native").rglob("metal_tests*.exe"):
                old.unlink()
            remote.connections.clear()
            state = subprocess.run(
                ["moon", "test", "--target", "native", "-v",
                 "packages/nativebit/platform/macos/metal_tests/page_state_wbtest.mbt"],
                env={**native, "NB_PAGE_TEST_PORT": str(remote.server_port),
                     "NB_PAGE_RELEASE": f"http://127.0.0.1:{local.server_port}/release",
                     "NB_PAGE_SEEDS": str(args.seeds), "NB_PAGE_SEED": str(args.seed)},
            )
            try:
                state.check_returncode()
                # Both sites count here: only the page the application speaks to hears it.
                assert "/heard?open" in hits and "/heard?secret" not in hits, hits
                for part in ["head", "load", "frame", "child"]:
                    assert f"/beacon/{part}?true" in hits and f"/beacon/{part}?false" not in hits, hits
                assert "/beacon-frame?false" in hits, hits
            except (subprocess.CalledProcessError, AssertionError) as error:
                # The independent download suites must still run and can fail too.
                state_error = error
                traceback.print_exc()
            if state_error or native.get("NB_PAGE_TRACE"):
                remote.report()
                remote.connections.clear()
                try:
                    binary = control_binary("navigation_control", tmp)
                    subprocess.run([binary, str(remote.server_port)], env=native, check=True, timeout=20)
                except (OSError, subprocess.SubprocessError) as error:
                    print("WKWebView navigation control inconclusive", error, flush=True)
                    if not state_error:
                        raise
                finally:
                    remote.report()
            if args.state_only:
                if state_error:
                    raise state_error
                return
        subprocess.run(
            [
                "moon",
                "build",
                "--target",
                "wasm-gc",
                "--release",
                "--strip",
                "tests/page_web",
            ],
            check=True,
        )
        subprocess.run(
            [
                "node",
                "bench/web/verify_page.mjs",
                f"http://127.0.0.1:{local.server_port}",
                base,
            ],
            check=True,
        )
        if args.mac:
            first = len(hits)
            subprocess.run(
                [
                    "moon",
                    "test",
                    "--target",
                    "native",
                    "packages/nativebit/platform/macos/metal_tests/remote_page_wbtest.mbt",
                ],
                env={**native, "NB_PAGE_TEST_PORT": str(remote.server_port)},
                check=True,
            )
            seen = hits[first:]
            folder = pathlib.Path(tmp) / "files"
            folder.mkdir()
            # Keep both download suites mandatory even if one of them fails.
            pair_error = None
            try:
                check_download_pair(remote.server_port, folder, tmp, native)
            except (subprocess.SubprocessError, AssertionError, OSError) as error:
                pair_error = error
                traceback.print_exc()
            last = len(hits)
            subprocess.run(
                ["moon", "test", "--target", "native", "-v",
                 "packages/nativebit/platform/macos/metal_tests/page_files_wbtest.mbt"],
                env={**native, "NB_PAGE_TEST_PORT": str(remote.server_port),
                     "NB_PAGE_FOLDER": str(folder),
                     "NB_PAGE_RELEASE": f"http://127.0.0.1:{local.server_port}/release"},
                check=True,
            )
            asked = hits[last:]
            assert asked.count("/d/plain?mixed") == 1, asked
            for path in ("/d/plain?parent", "/d/plain?child"):
                assert asked.count(path) == 1, asked
            scripts = len(hits)
            subprocess.run(
                ["moon", "test", "--target", "native", "-v",
                 "packages/nativebit/platform/macos/metal_tests/page_script_wbtest.mbt"],
                env={**native, "NB_PAGE_TEST_PORT": str(remote.server_port),
                     "NB_PAGE_RELEASE": f"http://127.0.0.1:{local.server_port}/release"},
                check=True,
            )
            assert not [x for x in hits[scripts:] if x.startswith("/heard?mark/state")], hits[scripts:]
            assert not [x for x in asked if "NO" in x or "unwanted" in x], asked
            assert seen.count("/interrupted") == 2, seen
            assert "/start" in seen and not set(seen).intersection(
                {"/denied", "/file", "/closed", "/expired"}
            ), seen
        assert not any(x.startswith(("/leak", "/popup")) for x in hits), hits
        assert not any(x.startswith("/beacon/") and x.endswith("?web") for x in hits), hits
        if args.mac and pair_error:
            raise pair_error
        if state_error:
            raise state_error


if __name__ == "__main__":
    main()
