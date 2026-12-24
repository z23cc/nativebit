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
