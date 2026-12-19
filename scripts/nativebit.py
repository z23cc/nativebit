#!/usr/bin/env python3
"""Create, diagnose, develop and package standalone NativeBit apps."""

from __future__ import annotations

import argparse
import functools
import http.server
import io
import json
import mimetypes
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple

if __name__ == "__main__":
    sys.dont_write_bytecode = True

SDK = Path(__file__).resolve().parents[1]
WEB_HOST_FILES = tuple(
    f"platform/web/js/nb_{name}.mjs"
    for name in ("web_host", "input_ime", "aria_mirror", "canvas_renderer", "text_shaper", "wire")
)
# The counter template holds the module files shared by every template.
TEMPLATE = SDK / "templates/counter"
# Elm platform entry points for the templates whose apps still run on Elm. A template moves to
# the counter's entries when its app switches to Signal; the folder goes with the last one.
ELM_TEMPLATE = SDK / "templates/elm"
ELM_DEFAULTS = {
    "RUN": "run",
    "DESKTOP_APP_ARGS": "",
    "DESKTOP_SETUP": "",
    "WEB_APP_ARGS": "",
    "COMMANDS": "",
    "WEB_FACTORY": "@element.Runtime::new",
    "WEB_ELEMENT_IMPORT": '  "z23cc/nativebit/element",\n',
}
WEB_VIEWPORT = """\
  on_viewport=(rt, w_px, h_px, scale) => {
    if @app.resize(rt.state(), w_px, h_px, scale) is Some(msg) {
      rt.dispatch_msg(msg)
    }
  },
"""


class Starter(NamedTuple):
    """A template. On the Signal entries (base TEMPLATE) the app package provides
    `LOAD(platform~ : String) -> APP_TYPE raise` and `APP_TYPE::host(self) -> RuntimeHost`;
    `templates` supplies `probe()` for macOS and `probe()` plus `smoke()` for Windows."""

    app: Path  # moon.pkg and *.mbt sources copied verbatim into app/
    templates: Path  # platform templates supplementing or overriding shared files
    values: dict[str, str]  # @@NB_<KEY>@@ placeholder values
    base: Path = ELM_TEMPLATE  # platform entry points the templates supplement


