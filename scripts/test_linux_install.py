"""Run real desktop lookups with a private home, application list and MIME database."""
import os
import subprocess
import tarfile
import tempfile
import time
from pathlib import Path

import package_app

with tempfile.TemporaryDirectory(prefix="nb install ") as tmp:
    home = Path(tmp)
    data = home / "User Data"
    config = home / ".config"
    config.mkdir()
    env = dict(os.environ, HOME=tmp, XDG_DATA_HOME=str(data), XDG_CONFIG_HOME=str(config),
               XDG_CACHE_HOME=str(home / "cache"), XDG_DATA_DIRS=str(home / "empty"))
    stage = home / "stage"
    stage.mkdir()
    name = "notebook"
    key = "org.example.Notes"
    (stage / name).write_text('#!/bin/sh\nprintf "%s\\n" "$@" >> "$HOME/received"\n')
    (stage / name).chmod(0o755)
    (stage / "nativebit.info").write_bytes(b"metadata")
    (stage / "assets/sub dir").mkdir(parents=True)
    (stage / "assets/sub dir/file").write_bytes(b"kept")
    special = Path("assets") / """a' "$HOME `""" / """b' "$HOME `"""
    (stage / special).parent.mkdir()
    (stage / special).write_bytes(b"literal")
    (home / "icon.png").write_bytes(b"icon")
    package_app.linux_entries(stage, name, {
        "app": {"identifier": key, "name": "Notebook"}, "icon": home / "icon.png",
        "schemes": ["nbnotes"], "types": [{"mime": "application/x-nbnotes",
            "name": "Note", "extensions": ["nbnotes"]}]})
    archive = home / "notes.tar.gz"
    package_app.linux_archive(stage, archive)
    with tarfile.open(archive) as package:
        package.extractall(home / "extracted folder", filter="data")
    folder = home / "extracted folder" / "stage"
    link = home / ".local/bin" / name
    root = data / "nativebit" / key
    apps = data / "applications"
    icon = data / "icons/hicolor/1024x1024/apps" / (key + ".png")
    mime = data / "mime/packages" / (key + ".xml")
    apps.mkdir(parents=True)
    other = apps / "foreign.desktop"
    other.write_text("[Desktop Entry]\nType=Application\nName=Other\nExec=/bin/true\n")
    entry = apps / (key + ".desktop")
    entry.write_bytes(b"existing entry")
    def run(*args, ok=True):
        return subprocess.run(args, cwd=home, env=env, check=ok, timeout=10)
    install = folder / "install.sh"
    assert run(install, ok=False).returncode and entry.read_bytes() == b"existing entry"
    entry.unlink()
    for _ in range(2):
        run(install)
        assert link.is_symlink() and link.resolve() == root / name
        assert icon.read_bytes() == b"icon" and mime.is_file()
        assert (root / special).read_bytes() == b"literal"
        assert (root / "assets/sub dir/file").read_bytes() == b"kept"
    def delivered(count):
        out = home / "received"
        for _ in range(100):
            if out.exists() and len(out.read_text().splitlines()) >= count:
                return out.read_text().splitlines()
            time.sleep(.02)
        raise AssertionError("The test app was not started")
    a, b = home / "one file.nbnotes", home / "测试.nbnotes"
    for f in (a, b):
        f.write_text("hello")
    run("gio", "open", a)
    assert delivered(2) == ["--nb-files", str(a)]
    run("gio", "open", "nbnotes://open/item")
    assert delivered(4)[2:] == ["--nb-url", "nbnotes://open/item"]
    run("gio", "launch", apps / (key + "-file.desktop"), a, b)
    assert delivered(7)[4:] == ["--nb-files", str(a), str(b)]
    (root / "mine").touch()
    icon.write_bytes(b"replacement")
    for _ in range(2):
        run(folder / "uninstall.sh")
        assert not link.is_symlink() and not mime.exists() and not entry.exists()
        assert list(root.iterdir()) == [root / "mine"]
        assert icon.read_bytes() == b"replacement" and list(apps.glob("*.desktop")) == [other]
    print("LINUX_INSTALL_PASS")
