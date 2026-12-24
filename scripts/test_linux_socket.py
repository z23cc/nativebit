"""Exercise RFC 6455 details beneath the shared desktop contract."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import socket
import subprocess
import sys
import threading
import time


class Peer(BaseHTTPRequestHandler):
    def do_GET(self):
        mode = int(self.path[1:])
        self.connection.settimeout(4)
        if mode in (16, 17):
            return time.sleep(.2)
        key = self.headers["Sec-WebSocket-Key"]
        assert len(base64.b64decode(key)) == 16 and "Sec-WebSocket-Extensions" not in self.headers
        accept = hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
        reply = b"HTTP/1.1 " + (b"200" if mode == 1 else b"101") + b" Switching Protocols\r\n"
        reply += b"Connection: keep-alive, Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: "
        reply += b"wrong" if mode == 0 else base64.b64encode(accept)
        if mode == 2:
            reply += b"\r\nX-Fill: " + b"a" * 65536
        if mode == 3:
            reply += b"\r\nSec-WebSocket-Extensions: permessage-deflate"
        reply += b"\r\n\r\n"
        if mode == 4:
            self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            for byte in reply + b"\x01\x01A\x89\x01?\x80\x02\0B":
                self.wfile.write(bytes([byte]))
                time.sleep(.0005)
        else:
            self.wfile.write(reply)
        if mode < 4 or mode >= 16:
            return
        masks = set()

        def read():
            op, n = self.rfile.read(2)
            assert op & 128 and n & 128
            n &= 127
            if n >= 126:
                n = int.from_bytes(self.rfile.read(2 if n == 126 else 8), "big")
            mask = self.rfile.read(4)
            assert len(mask) == 4 and mask not in masks
            masks.add(mask)
            return op, bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))

        if mode == 4:
            assert read() == (138, b"?")
            for byte in b"\x82\x7f" + (65536).to_bytes(8, "big"):
                self.wfile.write(bytes([byte]))
                time.sleep(.001)
            self.wfile.write(b"x" * 65536)
            for size in (1, 126, 65536):
                assert read() == (130, b"y" * size)
            self.wfile.write(b"\x88\x06\x0b\xb9done")
            assert read() == (136, b"\x0b\xb9done")
        else:
            cases = [
                b"\x82\x7f" + (1 << 50).to_bytes(8, "big"),
                b"\x02\x01a\x80\x7f" + (65536).to_bytes(8, "big"),
                b"\x81\x01\xff", b"\x88\x03\x03\xe8\xff", b"\xc1\x00", b"\x83\x00",
                b"\x81\x80", b"\x09\x01a", b"\x89\x7e", b"\x88\x01x", b"\x80\x00",
                b"\x81\x7e\x00\x01",
            ]
            self.wfile.write(cases[mode-5])
            close = 1009 if mode < 7 else 1007 if mode < 9 else 1002
            assert read() == (136, close.to_bytes(2, "big"))
        checked.add(mode)


if __name__ == "__main__":
    checked = set()
    with ThreadingHTTPServer(("127.0.0.1", 0), Peer) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        subprocess.run([sys.argv[1], str(server.server_port)], timeout=15, check=True)
        server.shutdown()
    assert checked == set(range(4, 16)), checked
