#!/usr/bin/python3
"""Local stdio peer for mounted editor timing tests. All files are in a temporary project."""

import json
from pathlib import Path
import sys
import time


def send(**message):
    body = json.dumps(dict(message, jsonrpc="2.0")).encode()
    sys.stdout.buffer.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    sys.stdout.buffer.flush()


def wait_for(path):
    deadline = time.monotonic() + 6
    while not Path(path).exists():
        if time.monotonic() > deadline:
            raise TimeoutError(path)
        time.sleep(0.01)


mode = Path("mode").read_text()
stream = sys.stdin.buffer
while True:
    line = stream.readline()
    if not line:
        break
    size = int(line.split(b":")[1])
    assert stream.readline() == b"\r\n"
    request = json.loads(stream.read(size))
    method = request["method"]
    if method == "initialize":
        send(id=1, result={"capabilities": {"documentSymbolProvider": True}})
    elif method == "textDocument/didChange":
        uri = request["params"]["textDocument"]["uri"]
        send(method="textDocument/publishDiagnostics", params={"uri": uri, "diagnostics": []})
    elif method == "textDocument/documentSymbol":
        send(id=request["id"], result=[])
        if mode == "exit":
            wait_for("release")
            break
    elif method == "textDocument/definition":
        Path("sent").touch()
        wait_for("release")
        start = {"line": 0, "character": 0}
        span = {"start": start, "end": {"line": 0, "character": 11}}
        send(id=request["id"], result=[{"uri": uri, "range": span}])
        # The diagnostic is a barrier after the delayed response, even if cancelled.
        send(method="textDocument/publishDiagnostics", params={
            "uri": uri, "diagnostics": [{"range": span, "message": "Definition processed"}]})
    elif method == "textDocument/hover":
        send(id=request["id"], result={"contents": "fn newer()"})
    elif method == "textDocument/completion":
        if request["id"] == 2:
            Path("sent").touch()
            if mode != "find":
                continue
            wait_for("release")
        send(id=request["id"], result=[{"label": "project_answer"}])
        Path("responded").touch()
