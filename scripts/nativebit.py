#!/usr/bin/env python3
"""Create, diagnose, develop and package standalone NativeBit apps."""

from __future__ import annotations

import argparse
import functools
import html
import io
import json
import mimetypes
import os
import re
import shlex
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
    for name in ("web_host", "input_ime", "aria_mirror", "canvas_renderer", "backdrop_blur", "box_fill", "strokes", "text_shaper", "wire")
)
# The counter template holds the module files and platform entries shared by every template.
TEMPLATE = SDK / "templates/counter"


class Starter(NamedTuple):
    """A template. On the Signal entries (TEMPLATE) the app package provides
    `LOAD(platform~ : String) -> APP_TYPE raise` and `APP_TYPE::host(self) -> RuntimeHost`;
    `templates` supplies `probe()` for macOS and `probe()` plus `smoke()` for Windows.
    MACOS_PROBE_IMPORTS and WINDOWS_PROBE_IMPORTS list the packages only those functions use:
    `--deny-warn` rejects an entry importing a package its probe never touches."""

    app: Path  # moon.pkg and *.mbt sources copied verbatim into app/
    templates: Path  # platform templates supplementing or overriding shared files
    values: dict[str, str]  # @@NB_<KEY>@@ placeholder values


TEMPLATES = {
    "counter": Starter(
        app=TEMPLATE / "app",
        templates=TEMPLATE,
        values={
            "MODULE": "outside/counter",
            "LOAD": "@app.Counter::load",
            "LINUX_PROBE": 'app.increment()\n    println("NATIVEBIT_PROBE_OK count=\\{app.count()}")',
            "APP_TYPE": "@app.Counter",
            "MACOS_PROBE_IMPORTS": '  "z23cc/nativebit/host",\n',
            "WINDOWS_PROBE_IMPORTS": '  "z23cc/nativebit/host",\n  "z23cc/nativebit/signal_host",\n',
            "TITLE": "NativeBit Counter",
            "WIDTH": "480",
            "HEIGHT": "320",
        },
    ),
    "gallery": Starter(
        app=SDK / "apps/gallery_app",
        templates=SDK / "templates/gallery",
        values={
            "MODULE": "outside/gallery",
            "LOAD": "@app.Gallery::load",
            "APP_TYPE": "@app.Gallery",
            "TITLE": "NativeBit Gallery",
            "WIDTH": "960",
            "HEIGHT": "720",
        },
    ),
    "logviewer": Starter(
        app=SDK / "apps/logviewer_app",
        templates=SDK / "templates/logviewer",
        values={
            "MODULE": "outside/logviewer",
            "LOAD": "@app.LogViewer::load",
            "APP_TYPE": "@app.LogViewer",
            "TITLE": "NativeBit Logs",
            "WIDTH": "1060",
            "HEIGHT": "720",
        },
    ),
    "explorer": Starter(
        app=SDK / "apps/explorer_app",
        templates=SDK / "templates/explorer",
        values={
            "MODULE": "outside/explorer",
            "LOAD": "launch.load",
            "LINUX_ENTRY": "desktop",
            "APP_TYPE": "@app.Explorer",
            # The adapter restores preferences, reads --open files and binds the
            # window's picker and drops; it saves preferences when the window closes.
            "DESKTOP_SETUP": "let launch = @desktop.start()\n  defer launch.dispose()\n  ",
            "TITLE": "NativeBit Explorer",
            "WIDTH": "1100",
            "HEIGHT": "740",
        },
    ),
}
PLACEHOLDER = re.compile(r"@@NB_([A-Z_]+)@@")


