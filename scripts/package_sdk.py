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

# One name per line, so that two branches can each add one.
SERVICES = (
    "clipboard",
    "gamepad",
    "indicators",
    "notify",
    "store",
    "secrets",
    "machine",
    "panels",
    "files",
)
HOST_FILES = (
    "hardware",
    "gamepad",
    "services",
    "links",
    "launch",
    "notify",
    "indicators",
    "settings",
    "secrets",
    "machine",
    "files",
    "tray",
    "recents",
    "process",
    "share",
    "alert",
)
REQUIRED = {
    "LICENSE",
    "moon.mod",
    "scripts/nativebit.py",
    "docs/linux.md",
    "packages/nativebit/platform/linux/icons.mbt", "packages/nativebit/platform/linux/moon.pkg", "packages/nativebit/platform/linux/run.mbt",
    "platform/common/nb_posix_files.h", "platform/common/nb_posix_process.h",
    "platform/linux/native/nb_panels.inc",
    "platform/linux/native/nb_planes.inc",
    "platform/linux/native/nb_shell.inc",
    "platform/linux/native/nb_spell.inc",
    "platform/linux/native/nb_pointer.inc",
    "platform/common/nb_animation.h", "platform/linux/native/nb_effect.inc", "platform/linux/native/nb_effect_draw.inc",
    *(f"platform/linux/native/nb_{name}.inc" for name in ("audio", "speech", "playing", "player", "camera", "gamepad", "midi")),
    "platform/linux/native/nb_launch.inc", "platform/linux/native/nb_launcher.inc",
    "platform/common/nb_view_frame.h",
    "platform/linux/native/nb_web.inc", "platform/linux/native/nb_web_files.inc",
    "platform/linux/native/nb_views.inc", "platform/linux/native/nb_linux.h",
    "platform/linux/native/nb_controls.inc",
    "platform/linux/native/nb_session.inc", "platform/linux/native/nb_machine.inc", "platform/linux/native/nb_tcp.cpp",
    "platform/linux/native/nb_promises.inc", "platform/linux/native/nb_files.inc", "platform/linux/native/nb_socket.cpp", "platform/linux/native/nb_connection.h",
    "platform/linux/native/nb_images.inc", "platform/linux/native/nb_http.c", "platform/linux/native/nb_linux.cpp", "platform/linux/native/nb_tray.inc",
    "templates/counter/linux/moon.pkg.in", "templates/counter/linux/main.mbt.in",
    "scripts/updates.py",
    "scripts/bundle.py",
    "packages/nativebit/updates/policy.mbt", "packages/nativebit/updates/moon.pkg",
    "packages/nativebit/platform/updates/verify.c", "packages/nativebit/platform/updates/verify.mbt",
    "packages/nativebit/platform/updates/moon.pkg", "packages/nativebit/platform/updates/stage.c",
    "packages/nativebit/platform/updates/install_macos.h", "packages/nativebit/platform/updates/install_windows.h",
    *(f"packages/nativebit/updates/prompt/{name}" for name in ("moon.pkg", "prompt.mbt", "view.mbt")),
    "packages/nativebit/platform/updates/install_posix.h", "packages/nativebit/platform/updates/install_linux.h",
    "packages/nativebit/platform/updates/client.mbt", "packages/nativebit/updates/client.mbt",
    "scripts/generate_texts.py",
    "docs/language.md",
    "packages/nativebit/format/LICENSE-UNICODE",
    "packages/nativebit/platform/zone/zone.c", "packages/nativebit/platform/zone/zone.mbt",
    "packages/nativebit/platform/zone/moon.pkg", "packages/nativebit/platform/web_services/settings/zone.mbt",
    "scripts/moon_manifest.py",
    "scripts/repo_layout.py",
    "packages/nativebit/moon.pkg",
    "scripts/sdk_snapshot.py",
    "scripts/ui_cli.py",
    "scripts/ui_runner.mjs",
    "scripts/ui_tree.mjs",
    "scripts/ui_actions.mjs",
    "scripts/ui_visual.mjs",
    "packages/nativebit/platform/macos/snapshot.mbt",
    "bench/web/package.json",
    "bench/web/package-lock.json",
    "platform/common/nb_panels.h", "platform/web/panels.mjs",
    "platform/web/store.mjs", "packages/nativebit/platform/services/store/store.c",
    "platform/web/notify.mjs", "platform/web/notify-worker.mjs", "platform/web/indicators.mjs", "platform/web/machine.mjs",
    *(f"packages/nativebit/{p}/{n}/{f}" for n in SERVICES
      for p in ("services", "platform/services", "platform/web_services") for f in ("moon.pkg", f"{n}.mbt")),
    "platform/macos/native/nb_search.m", "packages/nativebit/platform/services/search/search.c",
    *(f"packages/nativebit/{p}/search/{f}" for p in ("services", "platform/services")
      for f in ("moon.pkg", "search.mbt")),
    *(f"packages/nativebit/{p}/shrink/{f}" for p in ("services", "platform/services", "platform/web_services")
      for f in ("moon.pkg", "shrink.mbt")),
    "packages/nativebit/platform/services/shrink/work.c", "platform/web/js/shrink.mjs",
    "platform/web/js/node_reader.mjs", "packages/nativebit/platform/web_core/node_reader.mbt",
    "platform/web/gamepad.mjs", "platform/web/insets.mjs", "platform/web/history.mjs",
    *(f"packages/nativebit/{p}/insets/{f}" for p in ("services", "platform/web_services")
      for f in ("moon.pkg", "insets.mbt")),
    *(f"packages/nativebit/{p}/{n}/{f}" for n in ("tray", "recents", "process")
      for p in ("services", "platform/services") for f in ("moon.pkg", f"{n}.mbt")),
    "packages/nativebit/services/settings/units.mbt",
    "packages/nativebit/services/machine/controls.mbt", "platform/macos/native/nb_login.h",
    "platform/common/nb_launch.h", "platform/web/launch.mjs", "platform/web/settings.mjs", "platform/web/zones.mjs",
    "docs/system.md", "platform/common/nb_services.h", "platform/common/nb_double_tap.h", "platform/web/links.mjs",
    *(f"platform/macos/native/nb_{n}.m" for n in HOST_FILES),
    "platform/macos/native/nb_sample.m", "platform/macos/native/nb_preview.m",
    *(f"platform/windows/native/nb_win_{n}.cpp" for n in HOST_FILES),
    *(f"packages/nativebit/{p}/{n}" for p, src in (
        ("services/history", "history"), ("platform/web_services/history", "history"),
        ("services/settings", "settings"), ("platform/services/settings", "settings"), ("platform/web_services/settings", "settings"),
        ("services/launch", "launch"), ("platform/services/launch", "launch"), ("platform/web_services/launch", "launch"),
        ("hardware", "midi"), ("platform/hardware", "port"), ("platform/web_hardware", "port"),
        ("sound", "audio"), ("platform/sound", "desktop"),
        ("services", "port"), ("services/links", "links"), ("platform/services", "desktop"),
        ("platform/services/links", "links"), ("platform/web_services/links", "links"),
    ) for n in ("moon.pkg", f"{src}.mbt")),
    "platform/web/spelling.mjs", "platform/web/page_input.mjs",
    "packages/nativebit/platform/web_signal/page_input.mbt",
    "packages/nativebit/signal_page/moon.pkg", "packages/nativebit/signal_page/page.mbt",
    "packages/nativebit/platform/web_services/spelling/moon.pkg", "packages/nativebit/platform/web_services/spelling/spelling.mbt",
    "platform/linux/native/nb_linux_pdf.cpp", "platform/common/tests/test_pdf.cpp",
    "platform/common/nb_pdf.h", "platform/common/nb_pdf_worker.h",
    "platform/macos/native/nb_pdf.m", "platform/windows/native/nb_win_pdf.cpp",
    "packages/nativebit/platform/services/pdf/moon.pkg", "packages/nativebit/platform/services/pdf/pdf.mbt",
    "packages/nativebit/widgets/pdf_view.mbt",
    "platform/macos/native/nb_spell.m", "platform/windows/native/nb_win_spell.cpp",
    "packages/nativebit/platform/services/spelling/moon.pkg", "packages/nativebit/platform/services/spelling/spelling.mbt",
    "docs/dock.md",
    "packages/nativebit/dock/layout/codec.mbt",
    "packages/nativebit/dock/layout/model.mbt",
    "packages/nativebit/dock/layout/moon.pkg",
    "packages/nativebit/dock/layout/reconcile.mbt",
    "packages/nativebit/dock/signal/moon.pkg",
    "packages/nativebit/dock/signal/dock_state.mbt",
    "packages/nativebit/dock/signal/dock_view.mbt",
    "packages/nativebit/dock/signal/panel_registry.mbt",
    "packages/nativebit/dock/signal/split_view.mbt",
    "docs/workspace.md",
    "packages/nativebit/extensions/host.mbt",
    "packages/nativebit/extensions/moon.pkg",
    "packages/nativebit/workspace/moon.pkg",
    "packages/nativebit/workspace/restore.mbt",
    "packages/nativebit/workspace/snapshot.mbt",
    "packages/nativebit/platform/macos/workspace_store/moon.pkg",
    "packages/nativebit/platform/macos/workspace_store/store.c",
    "packages/nativebit/platform/macos/workspace_store/store.mbt",
    "docs/files.md",
    "packages/nativebit/filetree/moon.pkg",
    "packages/nativebit/filetree/tree.mbt",
    "packages/nativebit/platform/macos/files/document_native.h",
    "packages/nativebit/platform/macos/files/scan.c",
    "packages/nativebit/platform/macos/files/scan.mbt",
    "packages/nativebit/platform/macos/files/document.c",
    "packages/nativebit/platform/macos/files/document.mbt",
    "packages/nativebit/platform/macos/files/draft.c",
    "packages/nativebit/platform/macos/files/draft.mbt",
    "packages/nativebit/platform/macos/files/file_identity.h",
    "packages/nativebit/platform/services/store/folders.h",
    "platform/common/nb_files.h", "platform/web/files.mjs",
    "platform/web/js/clipboard.mjs",
    "packages/nativebit/platform/macos/files/moon.pkg",
    "packages/nativebit/platform/macos/files/service.mbt",
    "docs/streams.md",
    "packages/nativebit/streams/moon.pkg",
    "packages/nativebit/streams/stream_group.mbt",
    "packages/nativebit/streams/utf8_decoder.mbt",
    "docs/phase8.md",
    "docs/phase9.md",
    "docs/editor.md",
    "packages/nativebit/engine/code_decoration.mbt",
    "docs/terminal.md",
    "packages/nativebit/grammars/moon.pkg",
    "packages/nativebit/grammars/engine.mbt",
    "packages/nativebit/grammars/data.mbt",
    "packages/nativebit/terminal/input.mbt",
    "packages/nativebit/terminal/moon.pkg",
    "packages/nativebit/terminal/parser.mbt",
    "packages/nativebit/terminal/screen.mbt",
    "packages/nativebit/terminal/style.mbt",
    "examples/terminal_demo/input.mbt",
    "examples/terminal_demo/main.mbt",
    "examples/terminal_demo/moon.pkg",
    "examples/terminal_demo/session.mbt",
    "examples/terminal_demo/view.mbt",
    "packages/nativebit/platform/macos/pty/moon.pkg",
    "packages/nativebit/platform/pty/moon.pkg",
    "packages/nativebit/platform/pty/pty.c",
    "packages/nativebit/platform/pty/conpty.c",
    "packages/nativebit/platform/pty/session.mbt",
    "packages/nativebit/platform/windows/pty/moon.pkg",
    "packages/nativebit/platform/windows/pty/session.mbt",
    "packages/nativebit/platform/macos/pty/session.mbt",
    "packages/nativebit/platform/macos/lsp/moon.pkg",
    "packages/nativebit/platform/macos/lsp/client.mbt",
    "platform/common/nb_process.h",
    "docs/studio.md",
    "apps/studio/document.mbt",
    "apps/studio/extensions.mbt",
    "apps/studio/lifecycle.mbt",
    "apps/studio/language.mbt",
    "apps/studio/workspace_language.mbt",
    "apps/studio/language_protocol.mbt",
    "apps/studio/navigation.mbt",
    "apps/studio/references.mbt",
    "apps/studio/project_symbols.mbt",
    "apps/studio/problems.mbt",
    "apps/studio/problem_views.mbt",
    "apps/studio/quick_fix.mbt",
    "apps/studio/rename.mbt",
    "apps/studio/rename_protocol.mbt",
    "apps/studio/rename_view.mbt",
    "apps/studio/navigation_protocol.mbt",
    "apps/studio/main.mbt",
    "apps/studio/recovery.mbt",
    "apps/studio/moon.pkg",
    "apps/studio/search.mbt",
    "apps/studio/search_view.mbt",
    "apps/studio/shell.mbt",
    "apps/studio/state.mbt",
    "apps/studio/view.mbt",
    "docs/ui-testing.md",
    "docs/actions.md",
    "docs/headless.md",
    "apps/peers_app/app.mbt",
    "apps/peers_app/moon.pkg",
    "apps/peers_win/main.mbt",
    "apps/peers_win/moon.pkg",
    "apps/peers/main.mbt",
    "apps/peers/moon.pkg",
    "scripts/check_web_preview.py",
    "scripts/check_web_preview.cjs",
    "scripts/package_sdk.py",
    "scripts/package_app.py", "scripts/linux_install.sh.in",
    "scripts/first_frame.mjs", "scripts/static_page.mjs",
    "scripts/dev_nativebit.py",
    "scripts/local_server.py",
    "docs/package-app.md",
    "docs/dev-restart.md",
    "scripts/build_macos_host.sh",
    "scripts/build_windows_host.py",
    "platform/common/nb_damage.h",
    "platform/common/nb_packet.h",
    "platform/windows/native/tests/test_win_damage.cpp",
    "platform/windows/native/tests/test_win_web_state.cpp",
    "platform/common/nb_wire.h",
    "platform/common/nb_ax_wire.h",
    "platform/common/nb_text_ranges.h",
    "platform/common/tests/test_text_ranges.c",
    "templates/counter/moon.mod.in",
    "templates/counter/nativebit.json.in",
    "templates/counter/app/counter.mbt.in",
    "templates/counter/app/counter_wbtest.mbt.in",
    "templates/counter/app/counter_kit_wbtest.mbt.in",
    "docs/testing.md",
    *(f"packages/nativebit/testkit/{name}" for name in ("moon.pkg", "testkit.mbt", "steps.mbt", "reads.mbt", "fakes.mbt", "mistakes.mbt")),
    "docs/faults.md",
    *(f"packages/nativebit/faults/{name}" for name in ("moon.pkg", "faults.mbt")),
    "packages/nativebit/signal/test_name.mbt",
    *(f"templates/counter/web/{name}.in" for name in ("index.html", "app.mjs")),
    *(f"packages/nativebit/task/{name}" for name in ("moon.pkg", "task_slot.mbt", "task_group.mbt")),
    *(f"packages/nativebit/host/{name}" for name in ("moon.pkg", "ax_packet.mbt", "dispatch.mbt",
                                          "host_port.mbt", "host_protocol.mbt", "shell_caps.mbt")),
    *(f"packages/nativebit/host/menu_codec/{name}" for name in ("moon.pkg", "menu.mbt")),
    *(f"packages/nativebit/host/clip_codec/{name}" for name in ("moon.pkg", "clip.mbt")),
    *(f"packages/nativebit/signal_desktop/{name}" for name in ("moon.pkg", "window.mbt", "group.mbt", "dialogs.mbt", "drive.mbt", "headless.mbt")),
    *(f"packages/nativebit/signal_persist/{name}" for name in ("moon.pkg", "bundle.mbt", "persist.mbt", "dev_state.mbt")),
    *(f"packages/nativebit/signal_inspector/{name}" for name in ("moon.pkg", "inspector.mbt")),
    *(f"packages/nativebit/emoji/{name}" for name in ("moon.pkg", "emoji.mbt", "emoji_data.mbt", "LICENSE-UNICODE")),
    *(f"packages/nativebit/graphemes/{name}" for name in ("moon.pkg", "graphemes.mbt", "tables.mbt", "LICENSE-UNICODE")),
    *(f"packages/nativebit/math/{name}" for name in ("moon.pkg", "font.mbt", "pack.mbt", "parse.mbt", "layout.mbt", "view.mbt", "LICENSE-OFL")),
    "docs/math.md",
    "docs/sheets.md", "packages/nativebit/sheets/book.mbt",
    *(f"packages/nativebit/diagram/{name}" for name in ("moon.pkg", "reader.mbt", "flowchart.mbt", "layout.mbt", "draw.mbt", "view.mbt")),
    "docs/diagram.md",
    *(f"packages/nativebit/effect/{name}" for name in ("moon.pkg", "number.mbt", "vector.mbt", "effect.mbt", "print.mbt", "run.mbt")),
    "packages/nativebit/widgets/command_registry.mbt",
    *(f"packages/nativebit/widgets/{name}.mbt" for name in ("data_grid", "grid_resize", "date_picker", "form")),
    "packages/nativebit/widgets/inspector_panel.mbt",
    *(f"packages/nativebit/host/dialog_codec/{name}" for name in ("moon.pkg", "wire.mbt")),
    "packages/nativebit/host/file_dialog.mbt",
    "packages/nativebit/widgets/moon.pkg",
    "packages/nativebit/widgets/command_palette.mbt",
    "packages/nativebit/platform/macos/moon.pkg",
    "packages/nativebit/platform/macos/signal_host.mbt",
    "packages/nativebit/platform/macos/signal_toolbar.mbt",
    *(f"packages/nativebit/widgets/editor_{name}.mbt" for name in ("model", "view", "highlight", "search",
        "assist", "assist_diagnostics", "assist_moonbit", "fold", "multi", "tools")),
    "packages/nativebit/picture/moon.pkg", "packages/nativebit/picture/picture.mbt",
    "packages/nativebit/picture/load.mbt",
    "packages/nativebit/platform/desktop_picture/moon.pkg",
    "packages/nativebit/platform/desktop_picture/disk.mbt",
    "packages/nativebit/platform/desktop_picture/cache.c",
    "packages/nativebit/http/moon.pkg",
    "packages/nativebit/http/request.mbt",
    "packages/nativebit/http/port.mbt",
    "packages/nativebit/http/sse.mbt",
    "packages/nativebit/tcp/moon.pkg", "packages/nativebit/tcp/connection.mbt",
    "packages/nativebit/platform/desktop_tcp/moon.pkg",
    "packages/nativebit/platform/desktop_tcp/client.mbt",
    "platform/common/nb_tcp.h", "platform/macos/native/nb_tcp.m", "platform/windows/native/nb_win_tcp.cpp",
    "packages/nativebit/platform/desktop_http/moon.pkg",
    "packages/nativebit/platform/desktop_http/transport.mbt",
    "platform/common/nb_http.h", "platform/common/nb_proxy.h", "platform/common/nb_upload.h",
    "platform/macos/native/nb_http.m",
    "platform/macos/native/nb_connection.h",
    "platform/macos/native/nb_socket.m", "platform/windows/native/nb_win_socket.cpp", "platform/web/socket.mjs",
    *(f"packages/nativebit/{p}/socket.mbt" for p in ("http","platform/desktop_http","platform/web_http")),
    "platform/windows/native/nb_win_http.cpp", "platform/windows/native/nb_win_print.cpp",
    "packages/nativebit/platform/web_http/moon.pkg",
    "packages/nativebit/platform/web_http/transport.mbt",
    "platform/web/http_client.mjs",
    "docs/images.md",
    "docs/effects.md",
    "packages/nativebit/compress/decode.mbt",
    *(f"packages/nativebit/exr/{name}" for name in ("moon.pkg", "decode.mbt", "piz.mbt", "LICENSE.openexr-images")),
    "packages/nativebit/digest/digest.mbt",
    "packages/nativebit/platform/entropy/entropy.mbt",
    "packages/nativebit/platform/entropy/entropy.c",
    "platform/web/entropy.mjs",
    "packages/nativebit/compress/encode.mbt",
    "docs/sound.md", "docs/hardware.md",
    "platform/common/nb_families.h", "platform/macos/native/nb_families.m",
    "platform/windows/native/nb_win_families.cpp", "platform/linux/native/nb_families.inc",
    "packages/nativebit/platform/desktop_fonts/moon.pkg", "packages/nativebit/platform/desktop_fonts/names.mbt",
    "platform/common/nb_hardware.h", "platform/common/nb_serial.h", "packages/nativebit/hardware/devices.mbt", "platform/web/hardware.mjs",
    "platform/windows/native/nb_win_speech.cpp", "platform/macos/native/nb_speech.m",
    *(f"packages/nativebit/{p}/speech.mbt" for p in ("sound", "platform/sound", "platform/web_sound")),
    "platform/windows/native/nb_win_playing.cpp",
    "platform/macos/native/nb_playing.m",
    *(f"packages/nativebit/{p}/panel.mbt" for p in ("sound", "platform/sound", "platform/web_sound")),
    "packages/nativebit/sound/clip.mbt",
    "packages/nativebit/sound/samples.mbt",
    "packages/nativebit/sound/peaks.mbt",
    *(f"packages/nativebit/{p}/{f}.mbt" for f in ("stream", "devices") for p in ("sound", "platform/sound", "platform/web_sound")),
    "platform/common/nb_stream.h",
    "packages/nativebit/sound/input.mbt",
    "packages/nativebit/platform/sound/input.mbt",
    "packages/nativebit/platform/web_sound/input.mbt",
    "platform/common/nb_capture.h",
    "platform/common/nb_samples.h",
    "packages/nativebit/signal/turn_stage.mbt",
    "packages/nativebit/platform/stall/moon.pkg", "packages/nativebit/platform/stall/watch.mbt",
    "packages/nativebit/platform/stall/watch.c",
    "packages/nativebit/sound/wav.mbt",
    "packages/nativebit/platform/sound/native.mbt",
    "platform/macos/native/nb_sound.m",
    "packages/nativebit/sound/track.mbt",
    "packages/nativebit/signal/track.mbt",
    "packages/nativebit/platform/sound/alert.c",
    "docs/video.md",
    "docs/host-views.md",
    "docs/web-page.md",
    "packages/nativebit/signal/web_page.mbt",
    "packages/nativebit/signal/web_download.mbt", "packages/nativebit/signal/web_script.mbt",
    "packages/nativebit/signal/web_header.mbt",
    "packages/nativebit/platform/macos/web_page.mbt",
    "packages/nativebit/platform/web_signal/web_page.mbt",
    "packages/nativebit/engine/host_box.mbt",
    "packages/nativebit/signal/host_view.mbt",
    "packages/nativebit/platform/macos/host_views.mbt",
    "platform/macos/native/nb_views_macos.h",
    "platform/macos/native/nb_views_macos.m",
    "platform/macos/native/nb_web_file.h",
    "platform/macos/native/nb_web_file.m",
    "platform/macos/native/nb_web_page.m",
    "packages/nativebit/signal/video.mbt",
    *(f"packages/nativebit/{p}/stills.mbt" for p in ("signal", "platform/video", "platform/web_signal")),
    "platform/macos/native/nb_stills.m",
    "packages/nativebit/widgets/video.mbt",
    "packages/nativebit/platform/video/moon.pkg",
    "packages/nativebit/platform/video/player.mbt",
    "packages/nativebit/platform/web_signal/video.mbt",
    "platform/web/video.mjs",
    "platform/web/camera.mjs", "packages/nativebit/signal/camera.mbt",
    "packages/nativebit/signal/screen.mbt", "packages/nativebit/platform/video/screen.mbt",
    "packages/nativebit/platform/video/camera.mbt", "packages/nativebit/platform/web_signal/camera.mbt",
    "platform/macos/native/nb_camera.m", "platform/windows/native/nb_win_camera.cpp", "platform/windows/native/nb_win_screen.cpp",
    "platform/macos/native/nb_capture.h", "platform/macos/native/nb_capture.m", "platform/macos/native/nb_screen.m",
    "packages/nativebit/platform/web_sound/moon.pkg",
    "packages/nativebit/platform/web_sound/port.mbt",
    "platform/web/sound.mjs",
    "platform/web/window.mjs", "packages/nativebit/signal_desktop/settings.mbt",
    *(f"packages/nativebit/platform/{p}/settings.mbt" for p in ("macos", "windows/core", "web_signal")),
    "platform/web/host_views.mjs", "platform/web/island.mjs", "platform/web/web_images.mjs",
    "platform/web/web_page.mjs",
    "packages/nativebit/platform/web_signal/host_views.mbt",
    "platform/macos/native/nb_video_macos.m",
    "platform/windows/native/nb_win_video.cpp",
    "platform/windows/native/nb_win_sound.cpp",
    "platform/windows/native/nb_win_views.cpp",
    "platform/windows/native/nb_win_views.h",
    "platform/windows/native/nb_win_web_loader.cpp",
    "platform/windows/native/nb_win_web_page.cpp",
    "platform/windows/native/nb_win_web_file.cpp",
    "platform/windows/native/nb_win_web_view.cpp",
    "packages/nativebit/platform/windows/core/web_page.mbt",
    "platform/windows/native/nb_win_web.h",
    "platform/windows/native/nb_win_web_state.h",
    "platform/windows/native/nb_wv2_api.h",
    "platform/windows/native/views.manifest",
    "platform/web/image_decoder.mjs",
    "platform/web/fonts.mjs",
    "packages/nativebit/platform/web_signal/fonts.mbt",
    "platform/apple/native/nb_apple_image.m",
    "platform/apple/native/nb_apple_effect.m",
    "platform/windows/native/nb_win_image.cpp",
    "platform/windows/native/nb_win_effect.cpp",
    "platform/common/nb_image.h",
    "platform/apple/native/nb_apple_outline.m",
    "platform/windows/native/nb_win_outline.cpp",
    "platform/common/nb_outline.h",
    "packages/nativebit/platform/internal/bindings/moon.pkg",
    "packages/nativebit/platform/internal/bindings/host_offscreen.mbt",
    "packages/nativebit/platform/internal/bindings/capture.mbt",
    "packages/nativebit/platform/internal/bindings/host_input.mbt",
    "packages/nativebit/platform/internal/bindings/host_dispatch.mbt",
    "packages/nativebit/platform/internal/bindings/host_text.mbt",
    "packages/nativebit/platform/internal/bindings/host_images.mbt",
    "packages/nativebit/platform/internal/bindings/host_surfaces.mbt",
    "packages/nativebit/platform/internal/bindings/host_views.mbt",
    "packages/nativebit/platform/internal/bindings/fonts.mbt",
    "packages/nativebit/platform/outline/moon.pkg",
    "packages/nativebit/platform/outline/outline.mbt",
    "platform/common/nb_pixels.h",
    "platform/common/nb_frames.h", "platform/common/nb_frames.inc",
    "platform/common/nb_backdrop_blur.h",
    "platform/common/nb_visual.h",
    "platform/common/nb_filters.h",
    "packages/nativebit/engine/continuous.mbt",
    "packages/nativebit/engine/text_shadow.mbt",
    "packages/nativebit/signal/text_shadow.mbt",
    "platform/common/nb_box_fill.h",
    "platform/common/nb_clips.h",
    "platform/common/nb_strokes.h",
    *(f"packages/nativebit/engine/{name}.mbt" for name in ("backdrop_blur", "box_fill","box_fill_wire", "stroke", "stroke_wire", "stroke_scene")),
    *(f"packages/nativebit/engine/{name}.mbt" for name in ("pixel_port", "pixel_view", "image_port", "effect_port")),
    *(f"packages/nativebit/signal/{name}.mbt" for name in ("picture", "canvas", "image", "effect")),
    "packages/nativebit/widgets/image.mbt",
    *(f"packages/nativebit/platform/macos/{name}.mbt" for name in ("host_images", "signal_pictures")),
    *(f"packages/nativebit/platform/effects/{name}" for name in ("moon.pkg", "port.mbt", "file_hover.mbt")),
    "packages/nativebit/signal/file_zone.mbt",
    "packages/nativebit/platform/windows/core/host_images.mbt",
    "packages/nativebit/platform/windows/signal/signal_pictures.mbt",
    *(f"packages/nativebit/platform/web_core/{name}.mbt" for name in ("pixel_port", "image_port", "effect_port", "outline_port")),
    "platform/web/effects.mjs",
    "platform/web/box_effects.mjs",
    "platform/web/wide.mjs",
    "packages/nativebit/wide/exr.mbt",
    *(f"packages/nativebit/{folder}/{name}" for folder in ("platform/wide", "wide") for name in ("moon.pkg", "wide.mbt")),
    "platform/web/text_outlines.mjs",
    "packages/nativebit/platform/web_signal/surface_entry.mbt",
    "packages/nativebit/platform/macos/signal_windows.mbt",
    "packages/nativebit/platform/macos/toolbar.mbt",
    *(f"packages/nativebit/platform/windows/core/{name}" for name in ("moon.pkg", "host.mbt")),
    *(f"packages/nativebit/platform/windows/signal/{name}" for name in ("moon.pkg", "signal_host.mbt", "signal_windows.mbt")),
    *(f"packages/nativebit/signal_host/{name}" for name in ("moon.pkg", "signal_host.mbt")),
    *(f"packages/nativebit/platform/web_core/{name}" for name in (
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
    *(f"apps/gallery_app/{name}"
      for name in ("moon.pkg", "gallery.mbt", "gallery_wbtest.mbt", "harness_wbtest.mbt",
                   "layers_parity_wbtest.mbt", "overlay_host_wbtest.mbt")),
    *(f"apps/logviewer_app/{name}" for name in ("moon.pkg", "logviewer.mbt", "logviewer_wbtest.mbt",
                                                    "rig_wbtest.mbt", "rule_l_wbtest.mbt", "smoke_wbtest.mbt")),
    *(f"apps/explorer_app/{name}"
      for name in ("moon.pkg", "app.mbt", "explorer.mbt", "view.mbt", "desktop_files.mbt",
                   "search.mbt", "sort.mbt", "tasks.mbt", "import_files.mbt",
                   "replay_wbtest.mbt", "import_wbtest.mbt", "search_wbtest.mbt",
                   "search_budget_wbtest.mbt", "sort_wbtest.mbt", "navigation_wbtest.mbt",
                   "clipboard_wbtest.mbt", "settings_wbtest.mbt", "tree_wbtest.mbt",
                   "desktop_wbtest.mbt", "smoke_wbtest.mbt")),
    "packages/nativebit/signal/moon.pkg",
    "packages/nativebit/signal/app_input.mbt",
    "packages/nativebit/platform/web_signal/moon.pkg",
    "packages/nativebit/platform/web_signal/signal_driver.mbt",
    "packages/nativebit/platform/web_signal/entry.mbt",
    "packages/nativebit/platform/web_signal/files.mbt",
    "packages/nativebit/platform/web_signal/post.mbt",
    "packages/nativebit/platform/web_signal/ext_entry.mbt",
    *(f"packages/nativebit/signal_work/{name}" for name in ("moon.pkg", "frame_work.mbt", "streams.mbt", "entity.mbt", "tasks.mbt",
                                         "replace_stream.mbt", "append_stream.mbt")),
    *(f"packages/nativebit/signal_replay/{name}" for name in ("moon.pkg", "replay.mbt", "ext.mbt", "window.mbt")),
    "templates/explorer/macos/moon.pkg.in",
    "templates/explorer/windows/moon.pkg.in",
    *(f"templates/explorer/desktop/{name}.in"
      for name in ("moon.pkg", "desktop.mbt", "desktop_wbtest.mbt", "explorer_file.c",
                   "session.mbt", "session_wbtest.mbt", "preferences.mbt",
                   "preferences_wbtest.mbt", "explorer_prefs.c", "window.mbt")),
    *(f"templates/explorer/web/{name}.in"
      for name in ("index.html", "app.mjs", "files.mjs", "files-worker.mjs", "files.mbt")),
}


def describe(archive: ZipFile) -> dict:
    names = set(archive.namelist())
    if len(names) != len(archive.infolist()):
        raise ValueError("duplicate SDK archive entry")
    if missing := REQUIRED - names:
        raise ValueError(f"missing SDK files: {sorted(missing)}")
    sdk = archive.read("moon.mod").decode()
    if field(sdk, "name") != "z23cc/nativebit":
        raise ValueError("expected z23cc/nativebit in moon.mod")
    consumer_module(archive.read("templates/counter/moon.mod.in").decode(), sdk)
    hashes = {}
    for name in sorted(names - {MANIFEST}):
        path = PurePosixPath(name)
        if (
            not path.parts
            or path.is_absolute()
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


def verify_archive(archive: ZipFile) -> None:
    if MANIFEST not in archive.namelist():
        raise ValueError(f"missing {MANIFEST}")
    if json.loads(archive.read(MANIFEST)) != describe(archive):
        raise ValueError(
            "SDK manifest mismatch: check module, version, targets and file digests"
        )


def verify(path: Path) -> None:
    with ZipFile(path) as archive:
        verify_archive(archive)


def build_installer(package: Path, output: Path) -> None:
    # Bundle the verifier with the installer so installation runs no code from the input ZIP.
    with ZipFile(package) as source, ZipFile(output, "w") as app:
        for script in ("install_sdk.py", "package_sdk.py", "nativebit.py", "sdk_snapshot.py"):
            name = "__main__.py" if script == "install_sdk.py" else script
            app.writestr(ZipInfo(name), source.read("scripts/" + script), compress_type=ZIP_DEFLATED)


def build() -> Path:
    dist = SDK / "_build/dist"
    dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist) as staging:
        subprocess.run(
            ["moon", "package", "--frozen", "--target-dir", staging], cwd=SDK, check=True
        )
        (package,) = (Path(staging) / "publish").glob("*.zip")
        # A consumer supplies its own workspace. Keep the repository's members local.
        standalone = Path(staging) / "standalone.zip"
        with ZipFile(package) as source, ZipFile(standalone, "w") as archive:
            for entry in source.infolist():
                if entry.filename != "moon.work":
                    archive.writestr(entry, source.read(entry))
        package = standalone
        with ZipFile(package, "a") as archive:
            if MANIFEST in archive.namelist():
                raise ValueError(f"unexpected pre-existing {MANIFEST}")
            manifest = describe(archive)
            payload = json.dumps(manifest, ensure_ascii=False, sort_keys=True, indent=2) + "\n"
            archive.writestr(ZipInfo(MANIFEST), payload, compress_type=ZIP_DEFLATED)
        verify(package)
        installer = Path(staging) / "install-sdk.pyz"
        build_installer(package, installer)
        installer.replace(dist / installer.name)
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
