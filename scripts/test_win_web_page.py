"""The CI-only paired WebPage test. Use an ephemeral loopback TLS identity."""
from build_windows_host import cl_flags
import base64
import hashlib
import http.server
from contextlib import ExitStack, contextmanager, nullcontext
import os
from pathlib import Path
from package_app import stage_loader
import time
import ssl
import subprocess
import sys
import tempfile
import threading
from local_server import LocalServer
import web_files
from webview2_fixture import fetch_loader, install_runtime, ROOT

hits = []
posts = []
other_origin = ""
class Site(http.server.BaseHTTPRequestHandler):
    def handle(self):
        # A browser may open a socket and leave it, or refuse the certificate.
        try:
            super().handle()
        except (ConnectionResetError, ssl.SSLError):
            self.close_connection=True

    def do_POST(self):
        posts.append((self.path, self.rfile.read(int(self.headers.get("Content-Length", 0)))))
        if self.path in ("/post-hop", "/post307"):
            self.send_response(303 if self.path=="/post-hop" else 307)
            self.send_header("Location", "/posted" if self.path=="/post-hop" else "/body")
            self.end_headers()
            return
        self.do_GET()

    def do_GET(self):
        hits.append(self.path)
        web_files.step(self.path)
        if self.path.startswith("/d/"):
            return web_files.send(self, self.path[3:])
        if self.path.startswith("/h/"):
            return web_files.note(self, self.path[3:])
        delay=int(self.path.partition("?wait=")[2] or 0)/1000 if self.path.startswith("/state/") else 0
        if self.path.startswith(("/state/c/", "/state/pending", "/state/third", "/state/stop")):
            time.sleep(delay)
            delay=0
        if self.path=="/image":
            time.sleep(2)
        # "/either" has no content for a script of the page, and drops the document itself.
        either=204 if self.headers.get("Sec-Fetch-Dest")!="document" else 0
        status={"/empty":204,"/cleared":205,"/either":either}.get(self.path,200)
        if self.path in ("/reset","/NO-reset") or not status:
            self.close_connection=True
            return
        if self.path in ("/jump", "/yes", "/state-redirect", "/to-empty"):
            self.send_response(302)
            self.send_header("Location", {"/jump":"/deny","/yes":"/ok","/to-empty":"/empty"}.get(self.path,"/state/next"))
            self.end_headers()
            return
        body = {
            "/frame": f"<iframe src='{other_origin}/child'></iframe>",
            "/child": """<body style='height:120px' onclick="top.location='/state/frame?wait=400'">go""",
            "/slow": "<img src='/image'>",
            "/base": """<body><script>
setTimeout(()=>location.hash='one',350);
setTimeout(()=>history.pushState({},'', '/changed'),810)
</script>""",
            "/guide": """<!doctype html><title>Coast</title>
<style>body{margin:0;background:#f6eee1;color:#163d38;font:15px 'Segoe UI'}
header{box-sizing:border-box;height:96px;padding:18px 32px;background:#21675c;color:white}
h1{margin:3px 0;font-size:25px}section{padding:17px 32px}strong{font-size:21px}
small{font-weight:600;letter-spacing:2px}button{background:#21675c;color:white;border:none;
padding:8px 18px;border-radius:18px;font-weight:bold}</style>
<header><small>FIELD NOTES &nbsp; / &nbsp; 07</small><h1>At the shoreline</h1></header>
<section><strong>Low tide</strong><p>12:40 pm &nbsp; / &nbsp; 0.6 m</p>
<button>Read more</button></section>""",
            "/home": "<title>HOME</title><style>html{background:#125476}</style>",
            "/a": "<title>A</title>",
            "/script": """<title>Before</title><body onload="fetch('/beacon/load'+location.search)">
<script>document.title='Changed';fetch('/beacon/head'+location.search)</script>
<iframe srcdoc="<script>fetch('/beacon/frame'+parent.location.search)</script>"></iframe>""",
            "/ok": "<title>OK</title><style>html{background:#966028}</style>",
            "/link": "<a href='/ok'>Next</a><script>setTimeout(()=>document.links[0].click(),200)</script>",
            "/setup": """<style>html{background:#32745c}</style><script>
navigator.serviceWorker.register('/sw.js').then(()=>navigator.serviceWorker.ready).then(()=>{
const go=()=>{document.title='controlled';setTimeout(()=>location='/worker',450)};
if (navigator.serviceWorker.controller) go(); else navigator.serviceWorker.oncontrollerchange=go;
}).catch(e=>document.title='error '+e)</script>""",
            "/sw.js": """self.addEventListener('activate',e=>e.waitUntil(clients.claim()));
self.addEventListener('fetch',e=>{if(new URL(e.request.url).pathname==='/worker')
e.respondWith(new Response('<title>WORKER</title><style>html{background:#694481}</style>',{headers:{'Content-Type':'text/html'}}))})""",
        }.get(self.path if not self.path.startswith("/script?") else "/script","<title>POST</title>" if self.command=="POST" else "<body>page").encode()
        if status!=200:
            body=b""
        self.send_response(status)
        if self.path=="/attachment":
            self.send_header("Content-Disposition", "attachment")
        self.send_header("Content-Type", {"/sw.js":"text/javascript","/file":"application/octet-stream"}.get(self.path,"text/html"))
        self.send_header("Cache-Control", "max-age=600" if self.path=="/cached" else "no-store")
        self.send_header("Content-Length",str(len(body)))
        self.end_headers()
        if delay:
            self.wfile.flush()
            time.sleep(delay)
        self.wfile.write(body)

