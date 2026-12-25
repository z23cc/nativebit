"""Let a packaged Linux app update itself and restart, from a signed release in a folder instead of a server."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

import nativebit
import package_app

MAIN = r'''
///|
#borrow(name, out)
extern "C" fn read(name : Bytes, out : Bytes) -> Int32 = "nb_test_release"

///|
fn main {
  run() catch { e => { println(@debug.to_string(e)); @env.exit(1) } }
}

///|
fn run() -> Unit raise {
  let host = @app.Counter::load(platform="linux").host()
  let d = host.driver()
  let send : @http.Send = (_, call, receive) => {
    let (_, leaf) = call.url.rev_split_once("/").unwrap()
    let out = Bytes::make(100000000, 0)
    let n = read(@utf8.encode(leaf.to_owned() + "\u0000"), out)
    receive(Data(0UL, Head(200, [])))
    let mut at = 0
    while at < n {
      let end = if n - at < 65536 { n } else { at + 65536 }
      receive(Data(0UL, Chunk(out[at:end].to_owned())))
      at = end
    }
    receive(End(Ok(())))
    Ok(() => ())
  }
  guard @updates.desktop(d, d.root_scope(), send) is Ok(client) else { fail("not packaged") }
  let mut asked = false
  let mut sent = false
  let mut turns = 0
  @gtk.run_signal_windows(
    m => m.open(() => host, title="Update", width=300, height=200, primary=true, extended_packets=true) |> ignore,
    on_turn=m => {
      match client.state() {
        Nothing if !asked => { asked = true; client.check() }
        Available(_) => client.download()
        Ready(_) => if !sent { sent = true; guard client.install_and_restart(m) else { fail("install") } }
        // The new version leaves only after the frame that confirms it.
        Nothing => if d.accepted_frames() > 0 { turns += 1; if turns == 200 { m.request_quit() |> ignore } }
        Failed(e) => fail(@debug.to_string(e))
        _ => ()
      }
    },
  )
}
'''
STUB = r'''
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int32_t nb_test_release(uint8_t *name, uint8_t *out) {
  char path[4096];
  snprintf(path,sizeof path,"%s/%s",getenv("NB_TEST_RELEASE"),(char *)name);
  FILE *f=fopen(path,"rb");
  if (!f) return 0;
  int32_t n=(int32_t)fread(out,1,100000000,f);
  fclose(f);
  return n;
}
'''


def host(work):
    nativebit.build_linux_http(work)
    target = work / "_build/linux/host.o"
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(sys.argv[1], target)
    return target


with tempfile.TemporaryDirectory(prefix="nb update app ") as tmp:
    root = Path(tmp)
    env = dict(os.environ, NATIVEBIT_UPDATE_PASSPHRASE="only for this test")

    def cli(*args):
        return subprocess.check_output([sys.executable, "-B", nativebit.SDK / "scripts/nativebit.py", *args],
                                       cwd=root, env=env, text=True).strip()

    public = cli("update-keygen", "key.pem")
    project = root / "counter"
    nativebit.new(project, "counter")
    (project / "nativebit.json").write_text(json.dumps(dict(format=1, app=dict(identifier="org.example.counter"),
        updates=dict(feed="https://example.org/latest.json", publicKey=public))))
    (project / "linux/main.mbt").write_text(MAIN)
    (project / "linux/release.c").write_text(STUB)
    package = project / "linux/moon.pkg"
    package.write_text(package.read_text().replace("import {", """import {
  "moonbitlang/core/encoding/utf8",
  "z23cc/nativebit/http",
  "z23cc/nativebit/platform/updates",""", 1).replace('  "z23cc/nativebit/engine",\n', "").replace(
        "options(", 'options(\n  "native-stub": [ "release.c" ],', 1))
    module = project / "moon.mod"
    original = module.read_text()
    names = {}
    for version in ("1.0.0", "1.1.0"):
        module.write_text(nativebit.re.sub(r'(?m)^version = "[^"]*"', f'version = "{version}"', original))
        assert version in module.read_text()
        with patch("nativebit.build_linux_host", host):
            package_app.package(project, "linux", root / version)
        names[version] = root / version / "counter-linux-x64.tar.gz"
    release = root / "release"
    release.mkdir()
    cli("update-archive", names["1.1.0"], release / "counter-1.1.0.zip")
    cli("update-manifest", release / "counter-1.1.0.zip", "--key", "key.pem", "--out", release / "latest.json")
    for backend in sys.argv[2:]:
        apps = root / backend
        apps.mkdir()
        package_app.tarfile.open(names["1.0.0"]).extractall(apps, filter="data")
        live = (apps / "counter").rename(apps / "My Counter")
        prefix = ["dbus-run-session", "--", *(["xvfb-run", "-a"] if backend == "x11" else [])]
        done = subprocess.run([*prefix, live / "counter"], timeout=60, text=True, capture_output=True,
                              env=dict(os.environ, GDK_BACKEND=backend, NB_TEST_RELEASE=str(release)))
        assert done.returncode == 0 and "NativeBit:" not in done.stderr, (done.stdout, done.stderr)
        version = (live / "nativebit.info").read_bytes().decode("utf-16-le").split("\0")[1]
        assert version == "1.1.0", (version, done.stdout, done.stderr)
        assert [p.name for p in apps.iterdir()] == ["My Counter"], list(apps.iterdir())
        assert not (live / ".nb-update").exists()
        print("LINUX_UPDATE_APP_PASS", backend)
