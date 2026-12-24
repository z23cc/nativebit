import socket
import socketserver
import ssl
import subprocess
import threading


def tcp_check(exe, context):
    failures = []
    class Peer(socketserver.StreamRequestHandler):
        def handle(self):
            self.connection.settimeout(5)
            if self.connection.recv(1, socket.MSG_PEEK).startswith(b"\x16"):
                mode = "direct"
            else:
                data = self.rfile.read(7)
                if not data:
                    return
                if data == b"payload":
                    assert self.rfile.read(1) == b""
                    self.wfile.write(b"YZ")
                    return
                assert data == b"upgrade"
                self.wfile.write(b"Y")
                mode = "upgrade"
            try:
                with context.wrap_socket(self.connection, server_side=True):
                    raise AssertionError("untrusted TLS accepted")
            except (ssl.SSLError, ConnectionResetError):
                failures.append(mode)
    with socketserver.ThreadingTCPServer(("127.0.0.1",0), Peer) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([exe,"--tcp",str(server.server_address[1])],check=True,timeout=30)
        finally:
            server.shutdown()
    assert sorted(failures) == ["direct","upgrade"], failures