FILES=["file-"+name for name in ("names","pieces","broken","cancel","closed","exit","places","four","links")]

def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)

def require_runner():
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("NB_RUNNER_ENVIRONMENT") != "github-hosted":
        raise RuntimeError("requires a disposable GitHub-hosted Windows runner")


@contextmanager
def trust_fixture(cert):
    require_runner()
    der=ssl.PEM_cert_to_DER_cert(cert.read_text())
    cert=cert.with_suffix(".cer")
    cert.write_bytes(der)
    thumb=hashlib.sha1(der, usedforsecurity=False).hexdigest()
    def store(action):
        script = """
        $ErrorActionPreference = 'Stop'
        $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('Root','LocalMachine')
        $store.Open('ReadWrite')
        try {
            $found = $store.Certificates.Find('FindByThumbprint',$env:NB_THUMB,$false)
            """ + action + """
        } finally { $store.Close() }
        """
        run("powershell.exe","-NoProfile","-NonInteractive","-Command",script,
            env=dict(os.environ,NB_TEST_CERT=str(cert),NB_THUMB=thumb))
    store("if ($found.Count) {throw 'existing certificate'}")
    try:
        store("""
            $leaf=[System.Security.Cryptography.X509Certificates.X509Certificate2]::new($env:NB_TEST_CERT)
            if ($leaf.Thumbprint -ne $env:NB_THUMB) {throw 'unexpected leaf'}
            $store.Add($leaf)
        """)
        store("if ($found.Count -ne 1) {throw 'certificate not installed'}")
        yield
    finally:
        store("foreach ($leaf in $found) {$store.Remove($leaf)}")
        store("if ($found.Count) {throw 'certificate still installed'}")
        print("Removed and checked loopback leaf", thumb)


def pin(key):
    der=run("openssl","pkey","-in",key,"-pubout","-outform","DER",stdout=subprocess.PIPE).stdout
    return "--ignore-certificate-errors-spki-list="+base64.b64encode(hashlib.sha256(der).digest()).decode()


