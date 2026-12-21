#!/usr/bin/env python3
"""Build or verify the local NativeBit source SDK archive. No publishing."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath
from zipfile import ZIP_DEFLATED, BadZipFile, ZipFile, ZipInfo

from nativebit import SDK, WEB_HOST_FILES, consumer_module, field
from sdk_snapshot import MANIFEST, TARGETS

REQUIRED = {
    "LICENSE",
    "moon.mod",
    "scripts/nativebit.py",
    "scripts/sdk_snapshot.py",
    "scripts/ui_cli.py",
    "scripts/ui_runner.mjs",
    "scripts/ui_tree.mjs",
    "scripts/ui_actions.mjs",
    "scripts/ui_visual.mjs",
    "platform/macos/snapshot.mbt",
    "bench/web/package.json",
    "bench/web/package-lock.json",
    "docs/dock.md",
    "dock/layout/codec.mbt",
    "dock/layout/model.mbt",
    "dock/layout/moon.pkg",
    "dock/signal/moon.pkg",
    "dock/signal/dock_state.mbt",
    "dock/signal/dock_view.mbt",
    "dock/signal/split_view.mbt",
    "dock/controls.mbt",
    "dock/dock_state.mbt",
    "dock/dock_view.mbt",
    "dock/exports.mbt",
    "dock/moon.pkg",
    "dock/split_view.mbt",
    "docs/workspace.md",
    "workspace/moon.pkg",
    "workspace/restore.mbt",
    "workspace/snapshot.mbt",
    "platform/macos/workspace_store/moon.pkg",
    "platform/macos/workspace_store/store.c",
    "platform/macos/workspace_store/store.mbt",
    "docs/files.md",
    "filetree/moon.pkg",
    "filetree/tree.mbt",
    "platform/macos/files/document_native.h",
    "platform/macos/files/scan.c",
    "platform/macos/files/scan.mbt",
    "platform/macos/files/document.c",
    "platform/macos/files/document.mbt",
    "platform/macos/files/draft.c",
    "platform/macos/files/draft.mbt",
    "platform/macos/files/file_identity.h",
    "platform/macos/files/files.c",
    "platform/macos/files/moon.pkg",
    "platform/macos/files/service.mbt",
    "docs/streams.md",
    "streams/moon.pkg",
    "streams/stream_group.mbt",
    "streams/utf8_decoder.mbt",
    "docs/phase8.md",
    "docs/phase9.md",
    "docs/editor.md",
    "editor/document_search.mbt",
    "editor/highlight.mbt",
    "editor/moon.pkg",
    "editor/search.mbt",
    "editor/state.mbt",
    "editor/view.mbt",
    "docs/terminal.md",
    "terminal/input.mbt",
    "terminal/moon.pkg",
    "terminal/parser.mbt",
    "terminal/screen.mbt",
    "terminal/style.mbt",
    "examples/terminal_demo/input.mbt",
    "examples/terminal_demo/main.mbt",
    "examples/terminal_demo/moon.pkg",
    "examples/terminal_demo/session.mbt",
    "examples/terminal_demo/view.mbt",
    "platform/macos/pty/moon.pkg",
    "platform/macos/pty/pty.c",
    "platform/macos/pty/session.mbt",
    "docs/studio.md",
    "examples/studio/document.mbt",
    "examples/studio/lifecycle.mbt",
    "examples/studio/main.mbt",
    "examples/studio/recovery.mbt",
    "examples/studio/moon.pkg",
    "examples/studio/search.mbt",
    "examples/studio/search_view.mbt",
    "examples/studio/shell.mbt",
    "examples/studio/state.mbt",
    "examples/studio/view.mbt",
    "docs/ui-testing.md",
    "docs/actions.md",
    "docs/headless.md",
    "base/actions.mbt",
    "base/control_style.mbt",
    "element/modules.mbt",
    "element/module_tasks.mbt",
    "element/view_memo.mbt",
    "element/window_group.mbt",
    "platform/macos/windows.mbt",
    "platform/windows/windows.mbt",
    "platform/desktop/windows.mbt",
    "platform/desktop/moon.pkg",
    "examples/peers_app/app.mbt",
    "examples/peers_app/moon.pkg",
    "examples/peers_win/main.mbt",
    "examples/peers_win/moon.pkg",
    "examples/peers/main.mbt",
    "examples/peers/moon.pkg",
    "headless/moon.pkg",
    "headless/controls.mbt",
    *(f"{pkg}/{name}.mbt" for pkg in ("headless", "base") for name in ("combobox", "menu", "overlays", "select")),
    "headless/pkg.generated.mbti",
    "scripts/check_web_preview.py",
    "scripts/check_web_preview.cjs",
    "scripts/package_sdk.py",
    "scripts/package_app.py",
    "scripts/dev_nativebit.py",
    "docs/package-app.md",
    "docs/dev-restart.md",
    "scripts/build_macos_host.sh",
    "scripts/build_windows_host.py",
    "platform/windows/native/nb_win_damage.h",
    "platform/windows/native/tests/test_win_damage.cpp",
    "platform/common/nb_wire.h",
    "platform/common/nb_ax_wire.h",
    "templates/counter/moon.mod.in",
    "templates/counter/nativebit.json.in",
    "templates/counter/app/counter.mbt.in",
    "templates/counter/app/counter_wbtest.mbt.in",
    *(f"templates/counter/web/{name}.in" for name in ("index.html", "app.mjs")),
    "element/window_source.mbt",
    "element/protocol_exports.mbt",
    *(f"task/{name}" for name in ("moon.pkg", "task_slot.mbt", "task_group.mbt")),
    *(f"host/{name}" for name in ("moon.pkg", "ax_packet.mbt", "dispatch.mbt",
                                          "host_port.mbt", "host_protocol.mbt", "shell_caps.mbt")),
    *(f"host/menu_codec/{name}" for name in ("moon.pkg", "menu.mbt")),
    *(f"signal_desktop/{name}" for name in ("moon.pkg", "window.mbt", "group.mbt", "dialogs.mbt", "drive.mbt", "headless.mbt")),
    *(f"signal_persist/{name}" for name in ("moon.pkg", "bundle.mbt", "persist.mbt")),
    *(f"signal_inspector/{name}" for name in ("moon.pkg", "inspector.mbt")),
    "widgets/inspector_panel.mbt",
    "base/appearance.mbt",
    "base/code.mbt",
    "http/moon.pkg",
    "http/request.mbt",
    "platform/macos/http_client/moon.pkg",
    "platform/macos/http_client/client.mbt",
    "platform/macos/http_client/http.c",
    "platform/macos/http_client/sse.mbt",
    "platform/macos/http_client/sse.c",
    "platform/web/http_client.mjs",
    "platform/macos/run.mbt",
    "platform/macos/signal_windows.mbt",
    "platform/macos/toolbar.mbt",
    "platform/macos/file_inbox.mbt",
    "platform/windows/run.mbt",
    "platform/windows/file_inbox.mbt",
    *(f"platform/windows/core/{name}" for name in ("moon.pkg", "host.mbt")),
    *(f"platform/windows/signal/{name}" for name in ("moon.pkg", "signal_host.mbt", "signal_windows.mbt")),
    *(f"signal_host/{name}" for name in ("moon.pkg", "signal_host.mbt")),
    "platform/web/driver.mbt",
    *(f"platform/web_core/{name}" for name in (
        "moon.pkg", "bridge.mbt", "host_adapter.mbt", "icon_surface_port.mbt",
        "input.mbt", "text_port.mbt",
    )),
    *WEB_HOST_FILES,
    "templates/counter/app/moon.pkg.in",
    *(f"templates/counter/{leaf}/moon.pkg.in" for leaf in ("macos", "windows", "web")),
    *(f"templates/counter/{leaf}/main.mbt.in" for leaf in ("macos", "windows", "web")),
    *(
        f"templates/{name}/{leaf}/probe.mbt.in"
        for name in ("counter", "gallery", "logviewer", "explorer")
        for leaf in ("macos", "windows")
    ),
    *(f"examples/gallery_app/{name}"
      for name in ("moon.pkg", "gallery.mbt", "gallery_wbtest.mbt", "harness_wbtest.mbt",
                   "layers_parity_wbtest.mbt", "overlay_host_wbtest.mbt")),
    *(f"examples/logviewer_app/{name}" for name in ("moon.pkg", "logviewer.mbt", "logviewer_wbtest.mbt",
                                                    "rig_wbtest.mbt", "rule_l_wbtest.mbt", "smoke_wbtest.mbt")),
    "templates/logviewer/web/commands.mbt.in",
    *(f"examples/explorer_app/{name}"
      for name in ("moon.pkg", "app.mbt", "explorer.mbt", "view.mbt", "desktop_files.mbt",
                   "search.mbt", "sort.mbt", "tasks.mbt", "import_files.mbt",
                   "replay_wbtest.mbt", "import_wbtest.mbt", "search_wbtest.mbt",
                   "search_budget_wbtest.mbt", "sort_wbtest.mbt", "navigation_wbtest.mbt",
                   "clipboard_wbtest.mbt", "settings_wbtest.mbt", "tree_wbtest.mbt",
                   "desktop_wbtest.mbt", "smoke_wbtest.mbt")),
    "signal/app_input.mbt",
    "platform/web_signal/entry.mbt",
    "platform/web_signal/post.mbt",
    "platform/web_signal/ext_entry.mbt",
    *(f"signal_work/{name}" for name in ("moon.pkg", "frame_work.mbt", "streams.mbt",
                                         "replace_stream.mbt", "append_stream.mbt")),
    *(f"signal_replay/{name}" for name in ("moon.pkg", "replay.mbt", "ext.mbt", "window.mbt")),
    "templates/explorer/macos/moon.pkg.in",
    "templates/explorer/windows/moon.pkg.in",
    *(f"templates/explorer/desktop/{name}.in"
      for name in ("moon.pkg", "desktop.mbt", "desktop_wbtest.mbt", "explorer_file.c",
                   "session.mbt", "session_wbtest.mbt", "preferences.mbt",
                   "preferences_wbtest.mbt", "explorer_prefs.c", "window.mbt")),
    *(f"templates/explorer/web/{name}.in"
      for name in ("index.html", "app.mjs", "files.mjs", "files-worker.mjs", "files.mbt", "commands.mbt")),
}


def describe(archive: ZipFile) -> dict:
    names = set(archive.namelist())
    if len(names) != len(archive.infolist()):
        raise ValueError("duplicate SDK archive entry")
    if missing := REQUIRED - names:
        raise ValueError(f"missing SDK files: {sorted(missing)}")
    sdk = archive.read("moon.mod").decode()
    consumer_module(archive.read("templates/counter/moon.mod.in").decode(), sdk)
    hashes = {}
    for name in sorted(names - {MANIFEST}):
        path = PurePosixPath(name)
        if (
            path.is_absolute()
            or ".." in path.parts
            or "\\" in name
            or ":" in name
            or path.as_posix() != name
        ):
            raise ValueError(f"expected a relative SDK file path: {name}")
        if path.name == "moon.work" or {"_build", "node_modules", ".mooncakes"} & set(path.parts):
            raise ValueError(f"unexpected local workspace file: {name}")
        hashes[name] = hashlib.sha256(archive.read(name)).hexdigest()
    return {
        "format": 1,
        "module": field(sdk, "name"),
        "version": field(sdk, "version"),
        "targets": TARGETS,
        "sha256": hashes,
    }


def verify(path: Path) -> None:
    with ZipFile(path) as archive:
        if MANIFEST not in archive.namelist():
            raise ValueError(f"missing {MANIFEST}")
        if json.loads(archive.read(MANIFEST)) != describe(archive):
            raise ValueError(
                "SDK manifest mismatch: check module, version, targets and file digests"
            )


def build() -> Path:
    dist = SDK / "_build/dist"
    dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist) as staging:
        subprocess.run(
            ["moon", "package", "--frozen", "--target-dir", staging], cwd=SDK, check=True
        )
        (package,) = (Path(staging) / "publish").glob("*.zip")
        with ZipFile(package, "a") as archive:
            if MANIFEST in archive.namelist():
                raise ValueError(f"unexpected pre-existing {MANIFEST}")
            manifest = describe(archive)
            payload = json.dumps(manifest, ensure_ascii=False, sort_keys=True, indent=2) + "\n"
            archive.writestr(ZipInfo(MANIFEST), payload, compress_type=ZIP_DEFLATED)
        verify(package)
        return package.replace(dist / f"nativebit-sdk-{manifest['version']}.zip")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", metavar="ZIP", type=Path, help="verify an existing ZIP only")
    args = parser.parse_args()
    if args.verify:
        verify(args.verify)
        print(f"Verified {args.verify}")
    else:
        print(build())


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        main()
    except (OSError, BadZipFile, ValueError, subprocess.CalledProcessError) as exc:
        print(f"package_sdk: {exc}", file=sys.stderr)
        raise SystemExit(1)