TEMPLATES = {
    "counter": Starter(
        app=TEMPLATE / "app",
        templates=TEMPLATE,
        values={
            "MODULE": "outside/counter",
            "LOAD": "@app.Counter::load",
            "APP_TYPE": "@app.Counter",
            "MACOS_PROBE_IMPORTS": '  "z23cc/nativebit/host",\n',
            "WINDOWS_PROBE_IMPORTS": '  "z23cc/nativebit/host",\n  "z23cc/nativebit/signal_host",\n',
            "TITLE": "NativeBit Counter",
            "WIDTH": "480",
            "HEIGHT": "320",
        },
        base=TEMPLATE,
    ),
    "gallery": Starter(
        app=SDK / "examples/gallery_app",
        templates=SDK / "templates/gallery",
        values={
            "MODULE": "outside/gallery",
            "APP": "gallery_app",
            "STATE": "@app.State",
            "INITIAL": "@app.initial_state()",
            "WEB_INITIAL": "@app.initial_state(width=vw, height=vh)",
            "WEB_DRIVER": "\n  nbax_v4=true,\n" + WEB_VIEWPORT,
            "DESKTOP_OPTIONS": ", nbax_v4=true",
            "TITLE": "NativeBit Gallery",
            "WIDTH": "960",
            "HEIGHT": "720",
            "WINDOWS_PROBE_IMPORTS": "",
        },
    ),
    "logviewer": Starter(
        app=SDK / "examples/logviewer_app",
        templates=SDK / "templates/logviewer",
        values={
            "MODULE": "outside/logviewer",
            "APP": "logviewer_app",
            "STATE": "@app.State",
            "INITIAL": "@app.initial_state(width=1060.0, height=720.0)",
            "WEB_INITIAL": "@app.initial_state(width=vw, height=vh)",
            "WEB_DRIVER": "\n" + WEB_VIEWPORT,
            "WEB_FACTORY": "driver.runtime_with_commands",
            "WEB_ELEMENT_IMPORT": "",
            "RUN": "run_with_commands",
            "COMMANDS": ", @app.commands()",
            "DESKTOP_OPTIONS": "",
            "TITLE": "NativeBit Logs",
            "WIDTH": "1060",
            "HEIGHT": "720",
            "WINDOWS_PROBE_IMPORTS": "",
        },
    ),
    "explorer": Starter(
        app=SDK / "examples/explorer_app",
        templates=SDK / "templates/explorer",
        values={
            "MODULE": "outside/explorer",
            "APP": "explorer_app",
            "DESKTOP_APP_ARGS": (
                "now_ms=() => {\n    @host.host_now_ns().to_double() / 1_000_000.0\n  }"
            ),
            "WEB_APP_ARGS": "now_ms=explorer_now_ms",
            "STATE": "@app.State",
            "DESKTOP_SETUP": (
                "let launch = @desktop.start()\n    defer launch.dispose()\n    "
                "let files = @host.FileInbox::new()\n    "
                "let source = @element.WindowSource::new(\n      "
                "state => launch.events(state, () => files.choose(), () => files.take()),\n      "
                "active=() => launch.active(),\n    )\n    "
            ),
            "INITIAL": "launch.initial()",
            "WEB_INITIAL": "@app.initial_state(width=vw, height=vh)",
            "WEB_DRIVER": "\n  nbax_v4=true,\n" + WEB_VIEWPORT,
            "WEB_FACTORY": "driver.runtime_with_commands",
            "WEB_ELEMENT_IMPORT": "",
            "RUN": "run_with_commands",
            "COMMANDS": ", @app.commands(), frame_task=@app.frame_task",
            "DESKTOP_OPTIONS": (
                ", nbax_v4=true, files~, source~"
            ),
            "TITLE": "NativeBit Explorer",
            "WIDTH": "1100",
            "HEIGHT": "740",
            "WINDOWS_PROBE_IMPORTS": "",
        },
    ),
}
PLACEHOLDER = re.compile(r"@@NB_([A-Z_]+)@@")


