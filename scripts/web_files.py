"""Downloads and request headers for the web page tests of both desktops.

/d/<mode>?<key> is one file. /h/<part>?<key> is noted with the headers it came with.
"""

import json
import ssl
import threading

steps = {}
seen = {}
BIG = 300_000
NAMES = ['../../x', 'CON.txt', 'y' * 5000 + '.pdf', '.hidden', '..', 'a<b>:c.txt. ']


def step(path):
    """A file in pieces goes on by one piece."""
    key = path.partition("?step=")[2]
    if key:
        steps.setdefault(key, threading.Semaphore(0)).release()


def send(self, path):
    """Answer a request of either test server."""
    mode, _, key = path.partition("?")
    if mode == "frame":
        data = f'<title>Frame</title><iframe src="/d/name?0&{key}"></iframe>'.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        return
    if mode in ("hop", "hop-no"):
        self.send_response(302)
        self.send_header("Location", "/d/NO-hop" if mode == "hop-no" else f"/d/name?0&{key}")
        self.end_headers()
        return
    slow = mode in ("pieces", "broken", "broken-tag")
    data = b"new " * (BIG // 4) if slow else b"new"
    self.send_response(404 if mode == "missing" else 200)
    self.send_header("Content-Type", "application/zip" if mode == "type" else "text/html")
    self.send_header("Content-Length", str(len(data)))
    if mode == "broken-tag":
        self.send_header("ETag", '"one"')
        self.send_header("Last-Modified", "Mon, 01 Jan 2024 00:00:00 GMT")
    if mode == "name":
        self.send_header("Content-Disposition", f'attachment; filename="{NAMES[int(key.split("&")[0])]}"')
    elif mode != "type":
        self.send_header("Content-Disposition", "attachment")
    self.end_headers()
    turn = steps.setdefault(key, threading.Semaphore(0))
    third = len(data) // 3 if slow else len(data)
    try:
        for i in range(0, len(data), third):
            if i:
                turn.acquire(timeout=20)
                if mode != "pieces":
                    self.close_connection = True
                    return
            self.wfile.write(data[i:i + third])
            self.wfile.flush()
    except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
        self.close_connection = True


def note(self, path):
    """/h/hop?key@host@host goes to the first host, and from there to the next."""
    part, _, rest = path.partition("?")
    key, *hosts = rest.split("@")
    log = seen.setdefault(key, [])
    kind, data = "text/html", b"x"
    if part == "seen":
        kind, data = "application/json", json.dumps(log).encode()
    else:
        log.append(f"{self.headers['Host']} {part} {self.headers.get('X-Probe')} {self.headers.get('Authorization')}")
    if part == "hop":
        self.send_response(302)
        self.send_header("Location", f"https://{hosts[0]}/h/" + (f"hop?{key}@{hosts[1]}" if hosts[1:] else f"page?{key}"))
        self.send_header("Content-Length", "0")
        self.end_headers()
        return
    if part == "page":
        data = f"""<title>Headers</title><img src="/h/image?{key}"><iframe src="/h/frame?{key}"></iframe>
        <script>fetch('/h/script?{key}').then(()=>document.title='Loaded')</script>""".encode()
    self.send_response(200)
    self.send_header("Content-Type", kind)
    # A page that may be kept: a reload has to ask again all the same.
    self.send_header("Cache-Control", "max-age=600" if part == "page" else "no-store")
    self.send_header("Content-Length", str(len(data)))
    self.end_headers()
    self.wfile.write(data)
