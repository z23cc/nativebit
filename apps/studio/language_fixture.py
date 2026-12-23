#!/usr/bin/python3
"""Local stdio peer for mounted editor timing tests. All files are in a temporary project."""

import json
import os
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
seen = set()
stream = sys.stdin.buffer
while True:
    line = stream.readline()
    if not line:
        break
    size = int(line.split(b":")[1])
    assert stream.readline() == b"\r\n"
    request = json.loads(stream.read(size))
    method = request["method"]
    if mode == "workspace" and method in ("textDocument/didOpen", "textDocument/didChange"):
        params = request["params"]
        doc = params["textDocument"]
        text = doc["text"] if method.endswith("didOpen") else params["contentChanges"][0]["text"]
        seen.add((doc["uri"].rsplit("/", 1)[1], text))
    if method == "initialize":
        send(id=1, result={"capabilities": {"documentSymbolProvider": True}})
    elif method == "textDocument/didChange":
        uri = request["params"]["textDocument"]["uri"]
        send(method="textDocument/publishDiagnostics", params={"uri": uri, "diagnostics": []})
    elif method == "textDocument/documentSymbol":
        send(id=request["id"], result=[])
        if mode == "workspace" and Path("same-range").exists():
            span = {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}
            issue = {"range": span, "severity": 1, "code": "E4014", "message": "Same range"}
            for path, _ in sorted(seen):
                if path != "draft.mbt":
                    target = uri.rsplit("/", 1)[0] + "/" + path
                    send(method="textDocument/publishDiagnostics", params={"uri": target, "diagnostics": [issue]})
        if mode == "late_problems":
            assert request["id"] == 0
            sibling = uri.rsplit("/", 1)[0] + "/lib.mbt"
            span = {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 11}}
            # The verification peer can replay both batches after a restart.
            wait_for("publish")
            for target, message in [(sibling, "Sibling error"), (uri, "Draft error")]:
                issue = {"range": span, "severity": 1, "code": "E4014", "message": message}
                send(method="textDocument/publishDiagnostics", params={"uri": target, "diagnostics": [issue]})
            for target, marker in [(uri, "clear_draft"), (sibling, "clear_sibling")]:
                wait_for(marker)
                send(method="textDocument/publishDiagnostics", params={"uri": target, "diagnostics": []})
        if mode == "exit":
            wait_for("release")
            break
    elif method == "$/cancelRequest" and mode == "symbols":
        Path("cancelled").touch()
    elif method == "workspace/symbol":
        query = request["params"]["query"]
        if query == "a":
            Path("sent").touch()
            wait_for("release")
        name = {"a": "abandoned", "ab": "about"}.get(query)
        span = {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 12}}
        # Preserve the client's project URI spelling (e.g. /tmp vs /private/tmp).
        location = {"uri": uri.rsplit("/", 1)[0] + "/lib.mbt", "range": span}
        send(id=request["id"], result=[{"name": "pub fn " + name, "location": location}] if name else [])
    elif method == "textDocument/definition":
        if mode == "workspace":
            uri = request["params"]["textDocument"]["uri"]
        Path("sent").touch()
        wait_for("release")
        start = {"line": 0, "character": 0}
        span = {"start": start, "end": {"line": 0, "character": 11}}
        send(id=request["id"], result=[{"uri": uri, "range": span}])
        # The diagnostic is a barrier after the delayed response, even if cancelled.
        send(method="textDocument/publishDiagnostics", params={
            "uri": uri, "diagnostics": [{"range": span, "message": "Definition processed"}]})
    elif method == "textDocument/hover":
        if mode == "workspace":
            target = request["params"]["textDocument"]["uri"].rsplit("/", 1)[1]
            snapshot = json.dumps([str(os.getpid()), target, sorted(seen)], separators=(",", ":"))
            send(id=request["id"], result={"contents": snapshot})
            continue
        send(id=request["id"], result={"contents": "fn newer()"})
    elif method == "textDocument/completion":
        if request["id"] == 2:
            Path("sent").touch()
            if mode != "find":
                continue
            wait_for("release")
        send(id=request["id"], result=[{"label": "project_answer"}])
        Path("responded").touch()
    elif method == "textDocument/codeAction" and mode == "fix_error":
        if Path("failed").exists():
            send(id=request["id"], result=[])
        else:
            Path("failed").touch()
            send(id=request["id"], error={"code": -32801, "message": "Content modified"})
