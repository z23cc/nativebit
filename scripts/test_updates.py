import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

CLI = Path(__file__).with_name("nativebit.py").resolve()


@unittest.skipUnless(sys.platform == "win32", "Windows running EXE replacement")
class AWindowsUpdates(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.binary = Path(work.name) / "sample.exe"
        subprocess.run(["cl", "/nologo", "/O2", "/utf-8", CLI.with_name("test_update_win.c"),
                        f"/Fe{cls.binary}"], cwd=work.name, check=True)

        import shutil
        folder = cls.binary.parent
        shutil.copy2(cls.binary,folder / "proof.exe")
        incoming = cls.binary.read_bytes()+b"proof"
        (folder / "incoming.exe").write_bytes(incoming)
        subprocess.run([folder / "proof.exe","proof"],cwd=folder,check=True,timeout=15)
        if (folder/"proof.exe").read_bytes()!=incoming or (folder/"previous.exe").read_bytes()!=cls.binary.read_bytes():
            raise AssertionError("live exchange failed")

    def setUp(self):
        import updates, bundle, shutil
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name) / "install space"
        self.root.mkdir()
        self.live = self.root / "sample.exe"
        self.events = self.root / "events"
        self.source = self.root / "source"
        self.source.mkdir()
        self.next = self.source / "sample.exe"
        self.settings = dict(feed="https://example.org/feed", publicKey="04"+"00"*64)
        self.app = dict(name="App", version="1.0.0", build="1", identifier="dev.nativebit.sample")
        shutil.copy2(self.binary,self.live)
        updates.embed(self.root,"sample","windows",dict(app=self.app,updates=self.settings))
        shutil.copy2(self.binary,self.next)
        folder = self.source / "resources"
        (folder / "icons").mkdir(parents=True)
        (folder / "icons/star.txt").write_bytes(b"star")
        # The program loads this file as an application loads the one of WebView2.
        self.dll = Path(os.environ["SystemRoot"]) / "System32/version.dll"
        shutil.copyfile(self.dll,folder / "WebView2Loader.dll")
        self.folder = bundle.content_name(bundle.files(folder))
        folder.rename(self.source / self.folder)
        updates.embed(self.source,"sample","windows",
                      dict(app=dict(self.app,version="2.10.0"),updates=self.settings),folder=self.folder)
        release = self.source / "release.zip"
        updates.archive(self.next,release)
        self.data=release.read_bytes()

    def start(self, *args, status=0):
        result = subprocess.run([self.live,*args],cwd=self.root,timeout=25,
                                input=hashlib.sha256(self.data).digest()+self.data,capture_output=True)
        self.assertEqual(result.returncode,status,(result.stdout,result.stderr))

    def wait(self, text):
        import time
        for _ in range(400):
            if self.events.exists() and self.events.read_text()==text and not list(self.root.glob(".nb-update-*")):
                # A relaunched process may still have the mapped image open.
                try:
                    self.live.touch()
                    return
                except PermissionError:
                    pass
            time.sleep(.025)
        self.fail((self.events.read_text() if self.events.exists() else "no events",list(self.root.iterdir())))

    def test_signed_install_requires_a_valid_signature(self):
        code = subprocess.call([self.live,"signer"],cwd=self.root,timeout=20,
                               env=dict(os.environ, TEST_SIGNED_PROGRAM=sys.executable))
        if code==33:
            self.skipTest("runner's Python is not Authenticode signed and trusted")
        self.assertEqual(code,0)

    def test_restart(self):
        (self.root/"frame").touch()
        self.start("restart")
        self.wait("closed\nnew\n")
        self.assertEqual(self.live.read_bytes(),self.next.read_bytes())

    def test_old_loader_in_use(self):
        import updates, bundle, shutil
        old = self.root / "old"
        old.mkdir()
        shutil.copyfile(self.dll,old / "WebView2Loader.dll")
        name = bundle.content_name(bundle.files(old))
        old = old.rename(self.root / name)
        updates.embed(self.root,"sample","windows",dict(app=self.app,updates=self.settings),folder=name)
        (self.root/"frame").touch()
        self.start("restart")
        self.wait("closed\nnew\n")
        self.assertEqual((self.root/self.folder/"WebView2Loader.dll").read_bytes(),self.dll.read_bytes())
        self.assertFalse(old.exists())

    def test_timeout_and_floor(self):
        (self.root/"hang").touch()
        self.live.with_suffix(".exe.nb-rollback").write_bytes(b"2.11.0")
        self.start("restart")
        self.wait("closed\nnew\n2.11.0\n")

    def test_early_exit(self):
        self.start("restart")
        self.wait("closed\nnew\n2.10.0\n")

    def test_blocked_restore_keeps_running(self):
        self.start("quit")
        self.start(status=17)
        self.start(status=17)
        old, = self.root.glob(".nb-update-*/!old-*.exe")
        with old.open("rb"):
            self.start(status=17)
        self.assertEqual(self.events.read_text(), "new\nnew\nnew\n")

    def test_failed_start_counter_keeps_running(self):
        self.start("quit")
        (self.root/"full-disk").touch()
        self.start(status=17)
        self.assertEqual(self.events.read_text(), "new\n")

    def test_on_quit_third_start(self):
        self.start("quit")
        self.assertFalse(self.events.exists())
        self.start(status=17)
        self.start(status=17)
        self.start()
        self.wait("new\nnew\n2.10.0\n")

    def test_expired(self):
        self.start("expired")
        self.wait("closed\nold\n")

    def test_existing_assets(self):
        import shutil
        tree = self.root / self.folder
        shutil.copytree(self.source / self.folder,tree)
        star = tree/"icons/star.txt"
        star.write_bytes(b"bad!")
        self.start("bad")
        self.assertEqual(star.read_bytes(),b"bad!")
        star.write_bytes(b"star")
        inode = star.stat().st_ino
        self.start("quit")
        (self.root/"confirm").touch()
        self.start()
        self.wait("new\n")
        self.assertEqual(star.stat().st_ino,inode)

    def test_embedded_metadata(self):
        with zipfile.ZipFile(self.source/"release.zip") as z:
            with zipfile.ZipFile(self.source/"different.zip","w") as out:
                for name in z.namelist():
                    data=z.read(name)
                    out.writestr(name, data.replace(b"2.10.0",b"2.20.0") if name=="nativebit.update" else data)
        self.data=(self.source/"different.zip").read_bytes()
        self.start("bad")


class UpdateAuthorTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.secret = "private credentials example"
        self.env = dict(os.environ, NATIVEBIT_UPDATE_PASSPHRASE=self.secret)

    def run_cli(self, *args, ok=True):
        result = subprocess.run([sys.executable, "-B", CLI, *args], env=self.env,
                                cwd=self.root, capture_output=True, text=True)
        self.assertNotIn(self.secret, result.stdout + result.stderr)
        self.assertNotIn("PRIVATE KEY", result.stdout + result.stderr)
        self.assertEqual(result.returncode == 0, ok, result.stderr)
        return result.stdout.strip() if ok else result.stderr

    def test_private_key_boundary(self):
        project = self.root / "project"
        project.mkdir()
        (project / ".git").write_text("gitdir: elsewhere")
        self.run_cli("update-keygen", project / "secret", ok=False)
        self.assertFalse((project / "secret").exists())
        public = self.run_cli("update-keygen", "sign.pem")
        self.assertRegex(public, r"^04[0-9a-f]{128}$")
        key = self.root / "sign.pem"
        self.assertTrue(key.read_bytes().startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----"))
        self.run_cli("update-keygen", key, ok=False)
        if os.name != "nt":
            self.assertEqual(key.stat().st_mode & 0o077, 0)

    def test_sign_exact_manifest_bytes(self):
        self.run_cli("update-keygen", "key")
        archive = self.root / "app.zip"
        with zipfile.ZipFile(archive, "x") as z:
            z.writestr("nativebit.update", json.dumps(dict(
                identifier="example.test", version="1.2.3", target="windows-x64")))
            z.writestr("example.exe", b"fixture")
        self.run_cli("update-manifest", archive, "--key", "key", "--out", "latest.json")
        manifest = (self.root / "latest.json").read_bytes()
        self.assertFalse((self.root / "latest.json.sig").exists())
        header, manifest = manifest.split(b"\n", 1)
        self.assertEqual(len(header), 128)
        signature = bytes.fromhex(header.decode())
        self.assertEqual(len(signature), 64)
        data = json.loads(manifest)
        self.assertEqual(data["sha256"], hashlib.sha256(archive.read_bytes()).hexdigest())
        self.assertEqual(data["size"], archive.stat().st_size)
        self.assertNotIn("expires", data)
        self.run_cli("update-manifest", archive, "--key", "key", "--out", "key", ok=False)
        def integer(raw):
            value = raw.lstrip(b"\0")
            if value[0] >= 128:
                value = b"\0" + value
            return bytes([2, len(value)]) + value
        der = integer(signature[:32]) + integer(signature[32:])
        (self.root / "sig.der").write_bytes(bytes([48, len(der)]) + der)
        subprocess.run(["openssl", "pkey", "-in", "key", "-passin",
                        "env:NATIVEBIT_UPDATE_PASSPHRASE", "-pubout", "-out", "key.pub"],
                       cwd=self.root, env=self.env, check=True)
        for payload, valid in [(manifest, True), (manifest + b"\n", False)]:
            r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", "key.pub",
                                "-signature", "sig.der"], input=payload, cwd=self.root, capture_output=True)
            self.assertEqual(r.returncode == 0, valid)

    @unittest.skipUnless(sys.platform in ("win32", "darwin"), "desktop resource test")
    def test_packaged_settings_at_runtime(self):
        import package_app
        import updates
        from unittest.mock import patch
        settings = dict(feed="https://example.org/test/latest.json",
                        publicKey=self.run_cli("update-keygen", "private.pem"))
        app = dict(name="Sample", version="1.0.0", build="1", identifier="org.sample")
        probe = self.root / "reader.c"
        probe.write_text("""
#include <stdio.h>
#include <stdint.h>
int32_t nb_update_read(uint8_t *);
int main(void) {
    uint8_t buf[16384];
    int32_t len = nb_update_read(buf);
    if (len <= 0) return 1;
    fwrite(buf, 1, len, stdout);
    return 0;
}
""")
        stub = CLI.parents[1] / "packages/nativebit/platform/updates/verify.c"
        if sys.platform == "win32":
            exe = self.root / "Sample.exe"
            subprocess.run(["cl", "/nologo", "/FeSample.exe", probe, stub], cwd=self.root, check=True)
            updates.embed(self.root, "Sample", "windows", dict(app=app, updates=settings))
            self.assertFalse((self.root / "nativebit.info").exists())
            self.run_cli("update-archive", exe, "app.zip")
        else:
            raw = self.root / "raw"
            subprocess.run(["clang", "-Wall", "-Werror", probe, stub, "-o", raw], check=True)
            package_app.stage_macos(self.root, raw, "Sample", app)
            updates.embed(self.root, "Sample", "macos", dict(app=app, updates=settings))
            bundle = self.root / "Sample.app"
            exe = bundle / "Contents/MacOS/Sample"
            subprocess.run(["codesign", "-s", "-", "--force", bundle], check=True)
            self.run_cli("update-archive", bundle, "app.zip", ok=False)
            (bundle / "Contents/CodeResources").write_bytes(b"stapled")
            with patch("updates.subprocess.run") as verify:
                updates.archive(bundle, self.root / "app.zip")
                self.assertIn("--verify", verify.call_args.args[0])
        metadata = json.loads(subprocess.check_output([exe]))
        self.assertEqual(metadata["identifier"], app["identifier"])
        self.assertEqual(metadata["feed"], settings["feed"])
        self.assertEqual(metadata["publicKey"], settings["publicKey"])
        self.run_cli("update-manifest", "app.zip", "--key", "private.pem", "--out", "latest.json",
                     "--expires", "2000000000")
        with zipfile.ZipFile(self.root / "app.zip") as z:
            if sys.platform == "darwin":
                self.assertEqual(z.read("Contents/CodeResources"), b"stapled")
            self.assertTrue(all(i.compress_type == 0 for i in z.infolist()))
        manifest = json.loads((self.root / "latest.json").read_bytes()[129:])
        self.assertEqual(manifest["target"], metadata["target"])
        self.assertEqual(manifest["expires"], 2000000000)

    def test_feed_restrictions(self):
        import updates
        with self.assertRaisesRegex(ValueError, "P-256"):
            updates.config(dict(feed="https://example.org/feed", publicKey="04"+"00"*64), "1.2.3")
        for feed in ["http://example.org", "https://example.org/../app", "https://user@example.org/app",
                     "https://example.org/app?token", "https://example.org//app", "https://example.org/%2e"]:
            with self.assertRaises(ValueError):
                updates.config(dict(feed=feed, publicKey="04" + "aa"*64), "1.2.3")



