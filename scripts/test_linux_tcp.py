"""Trusted loopback TLS and STARTTLS with trailing plaintext, isolated to one test process."""
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tempfile


def check(client):
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as listener:
        key, cert = Path(tmp) / "key.pem", Path(tmp) / "cert.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
                        "-keyout", key, "-out", cert], check=True, stderr=subprocess.PIPE)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        listener.bind(("127.0.0.1", 0))
        listener.settimeout(6)
        listener.listen()
        with subprocess.Popen([client, str(listener.getsockname()[1]), cert]) as program:
            for i in range(3):
                with listener.accept()[0] as conn:
                    conn.settimeout(5)
                    if i:
                        assert conn.recv(2, socket.MSG_WAITALL) == b"go"
                        conn.sendall(b"Yplaintext" if i == 2 else b"Y")
                    if i == 2:
                        assert conn.recv(1) == b"\x16"
                        continue
                    with context.wrap_socket(conn, server_side=True) as stream:
                        data = stream.read(3)
                        assert data == b"abc"
                        assert stream.read(1) == b""
                        stream.sendall(data)
            assert program.wait(timeout=6) == 0


if __name__ == "__main__":
    check(sys.argv[1])