def field(manifest: str, name: str) -> str:
    match = re.search(rf'^\s*{name}\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if not match:
        raise ValueError(f"missing {name} in moon.mod")
    return match[1]


def consumer_module(project: str, sdk: str) -> str:
    # moon work use can override even an incompatible version with just a warning.
    name = field(sdk, "name")
    expected = f"{name}@{field(sdk, 'version')}"
    imports = re.findall(r"\bimport\s*\{([^}]*)\}", re.sub(r"//.*", "", project))
    deps = [dep for block in imports for dep in re.findall(r'"([^"]+)"', block)]
    if [dep for dep in deps if dep.startswith(name + "@")] != [expected]:
        raise ValueError(f"consumer moon.mod must import {expected}")
    return field(project, "name")


def module_name(manifest: Path) -> str:
    return consumer_module(
        manifest.read_text(encoding="utf-8"), (SDK / "moon.mod").read_text(encoding="utf-8")
    )


def template_files(name: str) -> dict[Path, bytes]:
    starter = TEMPLATES[name]
    values = {"DESKTOP_SETUP": ""} | starter.values
    if starter.base == ELM_TEMPLATE:
        values = ELM_DEFAULTS | values
        values["DESKTOP_COMMANDS"] = values["COMMANDS"].replace(", ", ",\n      ")
        values["DESKTOP_OPTIONS"] = values["DESKTOP_OPTIONS"].replace(", ", ",\n      ")
    else:
        values = {"MACOS_PROBE_IMPORTS": "", "WINDOWS_PROBE_IMPORTS": ""} | values
    used = set()

    def render(source: Path) -> bytes:
        def value(match: re.Match) -> str:
            if match[1] not in values:
                raise ValueError(f"unknown template placeholder {match[0]} in {source}")
            used.add(match[1])
            return values[match[1]]

        return PLACEHOLDER.sub(value, source.read_text(encoding="utf-8")).encode()

    files = {}
    for source in sorted(TEMPLATE.glob("*.in")):
        files[source.relative_to(TEMPLATE).with_suffix("")] = render(source)
    for source in sorted(starter.base.rglob("*.in")):
        relative = source.relative_to(starter.base)
        if len(relative.parts) > 1 and relative.parts[0] != "app":
            files[relative.with_suffix("")] = render(source)
    if starter.templates != TEMPLATE:
        for source in sorted(starter.templates.rglob("*.in")):
            files[source.relative_to(starter.templates).with_suffix("")] = render(source)
    if unused := set(values) - used:
        raise ValueError(f"unused template values: {sorted(unused)}")
    # App sources are copied verbatim: moon.pkg and every .mbt file, tests included.
    app = starter.app
    if not (app / "moon.pkg").is_file() and not (app / "moon.pkg.in").is_file():
        raise ValueError(f"missing {name} app sources: {app}")
    for source in sorted(app.iterdir()):
        dest = source.name.removesuffix(".in")
        if source.is_file() and (dest == "moon.pkg" or dest.endswith(".mbt")):
            files[Path("app", dest)] = source.read_bytes()
    consumer_module(
        files[Path("moon.mod")].decode(), (SDK / "moon.mod").read_text(encoding="utf-8")
    )
    return files


def within_directory(path: Path, directory: Path) -> bool:
    """Compare resolved paths, including alternate spellings on case-insensitive volumes."""
    path = path.resolve()
    directory = directory.resolve()
    if path.is_relative_to(directory):
        return True
    if not directory.is_dir():
        return False
    return any(parent.exists() and parent.samefile(directory) for parent in (path, *path.parents))


def new(project: Path, template: str) -> None:
    if within_directory(project, SDK):
        raise ValueError("new requires a project outside the NativeBit SDK")
    files = template_files(template)
    project.mkdir()
    for relative, data in files.items():
        dest = project / relative
        dest.parent.mkdir(exist_ok=True)
        with dest.open("xb") as out:
            out.write(data)
    with (project / ".gitignore").open("x", encoding="utf-8") as ignore:
        ignore.write("_build/\n")
    print(f"Created {project}")


def check(work: Path, project: Path) -> None:
    app = project / "app"
    subprocess.run(
        ["moon", "check", "--frozen", "--no-mbti", "--deny-warn", "--target", "all", app],
        cwd=work,
        check=True,
    )
    if (project / "desktop/desktop_wbtest.mbt").is_file():
        subprocess.run(
            ["moon", "test", "--frozen", "--target", "native", project / "desktop"],
            cwd=work,
            check=True,
        )
    result = subprocess.run(
        ["moon", "test", "--frozen", "--target", "all", app],
        cwd=work,
        check=False,
        stdout=subprocess.PIPE,
        encoding="utf-8",
    )
    print(result.stdout, end="")
    result.check_returncode()
    passed = set(
        re.findall(
            r"^Total tests: \d+, passed: [1-9]\d*, failed: 0[^\n]*\[([\w-]+)\]$",
            result.stdout,
            re.MULTILINE,
        )
    )
    missing = {"wasm", "wasm-gc", "js", "native"} - passed
    if missing:
        raise ValueError("no passing tests for " + ", ".join(sorted(missing)))


def artifact(output: str, package: str, backend: str, work: Path) -> Path:
    artifacts = []
    for line in output.splitlines():
        item = json.loads(line)
        if (
            isinstance(item, dict)
            and item.get("$message_type") == "artifact"
            and item.get("package") == package
            and item.get("target_backend") == backend
        ):
            artifacts.append(item.get("path"))
    if len(artifacts) != 1 or not isinstance(artifacts[0], str):
        raise ValueError(f"expected one {backend} build artifact for {package}")
    path = (work / artifacts[0]).resolve()
    if not path.is_relative_to(work.resolve()) or not path.is_file():
        raise ValueError(f"missing or external build artifact: {path}")
    return path


def build_app(
    work: Path, project: Path, module: str, target: str, *, release: bool = False
) -> Path:
    entry = project / target
    env = os.environ.copy()
    backend = "native"
    flags = ["--release", "--strip"] if release or target == "web" else []
    if target == "macos":
        subprocess.run(
            ["bash", SDK / "scripts/build_macos_host.sh", "--build-root", work],
            cwd=work,
            check=True,
        )
    elif target == "windows":
        cc = shutil.which("cl.exe")
        if not cc:
            raise ValueError("Windows requires an x64 Visual Studio developer shell")
        env["MOON_CC"] = cc
        subprocess.run(
            [
                sys.executable,
                "-B",
                SDK / "scripts/build_windows_host.py",
                "--build-only",
                "--build-root",
                work,
            ],
            cwd=work,
            check=True,
        )
    else:
        backend = "wasm-gc"
    build = subprocess.run(
        [
            "moon",
            "build",
            "--frozen",
            "--deny-warn",
            "--output-json",
            "--target",
            backend,
            *flags,
            entry,
        ],
        cwd=work,
        env=env,
        check=False,
        stdout=subprocess.PIPE,
        encoding="utf-8",
    )
    if build.returncode:
        print(build.stdout, file=sys.stderr, end="")
        build.check_returncode()
    return artifact(build.stdout, f"{module}/{target}", backend, work)


def web_assets(project: Path, sdk: Path) -> list[Path]:
    web = project / "web"
    entry = (web / "app.mjs").read_text(encoding="utf-8")
    assets = ["index.html", "app.mjs"]
    if (web / "files.mbt").is_file() or "./files.mjs" in entry:
        files = web / "files.mjs"
        if not files.is_file():
            raise ValueError("missing web/files.mjs required by the Explorer entry point")
        assets.append(files.name)
        # Ship the known asset even if the project customizes how its URL is built.
        # Older FileReader-only entries have no worker and need no migration.
        worker = web / "files-worker.mjs"
        if worker.is_file():
            assets.append(worker.name)
        elif re.search(
            r"""\bnew\s+(?:URL|Worker)\s*\(\s*(["'`])(?:\./)?files-worker\.mjs\1""",
            entry + "\n" + files.read_text(encoding="utf-8"),
        ):
            raise ValueError("missing web/files-worker.mjs required by the Explorer entry point")
    sources = [web / name for name in assets]
    if "./js/http_client.mjs" in entry:
        sources.append(sdk / "platform/web/http_client.mjs")
    host_files = {sdk / name for name in WEB_HOST_FILES}
    host_files.update((sdk / "platform/web/js").glob("nb_*.mjs"))
    sources.extend(sorted(host_files))
    for source in sources:
        if not source.is_file():
            raise ValueError(f"missing Web asset: {source}")
    return sources


def stage_web(site: Path, project: Path, wasm: Path) -> None:
    (site / "js").mkdir(parents=True)
    for source in web_assets(project, SDK):
        folder = site if source.parent == project / "web" else site / "js"
        shutil.copyfile(source, folder / source.name)
    shutil.copyfile(wasm, site / "web.wasm")


def serve_web(work: Path, project: Path, wasm: Path) -> None:
    site = work / "site"
    stage_web(site, project, wasm)
    mimetypes.add_type("text/javascript", ".mjs")
    mimetypes.add_type("application/wasm", ".wasm")
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(site))
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        print(f"http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


def desktop_target() -> str:
    return {"darwin": "macos", "win32": "windows"}.get(sys.platform, "")


def doctor_tools(target: str) -> None:
    tools = ["moon"]
    if target == "macos":
        tools.extend(["bash", "xcrun", "clang"])
    elif target == "windows":
        tools.append("cl.exe")
    elif not target:
        compiler = "cl.exe" if sys.platform == "win32" else "cc"
        tools.extend(["node", os.getenv("MOON_CC") or compiler])
    for tool in tools:
        location = shutil.which(tool)
        if not location:
            raise ValueError(f"missing tool: {tool}. Install it or check PATH.")
        print(f"{tool}: {location}")


def require_entry(project: Path, name: str) -> None:
    entry = project / name
    if not (entry / "moon.pkg").is_file():
        raise ValueError(
            f"missing {name}/moon.pkg in {project}. Choose an existing target or restore its entry."
        )
    if not any(
        path.is_file() and not path.name.endswith(("_test.mbt", "_wbtest.mbt"))
        for path in entry.glob("*.mbt")
    ):
        raise ValueError(f"missing {name} sources in {project}. Restore the entry's .mbt files.")


def preflight(
    project: Path, command: str, target: str = "", *, sdk: Path = SDK, locked: bool = False
) -> str:
    import sdk_snapshot

    if within_directory(project, sdk):
        raise ValueError(f"{command} requires a project outside the NativeBit SDK")
    if command not in ("check", "probe") or locked:
        marker = project / "nativebit.json"
        if sdk_snapshot.read_json(marker) != {"format": 1}:
            raise ValueError(f"expected a format 1 nativebit.json: {marker}")
    metadata = (sdk / "moon.mod").read_text(encoding="utf-8")
    name, version = field(metadata, "name"), field(metadata, "version")
    if name != "z23cc/nativebit":
        raise ValueError(f"expected z23cc/nativebit in {sdk / 'moon.mod'}")
    record = sdk_snapshot.identify(sdk, name, version)
    module = consumer_module((project / "moon.mod").read_text(encoding="utf-8"), metadata)
    require_entry(project, "app")
    if command == "doctor":
        identity = f"SHA-256 {record['sha256']}" if record else "source checkout (no manifest)"
        print(f"SDK {name}@{version} {identity} at {sdk}")
        print(f"Project {module} at {project}")
        if not (project / sdk_snapshot.LOCK).exists():
            print("No nativebit.lock. Verify the app before pinning an extracted SDK.")
    sdk_snapshot.check(project, sdk, record, command=command, locked=locked)
    if not target and command in ("run", "probe", "dev"):
        raise ValueError(f"{command} requires macOS or Windows x64. For Web use run PROJECT --target web.")
    if target:
        require_entry(project, target)
        if not (sdk / "platform" / target / "moon.pkg").is_file():
            raise ValueError(f"missing SDK platform/{target}/moon.pkg in {sdk}. Restore the SDK.")
        if target == "web":
            web_assets(project, sdk)
        elif target != desktop_target():
            host = "macOS" if target == "macos" else "Windows x64 with MSVC"
            raise ValueError(f"{target} requires {host}")
    if command == "doctor":
        doctor_tools(target)
        print(f"Prerequisites OK for {target or 'shared app'}. No compilation performed.")
    return module


def command_first(argv: list[str]) -> list[str]:
    # The original CLI also allowed --template counter new PROJECT, etc.
    index = 0
    while index < len(argv):
        flag, equals, _ = argv[index].partition("=")
        if flag not in ("--open", "--target", "--template", "--warp"):
            break
        index += 1 if equals or flag == "--warp" else 2
    if index and index < len(argv) and argv[index] in ("new", "check", "run", "probe"):
        return [argv[index], *argv[:index], *argv[index + 1:]]
    return argv


def main() -> int:
    import dev_nativebit
    import package_app
    import ui_cli
    import sdk_snapshot

    parser = argparse.ArgumentParser(description=__doc__)
    parser.set_defaults(sdk=SDK, locked=False, open=None, target=None, template=None, warp=False)
    commands = parser.add_subparsers(dest="command", required=True)
    for command, help_text in (
        ("new", "create an external project"),
        ("doctor", "inspect project, SDK and tools without building"),
        ("pin", "record a verified extracted SDK in nativebit.lock"),
        ("check", "check and test the shared app on four backends"),
        ("probe", "run the native launch probe"),
        ("run", "run the desktop app or serve Web"),
        ("dev", "restart on save"),
        ("package", "build an app in a new output directory"),
        ("release-check", "check the source checkout's Web preview release"),
    ):
        sub = commands.add_parser(command, help=help_text)
        if command == "dev":
            dev_nativebit.add_arguments(sub)
            continue
        if command == "package":
            package_app.add_arguments(sub)
            continue
        if command == "release-check":
            continue
        sub.add_argument("project", type=Path)
        if command != "pin":
            sub.add_argument("--template", choices=sorted(TEMPLATES),
                             help="starter for new" if command == "new" else argparse.SUPPRESS)
        if command in ("new", "check", "probe", "run"):
            sub.add_argument("--open", type=Path, action="append",
                             help="open a text file in desktop Explorer" if command == "run" else argparse.SUPPRESS)
        if command not in ("new", "pin"):
            sub.add_argument("--locked", action="store_true", help="require a matching nativebit.lock")
        if command in ("doctor", "pin"):
            sub.add_argument("--sdk", type=Path, default=SDK, help="inspect this SDK directory")
        if command == "doctor":
            sub.add_argument("--target", choices=["web", "macos", "windows"])
        elif command == "run":
            sub.add_argument("--target", choices=["web"], help="serve a Web build")
        elif command == "probe":
            sub.add_argument("--warp", action="store_true", help="probe an offscreen Windows counter")
    ui_cli.add_commands(commands)
    args = parser.parse_args(command_first(sys.argv[1:]))
    if args.open and (args.command != "run" or args.target or len(args.open) > 8):
        parser.error("--open requires desktop run and accepts at most eight files")
    if args.command == "dev":
        dev_nativebit.develop(args)
        return 0
    if args.command == "package":
        print(package_app.package(args.project, args.target, args.out_dir, locked=args.locked))
        return 0
    if args.command == "release-check":
        if (SDK / sdk_snapshot.MANIFEST).exists():
            raise ValueError("release-check writes build outputs. Run it from the source checkout.")
        import check_web_preview
        return check_web_preview.main()
    if args.command == "new":
        new(args.project, args.template or "counter")
        return 0
    if args.template:
        parser.error("--template is only available with new")
    if args.warp and sys.platform != "win32":
        parser.error("--warp requires probe on Windows x64")
    project = args.project.resolve()
    target = args.target or ""
    if args.command in ("probe", "run") and not target:
        target = desktop_target()
    module = preflight(project, args.command, target, sdk=args.sdk.resolve(), locked=args.locked)
    if args.command in ("doctor", "pin"):
        return 0
    if args.open and not (project / "desktop/moon.pkg").is_file():
        parser.error("--open requires the Explorer desktop entry point")
    ui = args.command in ui_cli.COMMANDS
    if ui:
        ui_cli.validate(args, project, SDK)
    build = project / "_build"
    if build.is_symlink():
        raise ValueError(f"expected a local build directory: {build}")
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="nativebit-", dir=build) as tmp:
        work = Path(tmp)
        # Seed the workspace here so moon cannot discover or edit a parent moon.work.
        (work / "moon.work").write_text("members = []\n", encoding="utf-8")
        subprocess.run(["moon", "work", "use", project, SDK], cwd=work, check=True,
                       stdout=sys.stderr if ui else None)
        if args.command == "check":
            check(work, project)
            return 0
        binary = build_app(work, project, module, target)
        if ui:
            if target == "macos":
                return ui_cli.snapshot_mac(args, project, binary)
            site = work / "site"
            stage_web(site, project, binary)
            return ui_cli.run_web(args, site)
        if target == "web":
            serve_web(work, project, binary)
            return 0
        command = [str(binary)]
        for path in args.open or ():
            command.extend(("--open", str(path.absolute())))
        if args.command == "probe":
            command.append("--smoke" if args.warp else "--probe")
        return subprocess.run(command, cwd=project, check=False).returncode


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f"nativebit: {exc}", file=sys.stderr)
        raise SystemExit(1)