def main():
    global other_origin
    require_runner()
    env=dict(os.environ, MOON_CC="cl")
    picture=ROOT/"platform/windows/native/tests/test_win_web_picture.cpp"
    run("cl",*cl_flags(picture),"/Iplatform/windows/native","/Fo_build/windows/page_picture.obj",str(picture))
    run("moon", "build", "--target", "native", "--release", "--deny-warn", "tests/page_win",env=env)
    exe, = (ROOT/"_build/native/release/build").rglob("page_win.exe")
    run("mt.exe","-nologo","-manifest","platform/windows/native/views.manifest",f"-outputresource:{exe};#1")
    with tempfile.TemporaryDirectory() as tmp, LocalServer(Site) as server, LocalServer(Site) as second, ExitStack() as stack:
        out=Path(tmp)
        fetch_loader(out)
        dll=out/"WebView2Loader.dll"
        damaged=out/"damaged.dll"
        data=bytearray(dll.read_bytes())
        data[2048]^=1
        damaged.write_bytes(data)
        try:
            stage_loader(exe.parent,damaged)
        except ValueError as error:
            assert "signature" in str(error)
        else:
            raise AssertionError("packaged a corrupt loader")
        stage_loader(exe.parent,dll)
        import ctypes
        version=ctypes.c_wchar_p()
        runtime=ctypes.WinDLL(str(exe.parent/dll.name))
        query=runtime.GetAvailableCoreWebView2BrowserVersionString
        if query(None,ctypes.byref(version))!=0:
            install_runtime(out)
            assert query(None,ctypes.byref(version))==0
        print("RUNTIME",version.value)
        cert,key=out/"test.pem",out/"test.key"
        run("openssl","req","-x509","-newkey","rsa:2048","-nodes","-keyout",key,"-out",cert,
            "-days","1","-subj","/CN=127.0.0.1","-addext","subjectAltName=IP:127.0.0.1,DNS:localhost",
            "-addext","basicConstraints=critical,CA:FALSE","-addext","extendedKeyUsage=serverAuth",stderr=subprocess.DEVNULL)
        folder=out/"files"
        folder.mkdir()
        env["NB_PAGE_FOLDER"]=str(folder)
        env["NB_TEST_ORIGIN"]=f"https://127.0.0.1:{server.server_port}"
        tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert,key)
        other_origin=f"https://127.0.0.1:{second.server_port}"
        for site in (server,second):
            # Shake hands in the thread of the connection, so that an unused one holds up nothing.
            site.socket=tls.wrap_socket(site.socket,server_side=True,do_handshake_on_connect=False)
            threading.Thread(target=site.serve_forever,daemon=True).start()
            stack.callback(site.shutdown)
        def check(mode, flags=None):
            print("MODE",mode,flush=True)
            child=env.copy()
            child.pop("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS",None)
            if flags:
                child["WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS"]=flags
            # Another port is another origin of the same site. A commit race needs another site.
            other=other_origin.replace("127.0.0.1","localhost") if mode=="commit" else other_origin
            proc=subprocess.run([exe,env["NB_TEST_ORIGIN"],mode,other],timeout=80,env=child,
                                stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            print(proc.stdout.decode(errors="replace"),flush=True)
            return proc.stdout if not proc.returncode and b"WIN_WEB_PAGE_PASS" in proc.stdout else b""
        other=out/"other.key"
        run("openssl","genrsa","-out",other,"2048",stderr=subprocess.DEVNULL)
        assert b"TLS_REJECTED" in check("wrong",pin(other)) and not hits
        pinned=check("pin",pin(key))
        if b"TLS_CONTROLLED" in pinned:
            assert "/sw.js" in hits
            flags=pin(key)
        else:
            assert b"TLS_REJECTED" in pinned and not hits
            # Runtime 158 rejected even the matching SPKI for this loopback leaf.
            flags=None
        print("SPKI controlled",bool(flags),flush=True)
        failures=[]
        with nullcontext() if flags else trust_fixture(cert):
            if not flags:
                assert b"TLS_CONTROLLED" in check("pin") and "/sw.js" in hits
            for mode in ["picture","replace","basic","nothing","forms","close","stop","held","history","inline","commit","start","body","reset","same","frame","allow","refuse","timeout","unmount","scripts","still","evaluate","headers","swipe",*FILES,*os.environ.get("NB_PAGE_SEEDS","1 6 10 13 14 23 25 27").split()]:
                if not check(mode,flags):
                    failures.append(mode)
                if mode in FILES:
                    # Nothing may stay behind when the process has gone either.
                    time.sleep(1)
                    left=sorted(str(p.relative_to(folder)) for p in folder.rglob("*"))
                    print("LEFT",mode,left,"DOWNLOADS",sorted(p.name for p in (Path.home()/"Downloads").glob("*")),flush=True)
                    # Two files of somebody else, which must stay.
                    theirs={str(Path("file-places")/name) for name in ("late.nbpart","old.nbpart")}
                    if any(("nbpart" in p or "crdownload" in p) and p not in theirs for p in left):
                        failures.append(mode+" left a part")
            # In the profile of the application, where a kept answer would hold for the next run.
            for i in range(2):
                if b"PERMISSION 7" not in check("file-again",flags):
                    failures.append(f"file-again {i}")
        assert not failures,failures
        # The bytes of a link that asks for a download are on their way before WebView2 tells anyone.
        assert not [x for x in hits if x.startswith("/d/NO-page")],hits
        assert not {"/NO-reset","/deny","/worker","/close","/stop","/held"}.intersection(hits),hits
        for part in ("head","load","frame"):
            assert f"/beacon/{part}?scripts" in hits and f"/beacon/{part}?still" not in hits,hits
        assert ("/body",b"x=body") in posts and "/posted" in hits,posts

if __name__=="__main__":
    # The console of a Windows runner cannot print every character that a page answers with.
    sys.stdout.reconfigure(errors="backslashreplace")
    main()