@unittest.skipUnless(sys.platform == "linux", "Linux folder exchange")
class LinuxUpdates(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.binary = Path(work.name) / "sample"
        stub = Path(work.name) / "close.c"
        stub.write_text('#include <stdio.h>\nvoid nb_launch_close(void) { FILE *f=fopen("events","a"); fputs("closed\\n",f); fclose(f); }')
        subprocess.run(["cc", "-Wall", "-Wextra", "-Wno-unused-parameter", "-Werror", "-O2",
                        CLI.with_name("test_update_linux.c"), stub,
                        CLI.parents[1] / "packages/nativebit/platform/updates/verify.c",
                        "-o", cls.binary], check=True)

    def setUp(self):
        import shutil
        work = tempfile.TemporaryDirectory(prefix="nb update ")
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.apps = self.root / "apps"
        self.apps.mkdir()
        self.events = self.root / "events"
        first = self.package("1.0.0")
        shutil.copytree(first.parent / "sample", self.apps / "My App 中")
        self.live = self.apps / "My App 中"
        self.next = self.package("2.10.0")
        self.data = self.release(self.next)
        # Root ignores the permissions that these tests are about.
        self.user = {}
        if os.geteuid() == 0:
            self.user = dict(user=65534, group=65534, extra_groups=[])
            subprocess.run(["chown", "-R", "65534:65534", self.root], check=True)

    def package(self, version):
        import nativebit, package_app, shutil, updates
        stage = self.root / ("build-" + version) / "sample"
        (stage / "assets/icons").mkdir(parents=True)
        (stage / "assets/icons/star.txt").write_text(version[0])
        shutil.copy2(self.binary, stage / "sample")
        app = dict(name="Sample", version=version, build="1", identifier="dev.nativebit.sample")
        nativebit.write_info(stage, app)
        updates.embed(stage, "sample", "linux", dict(app=app, updates=dict(
            feed="https://example.org/feed", publicKey="04"+"00"*64)))
        package_app.linux_entries(stage, "sample", dict(app=app))
        archive = stage.parent / "sample-linux-x64.tar.gz"
        package_app.linux_archive(stage, archive)
        return archive

    def release(self, archive):
        import updates
        out = archive.with_name("release.zip")
        out.unlink(missing_ok=True)
        updates.archive(archive, out)
        return out.read_bytes()

    def start(self, *args, status=0, app=None, **env):
        run = subprocess.run([(app or self.live) / "sample", *args], cwd=self.root, timeout=20, capture_output=True,
                             input=hashlib.sha256(self.data).digest()+self.data if args else None,
                             env=dict(os.environ, **env), **self.user)
        if status is not None:
            self.assertEqual(run.returncode, status, run.stderr)
        return run

    def seen(self, *lines):
        # Nobody waits for an app that is opened again.
        import time
        text = "".join(x+"\n" for x in lines)
        for _ in range(200):
            found = self.events.read_text() if self.events.exists() else ""
            if found == text:
                return
            time.sleep(.01)
        self.assertEqual(found, text)

    def stages(self):
        return list(self.apps.glob(".nb-update-*"))

    def version(self, app=None):
        return (app or self.live).joinpath("assets/icons/star.txt").read_text()

    def test_restart(self):
        (self.root / "confirm").touch()
        (self.live / "assets/icons/old.txt").touch()
        self.live.chmod(0o750)
        self.start("restart")
        self.seen("closed", "new")
        self.assertEqual(self.stages(), [])
        self.assertEqual(self.version(), "2")
        self.assertFalse((self.live / "assets/icons/old.txt").exists())
        self.assertFalse((self.live / ".nb-update").exists())
        self.assertEqual(self.live.stat().st_mode & 0o777, 0o750)
        self.start()

    def test_failures_go_back(self):
        for file, version in (("hang", "2.10.0"), (None, "2.10.0")):
            if file:
                (self.root / file).touch()
            self.start("restart")
            self.seen("closed", "new", version)
            self.assertEqual((self.stages(), self.version()), ([], "1"))
            self.events.unlink()
            if file:
                (self.root / file).unlink()
        (self.live / ".nb-rollback").write_text("2.11.0")
        self.start("restart")
        self.seen("closed", "new", "2.11.0")

    def test_quit_and_third_start(self):
        self.start("quit")
        self.seen()
        self.start(status=17)
        self.start(status=17)
        self.start()
        self.seen("new", "new", "2.10.0")
        self.assertEqual((self.stages(), self.version()), ([], "1"))

    def test_quit_and_confirm(self):
        self.start("quit")
        (self.root / "confirm").touch()
        self.start()
        self.seen("new")
        self.assertEqual((self.stages(), self.version()), ([], "2"))

    def test_expired_and_refused(self):
        self.start("expired")
        self.seen("closed", "old")
        self.events.unlink()
        # The folder has moved away from the stage beside it.
        other = self.root / "elsewhere"
        other.mkdir()
        os.chown(other, self.root.stat().st_uid, -1)
        self.start("restart", RENAME_TO=str(other / "App"), REFUSED="1")
        self.seen("closed", *([] if self.emulated() else ["old"]))
        self.assertEqual((self.stages(), self.version(other / "App")), ([], "1"))

    def emulated(self):
        # Rosetta in Docker answers /proc/self/exe with the name at the start.
        import shutil
        app = self.root / "before"
        app.mkdir()
        shutil.copy2(self.binary, app / "sample")
        return subprocess.run([app / "sample", "where", self.root / "after"]).returncode != 0

    def test_renamed_between_download_and_install(self):
        (self.root / "confirm").touch()
        renamed = self.apps / "Renamed"
        if self.emulated():
            self.start("restart", RENAME_TO=str(renamed), REFUSED="1")
            self.assertEqual((self.stages(), self.version(renamed)), ([], "1"))
            self.skipTest("only a native run follows a renamed folder")
        self.start("restart", RENAME_TO=str(renamed))
        self.seen("closed", "new")
        self.assertEqual((self.stages(), self.version(renamed)), ([], "2"))

    def test_link_to_the_folder(self):
        (self.root / "confirm").touch()
        link = self.root / "current"
        link.symlink_to(self.live)
        self.start("restart", app=link)
        self.assertTrue(link.is_symlink())
        self.assertEqual(self.version(link), "2")

    def test_not_writable_before_the_download(self):
        self.addCleanup(self.apps.chmod, 0o755)
        for path in (self.apps, self.live):
            path.chmod(0o555)
            self.start("restart", status=3)
            path.chmod(0o755)
        self.start("restart", status=3, APPIMAGE="/x.AppImage", APPDIR=str(self.live))
        # Never replace a folder that holds more than the app.
        foreign = self.live / "letter.txt"
        foreign.write_text("mine")
        self.start("restart", status=3)
        self.assertEqual(foreign.read_text(), "mine")
        foreign.unlink()
        self.start("quit", APPDIR="/other")
        # The unconfirmed version cannot be replaced by a third one.
        self.start("restart", status=3)
        self.assertEqual(len(self.stages()), 1)

    def test_running_second_copy(self):
        self.start("quit")
        (self.root / "confirm").touch()
        old, = self.stages()
        held = subprocess.Popen([old / "app/sample", "hold"], cwd=self.root, stdout=subprocess.PIPE, **self.user)
        self.addCleanup(held.stdout.close)
        self.assertEqual(held.stdout.readline(), b"holding\n")
        # It cannot install over the version that replaced it either.
        self.start("restart", status=3, app=old / "app")
        self.start()
        self.assertEqual(self.stages(), [old])
        (self.root / "release").touch()
        self.assertEqual(held.wait(5), 0)
        self.start()
        self.assertEqual(self.stages(), [])

    def test_two_copies_quit_together(self):
        env = dict(os.environ, HOLD="1")
        first = subprocess.Popen([self.live / "sample", "quit"], cwd=self.root, stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, env=env, **self.user)
        self.addCleanup(first.stdout.close)
        first.stdin.write(hashlib.sha256(self.data).digest() + self.data)
        first.stdin.close()
        self.assertEqual(first.stdout.readline(), b"holding\n")
        self.start("quit", REFUSED="1")
        (self.root / "release").touch()
        self.assertEqual(first.wait(20), 0)
        self.assertEqual(self.version(), "2")
        self.start(status=17)
        self.start(status=17)
        self.start()
        self.seen("new", "new", "2.10.0")
        self.assertEqual((self.stages(), self.version()), ([], "1"))

    def test_file_saved_after_the_download(self):
        draft = self.live / "draft.txt"
        self.start("quit", DRAFT=str(draft), REFUSED="1")
        self.assertTrue(draft.exists())
        self.assertEqual((self.stages(), self.version()), ([], "1"))

    def test_started_inside_the_folder(self):
        import package_app
        inside = "assets/icons"
        def restart():
            # Both the app and the events file are found from the working directory.
            run = subprocess.run([self.live / "sample", "restart"], cwd=self.live / inside, timeout=20,
                                 input=hashlib.sha256(self.data).digest()+self.data, capture_output=True, **self.user)
            self.assertEqual(run.returncode, 0, run.stderr)
        self.events = self.live / inside / "events"
        restart()
        self.seen("2.10.0")
        self.events.unlink()
        (self.next.parent / "sample" / inside / "confirm").touch()
        self.next.unlink()
        package_app.linux_archive(self.next.parent / "sample", self.next)
        self.data = self.release(self.next)
        (self.live / ".nb-rollback").unlink()
        restart()
        self.seen("closed", "new")
        self.assertEqual((self.stages(), self.version()), ([], "2"))

    def test_largest_package(self):
        import package_app
        stage = self.next.parent / "sample"
        for script in ("install.sh", "uninstall.sh"):
            (stage / script).unlink()
        for i in range(4095):
            (stage / "assets" / str(i)).touch()
        icon = self.root / "icon"
        icon.touch()
        package_app.linux_entries(stage, "sample", dict(
            app=dict(name="Sample", identifier="dev.nativebit.sample"), icon=icon, schemes=["sample"], folders=True,
            types=[dict(mime="application/x-sample", name="Sample", extensions=["sample"])]))
        self.next.unlink()
        package_app.linux_archive(stage, self.next)
        self.data = self.release(self.next)
        import io
        self.assertEqual(len(zipfile.ZipFile(io.BytesIO(self.data)).namelist()), 4106)
        (self.root / "confirm").touch()
        self.start("restart")
        self.seen("closed", "new")
        self.assertEqual((self.stages(), len(list((self.live / "assets").iterdir()))), ([], 4096))

    def test_archive_contents(self):
        import io
        with zipfile.ZipFile(io.BytesIO(self.data)) as z:
            files = [(n, z.read(n)) for n in z.namelist()]
        def broken(change):
            out = io.BytesIO()
            with zipfile.ZipFile(out, "w") as z:
                for name, data in change(files):
                    z.writestr(name, data)
            self.data = out.getvalue()
            self.start("bad")
            self.assertEqual(self.stages(), [])
        broken(lambda f: [x for x in f if x[0] != "app/sample"])
        broken(lambda f: [(n, b"#!/bin/sh" if n == "app/sample" else d) for n, d in f])
        broken(lambda f: f + [("app/letter.txt", b"x")])
        broken(lambda f: f + [("other/a", b"x")])
        broken(lambda f: f + [("app/../../a", b"x")])
        other = "Sample\0" "2.10.0\0" "1\0" "dev.nativebit.other"
        broken(lambda f: [(n, other.encode("utf-16-le") if n == "app/nativebit.info" else d) for n, d in f])
        broken(lambda f: [(n, d.replace(b"2\x00.\x001\x000", b"2\x00.\x002\x000") if n == "app/nativebit.info" else d)
                          for n, d in f])

    def test_author_refuses_foreign_files(self):
        import package_app, updates
        stage = self.next.parent / "sample"
        for change in (lambda: (stage / "secret").touch(),
                       lambda: (stage / "assets/link").symlink_to("/etc/passwd")):
            change()
            self.next.unlink()
            package_app.linux_archive(stage, self.next)
            with self.assertRaises(ValueError):
                updates.archive(self.next, self.root / "x.zip")
            (stage / "secret").unlink(missing_ok=True)

    def test_power_loss_at_each_step(self):
        import shutil
        kept = self.root / "kept"
        shutil.copytree(self.apps, kept, copy_function=shutil.copy2)
        for mode in ("quit", "restart"):
            for confirm in (True, False):
                (self.root / "confirm").unlink(missing_ok=True)
                if confirm:
                    (self.root / "confirm").touch()
                for step in range(1, 200):
                    with self.subTest(mode=mode, confirm=confirm, step=step):
                        shutil.rmtree(self.apps)
                        shutil.copytree(kept, self.apps, copy_function=shutil.copy2)
                        if self.user:
                            subprocess.run(["chown", "-R", "65534:65534", self.apps], check=True)
                        for name in ("armed", "events"):
                            (self.root / name).unlink(missing_ok=True)
                        first = self.start(mode, status=None, STOP_AT=str(step))
                        # One whole version is in place at every moment.
                        self.assertIn(self.version(), "12")
                        self.assertEqual((self.live / "sample").read_bytes(), self.binary.read_bytes())
                        for _ in range(4):
                            self.start(status=None, STOP_AT=str(step))
                        for _ in range(4):
                            self.start(status=None)
                        # An unconfirmed version has gone back by now, a confirmed one has cleaned up.
                        self.assertFalse((self.live / ".nb-update").exists())
                        if self.version() == "1":
                            self.start(status=0)
                        for path in self.stages():
                            os.utime(path, (1, 1))
                        # The next download removes what is left over.
                        (self.root / "armed").unlink()
                        data, self.data = self.data, b"damaged"
                        self.start("bad")
                        self.assertEqual(self.stages(), [])
                        self.data = data
                    if first.returncode == 0:
                        break
                self.assertGreater(step, 5)
                self.assertLess(step, 199)

    def test_installed_app(self):
        data = self.root / "data"
        env = dict(os.environ, HOME=str(self.root), XDG_DATA_HOME=str(data), PATH="/usr/bin:/bin")
        def script(folder, name):
            subprocess.run(["sh", folder / name], env=env, check=True, capture_output=True, **self.user)
        first = self.root / "build-1.0.0/sample"
        link = self.root / ".local/bin/sample"
        base = data / "nativebit/dev.nativebit.sample"
        (self.root / "confirm").touch()
        for remover, mode in ((first, "restart"), (base, "restart"), (first, "quit"), (base, "quit")):
            script(first, "install.sh")
            self.assertTrue((base / "nativebit.update").exists())
            self.start(mode, app=link.parent)
            self.assertEqual(self.version(base), "2")
            # The version before it is still there until the new one was opened.
            self.assertEqual(len(list(base.parent.glob(".nb-update-*"))), int(mode == "quit"))
            self.assertEqual((base / ".install").read_bytes(), (base / "install.sh").read_bytes())
            script(remover, "uninstall.sh")
            self.assertFalse(link.is_symlink())
            self.assertEqual(list(base.parent.glob("**/*")), [])
            self.assertEqual(list((data / "applications").glob("*.desktop")), [])


@unittest.skipUnless(sys.platform == "darwin", "macOS app exchange")
class MacUpdates(unittest.TestCase):
    def setUp(self):
        import plistlib
        import uuid
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.live = self.root / "Live.app"
        self.stage = self.root / ".nb-update-abc123"
        self.stage.mkdir(mode=0o700)
        candidate = self.stage / "candidate.app"
        self.events = self.root / "events"
        app_id = "dev.nativebit.test." + uuid.uuid4().hex
        binary = self.root / "program"
        stub = self.root / "close.c"
        stub.write_text('#include <stdio.h>\nvoid nb_launch_close(void) { FILE *f=fopen("events","a"); fputs("closed\\n",f); fclose(f); }')
        subprocess.run(["clang", "-Wall", "-Werror", "-O2",
                        CLI.with_name("test_update_mac.c"), stub, "-o", binary], check=True)
        for bundle, name in [(self.live, "Old"), (candidate, "New")]:
            contents = bundle / "Contents"
            (contents / "MacOS").mkdir(parents=True)
            program = contents / "MacOS" / name
            program.write_bytes(binary.read_bytes())
            program.chmod(0o755)
            (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
                CFBundleExecutable=name, CFBundleIdentifier=app_id, CFBundlePackageType="APPL",
                CFBundleShortVersionString="2.10.0" if name == "New" else "1.0.0")))
        self.preferences = Path("Library/Preferences") / (app_id + ".plist")
        user_file = Path.home() / self.preferences
        self.assertFalse(user_file.exists())
        self.addCleanup(self.assert_no_user_file, user_file)

    def assert_no_user_file(self, path):
        # cfprefsd ignores CFFIXED_USER_HOME on some releases.
        # Delete the domain through the daemon. Clearing its last key can
        # recreate an empty plist asynchronously after an unlink.
        if path.exists():
            subprocess.run(["/usr/bin/defaults", "delete", path.stem], check=True)
            import plistlib
            import time
            for _ in range(100):
                if not path.exists() or not plistlib.loads(path.read_bytes()):
                    break
                time.sleep(.02)
            path.unlink(missing_ok=True)
        self.assertFalse(path.exists())

    def start(self, *args, status=0):
        binary, = (self.live / "Contents/MacOS").iterdir()
        run = subprocess.run([binary, *args], cwd=self.root, timeout=8, capture_output=True,
                             env=dict(os.environ, HOME=str(self.root), CFFIXED_USER_HOME=str(self.root)))
        self.assertEqual(run.returncode, status, run.stderr)
        return binary.name

    def test_system_signature_and_expiry(self):
        self.start("validate")
        self.start("expired", self.stage)
        self.assertTrue((self.live / "Contents/MacOS/Old").exists())
        self.assertEqual(self.events.read_text(), "closed\nold\n")

    def test_exchange_refused(self):
        self.addCleanup(self.live.chmod, 0o755)
        self.start("refused", self.stage)
        self.assertEqual(self.events.read_text(), "closed\nold\n")

    def test_readonly(self):
        self.addCleanup(self.live.chmod, 0o755)
        self.live.chmod(0o555)
        self.start("readonly")

    def test_restart_confirmation(self):
        (self.root / "confirm").touch()
        self.start("restart", self.stage)
        self.assertEqual(self.events.read_text(), "closed\nnew\n")
        self.assertFalse(self.stage.exists())
        self.assertTrue((self.live / "Contents/MacOS/New").exists())

    def test_early_exit_restores_and_preserves_higher_floor(self):
        self.start("floor")
        self.start("restart", self.stage)
        self.assertEqual(self.events.read_text(), "closed\nnew\n2.10.3\n")
        self.assertFalse(self.stage.exists())

    def test_timeout_reaps_child_before_restoring(self):
        (self.root / "hang").touch()
        self.start("restart", self.stage)
        self.assertEqual(self.events.read_text(), "closed\nnew\n2.10.0\n")
        self.assertFalse(self.stage.exists())

    def test_blocked_restore_keeps_running(self):
        self.start("quit", self.stage)
        self.start(status=17)
        self.start(status=17)
        (self.stage/"candidate.app").rename(self.stage/"missing.app")
        self.start(status=17)
        self.assertEqual(self.events.read_text(), "new\nnew\nnew\n")

    def test_failed_start_counter_keeps_running(self):
        self.start("quit", self.stage)
        (self.root/"full-disk").touch()
        self.start(status=17)
        self.assertEqual(self.events.read_text(), "new\n")

    def test_unattended_third_start_restores_before_main(self):
        self.start("quit", self.stage)
        self.assertFalse(self.events.exists())
        self.start(status=17)
        self.start(status=17)
        self.start()
        self.assertEqual(self.events.read_text(), "new\nnew\n2.10.0\n")
        self.assertFalse(self.stage.exists())

    def test_no_frame_confirmation(self):
        self.start("quit", self.stage)
        self.start("confirm")
        self.assertFalse(self.stage.exists())
        self.assertFalse(self.events.exists())

    def test_unattended_confirmation(self):
        self.start("quit", self.stage)
        self.assertTrue(self.stage.exists())
        self.assertFalse(self.events.exists())
        (self.root / "confirm").touch()
        self.start()
        self.assertFalse(self.stage.exists())
        self.assertTrue((self.live / "Contents/MacOS/New").exists())


if __name__ == "__main__":
    unittest.main()
