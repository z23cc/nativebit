#!/usr/bin/python3
import json
import os
from pathlib import Path
import signal
import sys


def receive():
    header = sys.stdin.buffer.readline()
    name, length = header.split(b":", 1)
    assert name.lower() == b"content-length" and header.endswith(b"\r\n")
    assert sys.stdin.buffer.readline() == b"\r\n"
    body = sys.stdin.buffer.read(int(length))
    assert len(body) == int(length)
    json.loads(body.decode("utf-8"))
    return body


def frame(body):
    return b"Content-Length: %d\r\n\r\n" % len(body) + body


signal.alarm(10)
assert sys.argv[1:] == ["--stdio"]
assert Path.cwd() == Path(__file__).resolve().parent
first = receive()
method = json.loads(first)["method"]
if method == "malformed":
    os.write(1, b"Content-Length: invalid\r\n\r\n")
elif method == "oversized":
    os.write(1, b"Content-Length: 8388609\r\n\r\n")
else:
    second = frame(receive())
    split = second.index("界".encode()) + 1
    os.write(1, frame(first) + second[:split])
    third = receive()
    sys.stdout.buffer.write(second[split:] + frame(third))
    sys.stdout.buffer.flush()

# Keep the pipe open so EOF cannot masquerade as rejection of a bad header.
sys.stdin.buffer.read(1)
