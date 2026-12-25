"""Author tools for signed, whole-app releases."""
import bundle
import getpass
import hashlib
import json
import os
from pathlib import Path
from urllib.parse import urlsplit
import platform
import stat
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

PASS = "NATIVEBIT_UPDATE_PASSPHRASE"
P256 = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200")
LIMIT = 256 << 20
NAME = r"[A-Za-z0-9_-][A-Za-z0-9_.-]{0,127}"
META = "nativebit.update"


def config(value, version):
    if not isinstance(value, dict) or set(value) != {"feed", "publicKey"}:
        raise ValueError("expected updates.feed and updates.publicKey")
    feed, key = value["feed"], value["publicKey"]
    if (not isinstance(feed, str) or len(feed) > 2048 or
            not re.fullmatch(r"https://[A-Za-z0-9.-]+(?::[0-9]{1,5})?(?:/" + NAME + ")+", feed)):
        raise ValueError("expected absolute HTTPS feed without query or fragment")
    if not urlsplit(feed).hostname or urlsplit(feed).port == 0:
        raise ValueError("invalid update host or port")
    if not isinstance(key, str) or not re.fullmatch("04[0-9a-f]{128}", key):
        raise ValueError("expected uncompressed P-256 public key in lowercase hex")
    if not re.fullmatch(r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", version):
        raise ValueError("updates require numeric major.minor.patch")
    der = P256 + bytes.fromhex(key)
    if openssl("ec", "-pubin", "-inform", "DER", "-pubout", "-outform", "DER", data=der) != der:
        raise ValueError("noncanonical P-256 public key")
    return value


def windows_resource(exe, resources=None, *, resource_id=30002):
    if sys.platform != "win32":
        raise ValueError("Windows resources require Windows")
    import ctypes as c
    k = c.WinDLL("kernel32", use_last_error=True)
    ptr = c.c_void_p
    if resources is not None:
        k.BeginUpdateResourceW.restype = ptr
        h = ptr(k.BeginUpdateResourceW(str(exe), False))
        if not h:
            raise c.WinError(c.get_last_error())
        ok = False
        try:
            ok = all(k.UpdateResourceW(h, ptr(kind), ptr(number), 0, data, len(data))
                     for (kind, number), data in resources.items())
        finally:
            if not k.EndUpdateResourceW(h, not ok) or not ok:
                raise ValueError("could not embed Windows resources")
        return
    # Read data only. Never run the candidate to ask its version.
    k.LoadLibraryExW.restype = k.FindResourceW.restype = ptr
    k.LoadResource.restype = k.LockResource.restype = ptr
    h = ptr(k.LoadLibraryExW(str(exe.resolve()), None, 0x40 | 0x20))
    if h:
        try:
            r = ptr(k.FindResourceW(h, ptr(resource_id), ptr(10)))
            if r and 0 < (size := k.SizeofResource(h, r)) <= 16384:
                data = k.LockResource(ptr(k.LoadResource(h, r)))
                if data:
                    return c.string_at(data, size)
        finally:
            k.FreeLibrary(h)
    raise ValueError("missing update metadata")


def embed(output, name, target, settings, *, folder=None):
    app = settings["app"]
    arch = {"arm64": "arm64", "x86_64": "x64", "amd64": "x64"}.get(platform.machine().lower())
    if target == "windows":
        arch = "x64"
    if not arch:
        raise ValueError("unsupported update architecture")
    resources = {}
    if "updates" in settings:
        meta = json.dumps(dict(settings["updates"], identifier=app["identifier"],
                               version=app["version"], target=f"{target}-{arch}")).encode()
        if target == "macos":
            (output / f"{name}.app/Contents/Resources" / META).write_bytes(meta)
            return
        if target == "linux":
            if arch != "x64":
                raise ValueError("unsupported update architecture")
            (output / META).write_bytes(meta)
            return
        resources[10, 30002] = meta
    if target == "windows":
        if "icon" in settings:
            resources.update(bundle.win_icons(settings["icon"]))
        info = list(app.values())
        if folder:
            info.append(folder)
        resources[10, 30001] = "\0".join(info).encode("utf-16-le")
        windows_resource(output / f"{name}.exe", resources)


def linux_files(app):
    data = json.loads((app / META).read_bytes())
    key = data["identifier"]
    info = (app / "nativebit.info").read_bytes().decode("utf-16-le").split("\0")
    if len(info) != 4 or (info[1], info[3]) != (data["version"], key):
        raise ValueError("inconsistent app information")
    names = [app.name, META, "nativebit.info", "install.sh", "uninstall.sh"]
    names.extend(n for n in (key + s for s in (".desktop", "-url.desktop", "-file.desktop", ".xml", ".png"))
                 if (app / n).exists())
    if (app / "assets").exists():
        names.extend("assets/" + n for n, _ in bundle.files(app / "assets"))
    allowed = {app / n for n in names}
    if any(p.is_symlink() or (not p.is_dir() and p not in allowed) for p in app.rglob("*")):
        raise ValueError("unexpected files in the archive")
    # A fixed folder name, whatever the user calls the one on disk.
    return [("app/" + n, app / n) for n in names]


def archive(app, out):
    if app.name.endswith("-linux-x64.tar.gz"):
        with tempfile.TemporaryDirectory() as tmp:
            with tarfile.open(app) as package:
                if sum(i.size for i in package) > LIMIT:
                    raise ValueError("expected at most 256 MiB")
                try:
                    package.extractall(tmp, filter="data")
                except tarfile.TarError as exc:
                    raise ValueError("unexpected files in the archive") from exc
            store(linux_files(Path(tmp) / app.name.removesuffix("-linux-x64.tar.gz")), out)
        return
    if app.is_symlink() or not re.fullmatch(NAME, app.stem):
        raise ValueError("expected packaged application")
    if app.suffix == ".app" and sys.platform == "darwin":
        root = app / "Contents"
        files = ["Info.plist", "Resources/nativebit.info", "Resources/" + META,
                 "MacOS/" + app.stem, "_CodeSignature/CodeResources"]
        files.extend(n for n in ("CodeResources", "Resources/AppIcon.icns") if (root / n).exists())
        assets = root / "Resources/assets"
        if assets.exists():
            files.extend("Resources/assets/" + n for n, _ in bundle.files(assets))
        paths = [root / p for p in files]
        allowed = set(paths)
        if any(p.is_symlink() or (not p.is_dir() and p not in allowed) for p in app.rglob("*")):
            raise ValueError("unexpected bundle contents")
        subprocess.run(["codesign", "--verify", "--strict", "--deep", "-R",
                        "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists",
                        app], check=True)
        meta = (root / "Resources" / META).read_bytes()
        plist = plistlib.loads(paths[0].read_bytes())
        data = json.loads(meta)
        if (plist["CFBundleIdentifier"], plist["CFBundleShortVersionString"], plist["CFBundleExecutable"]) != (
                data["identifier"], data["version"], app.stem):
            raise ValueError("inconsistent bundle metadata")
        entries = [("Contents/" + name, path) for name, path in zip(files, paths)]
    elif app.suffix == ".exe" and sys.platform == "win32":
        meta = windows_resource(app)
        entries = [(app.name, app)]
        fields = windows_resource(app, resource_id=30001).decode("utf-16-le").split("\0")
        if len(fields) == 5:
            folder = fields[-1]
            if not re.fullmatch("assets-[0-9a-f]{16}", folder):
                raise ValueError("invalid asset folder")
            assets = bundle.files(app.parent / folder)
            if bundle.content_name(assets) != folder:
                raise ValueError("asset contents changed since packaging")
            entries.extend((folder + "/" + name, path) for name, path in assets)
        elif len(fields) != 4:
            raise ValueError("invalid app information")
    else:
        raise ValueError("archive the packaged .app or .exe on its native platform, or a -linux-x64.tar.gz")
    store(entries, out, meta if app.suffix == ".exe" else None)


def store(entries, out, meta=None):
    if any(not p.is_file() for _, p in entries):
        raise ValueError("expected regular package files")
    if not re.fullmatch(NAME + r"\.zip", out.name) or sum(p.stat().st_size for _, p in entries) > LIMIT:
        raise ValueError("expected safe .zip name and at most 256 MiB")
    with zipfile.ZipFile(out, "x", allowZip64=False) as z:
        if meta:
            z.writestr(META, meta)
        for name, path in entries:
            z.write(path, name)
    if out.stat().st_size > LIMIT:
        out.unlink()
        raise ValueError("archive exceeds 256 MiB")


def openssl(*args, data=b"", env=None):
    tool = shutil.which("openssl")
    if not tool:
        raise ValueError("install OpenSSL and add openssl to PATH")
    # Only pass the secret to OpenSSL, never in argv or diagnostics.
    result = subprocess.run([tool, *args], input=data, capture_output=True, env=env)
    if result.returncode:
        raise ValueError("invalid P-256 public key" if args[0] == "ec" else "OpenSSL failed, check the encrypted key and passphrase")
    return result.stdout


def raw_signature(der):
    # OpenSSL produces two positive ASN.1 INTEGERs with an optional sign byte.
    if not 8 <= len(der) <= 72 or der[:2] != bytes([48, len(der)-2]):
        raise ValueError("invalid P-256 signature")
    raw, body = b"", der[2:]
    for _ in range(2):
        if len(body) < 3 or body[0] != 2 or not 0 < body[1] <= min(33, len(body)-2):
            raise ValueError("invalid signature integer")
        value, body = body[2:2+body[1]], body[2+body[1]:]
        if value[0] >= 128 or value[0] == 0 and (len(value) == 1 or value[1] < 128):
            raise ValueError("invalid signature sign")
        raw += value.lstrip(b"\0").rjust(32, b"\0")
    if body or len(raw) != 64:
        raise ValueError("invalid signature length")
    return raw


def key_command(args):
    path = args.key.absolute()
    if any((p / ".git").exists() or (p / "nativebit.json").exists()
           for parent in (path, path.resolve()) for p in parent.parents) or path.is_symlink():
        raise ValueError("keep the signing key outside projects and Git worktrees")
    password = os.environ.get(PASS)
    if password is None:
        if not sys.stdin.isatty():
            raise ValueError("set " + PASS + " or use an interactive terminal")
        password = getpass.getpass("Update key passphrase: ")
    if not 8 <= len(password.encode()) <= 512 or any(c in password for c in "\r\n\0"):
        raise ValueError("use a single-line passphrase of 8 to 512 bytes")
    env = {**os.environ, PASS: password}
    try:
        if args.command == "update-keygen":
            key = openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:prime256v1",
                          "-pkeyopt", "ec_param_enc:named_curve", "-aes-256-cbc", "-pass", "env:" + PASS, env=env)
            pub = openssl("pkey", "-passin", "env:" + PASS, "-pubout", "-outform", "DER", data=key, env=env)
            if not key.startswith(b"-----BEGIN ENCRYPTED PRIVATE KEY-----") or pub[-65] != 4:
                raise ValueError("OpenSSL did not produce an encrypted P-256 key")
            with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
                f.write(key)
            print(pub[-65:].hex())
            return
        with path.open("rb") as f:
            if f.readline(64).strip() != b"-----BEGIN ENCRYPTED PRIVATE KEY-----":
                raise ValueError("expected an encrypted PKCS#8 signing key")
        pub = openssl("pkey", "-in", path, "-passin", "env:" + PASS, "-pubout", "-outform", "DER", env=env)
        if pub[:-65] != P256:
            raise ValueError("expected a P-256 signing key")
        source = args.archive
        if not re.fullmatch(NAME + r"\.zip", source.name) or not 0 < source.stat().st_size <= LIMIT:
            raise ValueError("invalid update archive name or size")
        with zipfile.ZipFile(source) as z:
            entries = [i for i in z.infolist() if i.filename in (META, "app/" + META, "Contents/Resources/" + META)]
            if len(entries) != 1 or entries[0].file_size > 16384 or any(
                i.compress_type or stat.S_ISLNK(i.external_attr >> 16) for i in z.infolist()
            ):
                raise ValueError("expected a stored NativeBit update archive")
            package = json.loads(z.read(entries[0]))
        names = ("identifier", "version", "target")
        if not isinstance(package, dict) or any(not isinstance(package.get(k), str) for k in names):
            raise ValueError("invalid package metadata")
        fields = {k: package[k] for k in names}
        with source.open("rb") as f:
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        fields.update(format=1, archive=source.name, size=source.stat().st_size, sha256=digest)
        if args.expires is not None:
            if not 0 < args.expires < 1 << 63:
                raise ValueError("expected positive UTC Unix seconds")
            fields["expires"] = args.expires
        payload = json.dumps(fields, separators=(",", ":")).encode()
        if len(payload) + 129 > 16384:
            raise ValueError("manifest too large")
        sig = openssl("dgst", "-sha256", "-sign", path, "-passin", "env:" + PASS, data=payload, env=env)
        with args.out.open("xb") as f:
            f.write(raw_signature(sig).hex().encode() + b"\n" + payload)
    except zipfile.BadZipFile as exc:
        raise ValueError("invalid ZIP archive") from exc


def commands(sub):
    sub.add_parser("update-keygen").add_argument("key", type=Path)
    archive_cmd = sub.add_parser("update-archive")
    archive_cmd.add_argument("app", type=Path)
    archive_cmd.add_argument("out", type=Path)
    manifest = sub.add_parser("update-manifest")
    manifest.add_argument("archive", type=Path)
    manifest.add_argument("--key", type=Path, required=True)
    manifest.add_argument("--out", type=Path, required=True)
    manifest.add_argument("--expires", type=int, help="optional UTC Unix seconds")