def field(manifest: str, name: str, *, default: str | None = None) -> str:
    match = re.search(rf'^\s*{name}\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if not match:
        if default is not None:
            return default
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
    values = (
        {"LINUX_ENTRY": "app", "LINUX_PROBE": 'println("NATIVEBIT_PROBE_OK")',
         "DESKTOP_SETUP": "", "MACOS_PROBE_IMPORTS": "", "WINDOWS_PROBE_IMPORTS": ""}
        | starter.values
    )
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
    for source in sorted(TEMPLATE.rglob("*.in")):
        relative = source.relative_to(TEMPLATE)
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
            ["moon", "test", "--frozen", "--deny-warn", "--target", "native", project / "desktop"],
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


def build_diagnostic(line: str, project: Path, summaries: list[str] | None = None) -> str:
    try:
        item = json.loads(line)
    except json.JSONDecodeError:
        return line
    if not isinstance(item, dict) or item.get("$message_type") != "diagnostic" or not item.get("message"):
        return line
    location = "moon"
    path = None
    if item.get("path"):
        path = Path(item["path"])
        location = str(path.relative_to(project) if path.is_relative_to(project) else path)
        if item.get("loc"):
            location += ":" + item["loc"]
    level = item.get("level", "diagnostic")
    if "error_code" in item:
        level += f" [{item['error_code']}]"
    message = f"{location}: {level} {item['message']}"
    # Keep compiler context, SDK paths and unstructured output in the terminal.
    if (summaries is not None and len(summaries) < 3 and item.get("level") == "error"
            and path is not None and path.is_relative_to(project) and ".." not in path.parts):
        summaries.append(message.splitlines()[0][:400])
    if item.get("context"):
        message += "\n" + item["context"].rstrip("\n")
    return message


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
    elif target == "linux":
        build_linux_host(work)
    elif target == "windows":
        cc = shutil.which("cl.exe")
        if not cc:
            raise ValueError("Windows requires an x64 Visual Studio developer shell")
        env["MOON_CC"] = cc
        manifest = SDK / "platform/windows/native/views.manifest"
        env["LINK"] = (env.get("LINK", "") + " " + subprocess.list2cmdline(
            ["/MANIFEST:EMBED", f"/MANIFESTINPUT:{manifest}"]
        )).strip()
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
        summaries: list[str] = []
        for line in build.stdout.splitlines():
            print(build_diagnostic(line, project, summaries), file=sys.stderr)
        report = os.environ.get("NATIVEBIT_DEV_DIAGNOSTICS")
        if report and target == "web" and summaries:
            with Path(report).open("x", encoding="utf-8") as stream:
                stream.write("\n".join(summaries))
        raise ValueError(f"moon build failed for {target} (exit {build.returncode})")
    binary = artifact(build.stdout, f"{module}/{target}", backend, work)
    if target != "web" and not release:
        config = launch_config(project)
        info = config["app"]
        if "assets" in config:
            info = dict(info, assets=str(config["assets"]))
        write_info(binary.parent, info)
    return binary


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
    # An adapter is a file in platform/web that the entry imports from ./js. The nb_ modules always ship.
    # One that imports an nb_ module lies beside it, as it does in the site.
    for name in sorted(set(re.findall(r"\./js/((?!nb_)[\w-]+\.mjs)", entry))):
        beside = sdk / "platform/web/js" / name
        sources.append(beside if beside.is_file() else sdk / "platform/web" / name)
    if "./js/files.mjs" in entry and "./js/store.mjs" not in entry:
        sources.append(sdk / "platform/web/store.mjs")
    if re.search(r"\./js/web_(images|page)\.mjs", entry) and "./js/host_views.mjs" not in entry:
        sources.append(sdk / "platform/web/host_views.mjs")
    if "./js/notify.mjs" in entry:
        sources.extend(sdk / "platform/web" / name for name in ("notify-worker.mjs", "launch.mjs"))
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
        folder = site if source.parent == project / "web" or source.name == "notify-worker.mjs" else site / "js"
        shutil.copyfile(source, folder / source.name)
    shutil.copyfile(wasm, site / "web.wasm")
    config = launch_config(project)
    if "assets" in config:
        import bundle
        bundle.copy_assets(config["assets"], site)
    tag = ""
    if "icon" in config:
        shutil.copyfile(config["icon"], site / "icon.png")
        tag = '<link rel="icon" href="./icon.png"><link rel="apple-touch-icon" href="./icon.png">'
    if (site / "js/launch.mjs").exists():
        info = html.escape(json.dumps(list(config["app"].values())))
        tag += f'<meta name="nativebit-app" content="{info}">'
    if (site / "js/history.mjs").exists():
        page = site / "index.html"
        text = page.read_text(encoding="utf-8")
        if not re.search(r"(?i)<base\s[^>]*href\s*=", text):
            head = (re.search(r"(?i)<head\b[^>]*>", text) or re.search(r"(?i)<html\b[^>]*>", text)
                    or re.search(r"(?i)<!doctype[^>]*>", text))
            pos = head.end() if head else 0
            page.write_text(text[:pos] + '<base href="/">' + text[pos:], encoding="utf-8")
    if tag:
        page = site / "index.html"
        text = page.read_text(encoding="utf-8")
        anchor = re.search(r"(?i)</head>|<title\b|<body\b|<main\b", text)
        at = anchor.start() if anchor else len(text)
        page.write_text(text[:at] + tag + text[at:], encoding="utf-8")


def serve_web(work: Path, project: Path, wasm: Path) -> None:
    from local_server import LocalServer, SiteHandler

    site = work / "site"
    stage_web(site, project, wasm)
    mimetypes.add_type("text/javascript", ".mjs")
    mimetypes.add_type("application/wasm", ".wasm")
    handler = functools.partial(SiteHandler, directory=str(site))
    with LocalServer(handler) as server:
        print(f"http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


LINUX_LIBS = ("gtk4 >= 4.14", "pangofc", "libsecret-1", "egl", "glesv2")


def build_linux_http(work: Path) -> Path:
    archive = work / "_build/linux/libnb_http.a"
    archive.parent.mkdir(parents=True, exist_ok=True)
    obj = archive.with_suffix(".o")
    flags = subprocess.check_output(["pkg-config", "--cflags", "libsoup-3.0"], text=True)
    subprocess.run([os.getenv("CC", "cc"), "-O2", "-Wall", "-Wextra", "-Werror",
                    *shlex.split(flags), "-c", SDK / "platform/linux/native/nb_http.c", "-o", obj], check=True)
    objects = [obj]
    for name in ("nb_socket", "nb_tcp"):
        objects.append(archive.with_name(name + ".o"))
        subprocess.run([os.getenv("CXX", "g++"), "-std=c++17", "-O2", "-Wall", "-Wextra", "-Werror",
                        *shlex.split(flags), "-c", SDK / f"platform/linux/native/{name}.cpp",
                        "-o", objects[-1]], check=True)
    subprocess.run(["ar", "rcs", archive, *objects], check=True)
    return archive


def build_linux_host(work: Path) -> Path:
    build_linux_http(work)
    host = work / "_build/linux/host.o"
    host.parent.mkdir(parents=True, exist_ok=True)
    flags = subprocess.check_output(["pkg-config", "--cflags", *LINUX_LIBS], text=True)
    subprocess.run([os.getenv("CXX", "g++"), "-std=c++17", "-O2", *shlex.split(flags),
                    "-c", SDK / "platform/linux/native/nb_linux.cpp", "-o", host], check=True)
    return host


def desktop_target() -> str:
    return {"darwin": "macos", "win32": "windows", "linux": "linux"}.get(sys.platform, "")


def doctor_tools(target: str) -> None:
    tools = ["moon"]
    if target == "macos":
        tools.extend(["bash", "xcrun", "clang"])
    elif target == "windows":
        tools.append("cl.exe")
    elif target == "linux":
        tools.extend(["ar", "pkg-config", os.getenv("CC", "cc"), os.getenv("CXX", "g++"), os.getenv("MOON_CC") or "cc"])
    elif not target:
        compiler = "cl.exe" if sys.platform == "win32" else "cc"
        tools.extend(["node", os.getenv("MOON_CC") or compiler])
    for tool in tools:
        location = shutil.which(tool)
        if not location:
            raise ValueError(f"missing tool: {tool}. Install it or check PATH.")
        print(f"{tool}: {location}")
    if target == "linux":
        subprocess.run(["pkg-config", "--print-errors", "--exists", *LINUX_LIBS, "libsoup-3.0"], check=True)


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


def inspect_sdk(sdk: Path) -> tuple[str, dict | None]:
    import sdk_snapshot

    metadata = (sdk / "moon.mod").read_text(encoding="utf-8")
    name, version = field(metadata, "name"), field(metadata, "version")
    if name != "z23cc/nativebit":
        raise ValueError(f"expected z23cc/nativebit in {sdk / 'moon.mod'}")
    return metadata, sdk_snapshot.identify(sdk, name, version)


def check_entry_imports(project: Path, source: Path, entries: tuple[str, ...]) -> None:
    from moon_manifest import extract_imports

    missing = []
    module = Path("z23cc/nativebit")
    for entry in entries:
        manifest = project / entry / "moon.pkg"
        if not manifest.is_file():
            continue
        for name in sorted(extract_imports(manifest)):
            package = Path(name)
            if not package.is_relative_to(module):
                continue
            if not (source / package.relative_to(module) / "moon.pkg").is_file():
                missing.append(f"{entry}/moon.pkg: {name}")
    if missing:
        raise ValueError(
            "SDK packages unavailable in the selected snapshot:\n  " + "\n  ".join(missing)
            + "\nRestore the project's SDK or migrate the imports and verify the build before pinning."
        )


def launch_config(project: Path) -> dict:
    import bundle
    import sdk_snapshot

    marker = project / "nativebit.json"
    data = sdk_snapshot.read_json(marker)
    if (not isinstance(data, dict) or type(data.get("format")) is not int or
            data["format"] != 1 or data.keys() - {"format", "launch", "app", "updates", "assets", "page"}):
        raise ValueError(f"expected a format 1 nativebit.json: {marker}")
    page = data.get("page", {})
    if not isinstance(page, dict) or page.keys() - {"description", "image", "language", "url"}:
        raise ValueError("expected page.description, page.image, page.language and page.url")
    description, image = page.get("description"), page.get("image")
    language, url = page.get("language"), page.get("url")
    if description is not None and (
            not isinstance(description, str) or not description.isprintable()
            or not description.strip() or len(description) > 320):
        raise ValueError("invalid page.description")
    if image is not None and (
            not isinstance(image, str) or len(image) > 2048 or not (
                re.fullmatch(r"https://[^\s\"'<>\\]+", image)
                or (re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", image)
                    and (project / "web" / image).is_file()))):
        raise ValueError("invalid page.image: use an absolute HTTPS URL or a file in web/")
    if image is not None and not image.startswith("https://") and not page.get("url"):
        raise ValueError("page.image in web/ needs page.url")
    if language is not None and (
            not isinstance(language, str)
            or not re.fullmatch(r"[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*", language)):
        raise ValueError("invalid page.language")
    if url is not None and (
            not isinstance(url, str) or len(url) > 2048
            or not re.fullmatch(r"https?://[^\s\"'<>\\]+", url)):
        raise ValueError("invalid page.url")
    config = data.get("launch", {})
    if not isinstance(config, dict) or config.keys() - {"schemes", "types", "folders"}:
        raise ValueError("expected launch.schemes, launch.types and launch.folders")
    if not isinstance(config.get("folders", False), bool):
        raise ValueError("expected launch.folders to be a boolean")
    schemes, types = config.get("schemes", []), config.get("types", [])
    if not isinstance(schemes, list) or not isinstance(types, list):
        raise ValueError("launch.schemes and launch.types must be arrays")
    used = set()
    for scheme in schemes:
        if (not isinstance(scheme, str) or not re.fullmatch("[a-z][a-z0-9+.-]{1,62}", scheme)
                or scheme in {"file", "javascript", "data", "http", "https", "shell"} or scheme in used):
            raise ValueError("invalid or repeated launch scheme")
        used.add(scheme)
    used.clear()
    for item in types:
        if not isinstance(item, dict) or set(item) != {"name", "extensions", "mime"}:
            raise ValueError("expected name, extensions and mime for each launch type")
        name, exts, mime = item["name"], item["extensions"], item["mime"]
        if (not isinstance(name, str) or not name.isprintable() or not name.strip()
                or not isinstance(exts, list) or not exts or not isinstance(mime, str)
                or not re.fullmatch(r"[a-z]+/[a-z0-9][a-z0-9.+-]*", mime)):
            raise ValueError("invalid launch type")
        for ext in exts:
            if not isinstance(ext, str) or not re.fullmatch("[a-z0-9]{1,32}", ext) or ext in used:
                raise ValueError("invalid or repeated launch extension")
            used.add(ext)
    manifest = (project / "moon.mod").read_text(encoding="utf-8")
    module = field(manifest, "name")
    app = data.get("app", {})
    if not isinstance(app, dict) or app.keys() - {"name", "build", "identifier", "accessory", "icon", "microphone", "camera"}:
        raise ValueError("expected app.name, app.build, app.identifier, app.accessory, app.icon, app.microphone or app.camera")
    info = dict(name=app.get("name", module.rsplit("/", 1)[-1]),
                version=field(manifest, "version", default="0.0.0"),
                build=app.get("build", "1"),
                identifier=app.get("identifier", re.sub(r"[^A-Za-z0-9.-]", "-", module.replace("/", "."))))
    if (not all(isinstance(v, str) and v.strip() and v.isprintable() and len(v) <= 255 for v in info.values())
            or not re.fullmatch(r"[A-Za-z0-9-]+(?:[.][A-Za-z0-9-]+)*", info["identifier"])
            or not re.fullmatch(r"[0-9]+(?:[.][0-9]+){0,2}", info["build"])):
        raise ValueError("invalid app metadata")
    if not isinstance(app.get("accessory", False), bool):
        raise ValueError("expected app.accessory to be a boolean")
    result = dict(config, app=info, accessory=app.get("accessory", False))
    for key in ("microphone", "camera"):
        if key not in app:
            continue
        reason = app[key]
        if not isinstance(reason, str) or not reason.strip() or not reason.isprintable() or len(reason) > 320:
            raise ValueError(f"expected app.{key} to explain why the app uses the {key}")
        result[key] = reason
    if "assets" in data:
        result["assets"] = bundle.source(project, data["assets"])
        bundle.files(result["assets"])
    if "icon" in app:
        result["icon"] = bundle.icon(bundle.source(project, app["icon"]))
    if "updates" in data:
        import updates
        result["updates"] = updates.config(data["updates"], info["version"])
    return result


def write_info(directory: Path, info: dict) -> None:
    (directory / "nativebit.info").write_bytes("\0".join(info.values()).encode("utf-16-le"))


def page_config(project: Path) -> dict:
    import sdk_snapshot

    launch_config(project)
    data = sdk_snapshot.read_json(project / "nativebit.json")
    return dict(data.get("page", {}))


def preflight(
    project: Path, command: str, target: str = "", *, sdk: Path = SDK, locked: bool = False
) -> str:
    import sdk_snapshot

    if within_directory(project, sdk):
        raise ValueError(f"{command} requires a project outside the NativeBit SDK")
    if command not in ("check", "probe") or locked:
        launch_config(project)
    metadata, record = inspect_sdk(sdk)
    module = consumer_module((project / "moon.mod").read_text(encoding="utf-8"), metadata)
    require_entry(project, "app")
    # Snapshots before the workspace split used the module root as their source.
    source = sdk / field(metadata, "source", default=".")
    if command == "pin":
        # A single lock covers all shipped entries. Check them before writing it.
        check_entry_imports(project, source, ("app", "desktop", "macos", "windows", "linux", "web"))
    elif command == "doctor":
        entries = ("app",)
        if target in ("macos", "windows", "linux"):
            entries += ("desktop",)
        if target:
            entries += (target,)
        check_entry_imports(project, source, entries)
        identity = f"SHA-256 {record['sha256']}" if record else "source checkout (no manifest)"
        print(f"SDK z23cc/nativebit@{field(metadata, 'version')} {identity} at {sdk}")
        print(f"Project {module} at {project}")
        if not (project / sdk_snapshot.LOCK).exists():
            print("No nativebit.lock. Verify the app before pinning an extracted SDK.")
    sdk_snapshot.check(project, sdk, record, command=command, locked=locked)
    if not target and command in ("run", "probe", "dev"):
        raise ValueError(f"{command} requires macOS, Windows x64 or Linux x64. For Web use run PROJECT --target web.")
    if target:
        require_entry(project, target)
        packages = {
            "web": ("web",) if (source / "platform/web/moon.pkg").is_file() else ("web_core", "web_signal"),
            "windows": ("windows/core", "windows/signal"),
            "linux": ("linux", "windows/core", "windows/signal"),
            "macos": ("macos",),
        }
        for package in packages[target]:
            manifest = source / "platform" / package / "moon.pkg"
            if not manifest.is_file():
                raise ValueError(f"missing SDK {manifest.relative_to(sdk)} in {sdk}. Restore the SDK.")
        if target == "web":
            web_assets(project, sdk)
        elif target != desktop_target():
            host = {"macos": "macOS", "windows": "Windows x64 with MSVC", "linux": "Linux x64"}[target]
            raise ValueError(f"{target} requires {host}")
        elif target == "linux" and os.uname().machine != "x86_64":
            raise ValueError("linux requires Linux x64")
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
            sub.add_argument("--target", choices=["web", "macos", "windows", "linux"])
        elif command == "run":
            sub.add_argument("--target", choices=["web"], help="serve a Web build")
        elif command == "probe":
            sub.add_argument("--warp", action="store_true", help="probe an offscreen Windows counter")
    texts = commands.add_parser("texts", help="generate typed MoonBit messages from locales/*.json")
    texts.add_argument("project", type=Path, nargs="?", default=Path.cwd())
    texts.add_argument("--check", action="store_true", help="fail on stale output without writing")
    import updates
    updates.commands(commands)
    ui_cli.add_commands(commands)
    args = parser.parse_args(command_first(sys.argv[1:]))
    if args.command == "update-archive":
        updates.archive(args.app, args.out)
        return 0
    if args.command in ("update-keygen", "update-manifest"):
        updates.key_command(args)
        return 0
    if args.command == "texts":
        import generate_texts
        generate_texts.run(args.project, args.check)
        return 0
    if args.open and (args.command != "run" or args.target or len(args.open) > 8):
        parser.error("--open requires desktop run and accepts at most eight files")
    if args.command == "dev":
        dev_nativebit.develop(args)
        return 0
    if args.command == "package":
        print(package_app.package_args(args))
        return 0
    if args.command == "release-check":
        if (SDK / sdk_snapshot.MANIFEST).exists():
            raise ValueError("release-check writes build outputs. Run it from the source checkout.")
        import check_web_preview
        return check_web_preview.main()
    if args.command == "new":
        inspect_sdk(SDK)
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
