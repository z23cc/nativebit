#!/usr/bin/env python3
"""Build a standalone NativeBit project into a new distribution directory."""

from __future__ import annotations

import argparse
import bundle
import html as html_lib
import io
import json
import os
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

import nativebit
import sdk_snapshot

DESKTOP_HOSTS = {"macos": "darwin", "windows": "win32", "linux": "linux"}


def linux_archive(folder: Path, output: Path) -> None:
    with tarfile.open(output, "x:gz") as archive:
        archive.add(folder, arcname=folder.name)


def linux_entries(folder: Path, name: str, config: dict) -> None:
    from xml.etree import ElementTree as xml
    app = config["app"]
    key, title = app["identifier"], app["name"].replace(chr(92), chr(92) * 2)
    common = f"[Desktop Entry]\nType=Application\nName={title}\nX-NativeBit=true\n"
    if "icon" in config:
        shutil.copyfile(config["icon"], folder / f"{key}.png")
        common += f"Icon={key}\n"
    # install.sh resolves Exec when the XDG user directory is known.
    (folder / f"{key}.desktop").write_text(common + f"Exec={name}\n", encoding="utf-8")
    types = config.get("types", [])
    for flag, token, values in (
        ("url", "%u", ["x-scheme-handler/" + x for x in config.get("schemes", [])]),
        ("file", "%U", [x["mime"] for x in types] + (["inode/directory"] if config.get("folders") else [])),
    ):
        if values:
            option = "files" if flag == "file" else flag
            entry = f"NoDisplay=true\nExec={name} --nb-{option} {token}\nMimeType={';'.join(values)};\n"
            (folder / f"{key}-{flag}.desktop").write_text(common + entry, encoding="utf-8")
    if types:
        root = xml.Element("mime-info", xmlns="http://www.freedesktop.org/standards/shared-mime-info")
        for item in types:
            node = xml.SubElement(root, "mime-type", type=item["mime"])
            xml.SubElement(node, "comment").text = item["name"]
            for suffix in item["extensions"]:
                xml.SubElement(node, "glob", pattern="*." + suffix)
        xml.ElementTree(root).write(folder / f"{key}.xml", encoding="utf-8")

    manifest = [name, "nativebit.info"]
    assets = folder / "assets"
    paths = sorted(assets.rglob("*"))
    manifest.extend(p.relative_to(folder).as_posix() for p in paths if p.is_file())
    lines = [f'  file {shlex.quote(f)} "$base"/{shlex.quote(f)}' for f in manifest]
    for suffix, directory in ((".desktop", "applications"), ("-url.desktop", "applications"),
                              ("-file.desktop", "applications"), (".xml", "mime/packages"),
                              (".png", "icons/hicolor/1024x1024/apps")):
        if (folder / (key + suffix)).is_file():
            lines.append(f'  file {shlex.quote(key + suffix)} "$data"/{shlex.quote(directory + "/" + key + suffix)}')
    directories = [p.relative_to(folder) for p in [*reversed(paths), assets] if p.is_dir()]
    source = Path(__file__).with_name("linux_install.sh.in").read_text(encoding="utf-8")
    values = {"NAME": shlex.quote(name), "ID": shlex.quote(key), "FILES": "\n".join(lines),
              "RMDIRS": "\n".join(f'  rmdir "$base"/{shlex.quote(d.as_posix())} 2>/dev/null || :' for d in directories)}
    script = re.sub(r"@(NAME|ID|FILES|RMDIRS)@", lambda m: values[m[1]], source)
    for filename, body in (("install.sh", script),
                           ("uninstall.sh", '#!/bin/sh\nexec sh "$(dirname "$0")/install.sh" --remove\n')):
        with (folder / filename).open("x", encoding="utf-8", newline="\n") as dest:
            dest.write(body)
        (folder / filename).chmod(0o755)


def stage_launch(output: Path, target: str, name: str, config: dict) -> None:
    schemes, types = config.get("schemes", []), config.get("types", [])
    reason = config.get("microphone") if target == "macos" else None
    camera = config.get("camera") if target == "macos" else None
    if target == "macos" and not camera:
        binary = output / f"{name}.app/Contents/MacOS/{name}"
        if b"__nbcamera" + bytes(6) + b"__DATA" in binary.read_bytes():
            raise ValueError("camera capture requires app.camera in nativebit.json")
    folders = config.get("folders") and target in DESKTOP_HOSTS
    if not schemes and not types and not reason and not camera and not folders:
        return
    if target == "macos":
        path = output / f"{name}.app/Contents/Info.plist"
        info = plistlib.loads(path.read_bytes())
        if reason:
            info["NSMicrophoneUsageDescription"] = reason
        if camera:
            info["NSCameraUsageDescription"] = camera
        if schemes:
            info["CFBundleURLTypes"] = [{"CFBundleURLName": info["CFBundleIdentifier"],
                                         "CFBundleURLSchemes": schemes}]
        if folders:
            info.setdefault("CFBundleDocumentTypes", []).append({
                "CFBundleTypeName": "Folder", "CFBundleTypeRole": "Viewer",
                "LSItemContentTypes": ["public.folder"], "LSHandlerRank": "Alternate"})
        for item in types:
            uti = info["CFBundleIdentifier"] + "." + item["extensions"][0]
            info.setdefault("CFBundleDocumentTypes", []).append({
                "CFBundleTypeName": item["name"], "CFBundleTypeRole": "Viewer",
                "LSItemContentTypes": [uti], "LSHandlerRank": "Alternate"})
            info.setdefault("UTImportedTypeDeclarations", []).append({
                "UTTypeIdentifier": uti, "UTTypeConformsTo": ["public.data"],
                "UTTypeTagSpecification": {"public.filename-extension": item["extensions"],
                                           "public.mime-type": item["mime"]}})
        path.write_bytes(plistlib.dumps(info))
    elif target == "windows":
        exe = str((output / f"{name}.exe").resolve())
        root = r"HKEY_CURRENT_USER\Software\Classes"
        lines = ["Windows Registry Editor Version 5.00", ""]
        def handler(key, flag):
            command = json.dumps(f'"{exe}" --nb-{flag} "%1"', ensure_ascii=False)
            lines.extend([fr"[{root}\{key}\shell\open\command]", "@" + command, ""])
        if folders:
            verb = fr"{root}\Directory\shell\{config['app']['identifier']}"
            command = json.dumps(f'"{exe}" --nb-file "%1"', ensure_ascii=False)
            lines.extend([f"[{verb}]", "@" + json.dumps("Open with " + name),
                          "", fr"[{verb}\command]", "@" + command, ""])
        for scheme in schemes:
            lines.extend([fr"[{root}\{scheme}]", f'@="URL:{scheme}"', '"URL Protocol"=""', ""])
            handler(scheme, "url")
        for item in types:
            progid = "NativeBit." + name + "." + item["extensions"][0]
            handler(progid, "file")
            for ext in item["extensions"]:
                lines.extend([fr"[{root}\.{ext}\OpenWithProgids]", f'"{progid}"=hex(0):', ""])
        (output / "associations.reg").write_bytes("\r\n".join(lines).encode("utf-16"))
    else:
        manifest = {"name": config["app"]["name"], "start_url": "./index.html", "display": "standalone",
                    "launch_handler": {"client_mode": "focus-existing"},
                    "protocol_handlers": [{"protocol": s, "url": "./index.html?nb-url=%s"}
                                          for s in schemes if re.fullmatch("web[+][a-z]+", s)],
                    "file_handlers": [{"action": "./index.html", "accept": {
                        t["mime"]: ["." + e for e in t["extensions"]]}} for t in types]}
        (output / "app.webmanifest").write_text(json.dumps(manifest), encoding="utf-8")
        page = output / "index.html"
        html = page.read_text(encoding="utf-8")
        link = '<link rel="manifest" href="./app.webmanifest">'
        page.write_text(re.sub(r"(?i)(?=</head>|<title\b|<body\b|<main\b)", link, html, count=1)
                        if re.search(r"(?i)</head>|<title\b|<body\b|<main\b", html) else html + link,
                        encoding="utf-8")


def strip_and_sign(binary: Path, bundle: Path | None = None) -> None:
    # The MoonBit runtime archive can retain absolute debug paths after moon --strip.
    subprocess.run(["/usr/bin/strip", "-S", "-x", binary], check=True)
    target = bundle or binary
    sign = ["codesign", "--force", "--sign", "-", "--timestamp=none"]
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes()) if bundle else {}
    devices = {"NSMicrophoneUsageDescription": "audio-input", "NSCameraUsageDescription": "camera"}
    grants = {"com.apple.security.device." + device: True for key, device in devices.items() if key in info}
    if grants:
        with tempfile.TemporaryDirectory() as temp:
            entitlements = Path(temp) / "audio.plist"
            entitlements.write_bytes(plistlib.dumps(grants))
            subprocess.run([*sign, "--options", "runtime", "--entitlements", entitlements, target], check=True)
    else:
        subprocess.run([*sign, target], check=True)
    subprocess.run(["codesign", "--verify", "--strict", target], check=True)
def stage_page(output: Path, project: Path, name: str, page: dict) -> None:
    if not page:
        return
    path = output / "index.html"
    text = path.read_text(encoding="utf-8")

    def esc(value: str) -> str:
        return html_lib.escape(value, quote=True)

    if page.get("language"):
        language = esc(page["language"])
        if re.search(r"(?i)<html[^>]*\blang=\"[^\"]*\"", text):
            text = re.sub(r"(?i)(<html[^>]*\blang=\")[^\"]*\"", rf"\g<1>{language}" + '"', text, count=1)
        else:
            text = re.sub(r"(?i)<html", f'<html lang="{language}"', text, count=1)
    found = re.search(r"(?is)<title[^>]*>(.*?)</title>", text)
    title = html_lib.unescape(found.group(1).strip()) if found else name
    tags = []
    if page.get("description"):
        tags.append(f'<meta name="description" content="{esc(page["description"])}">')
        tags.append(f'<meta property="og:description" content="{esc(page["description"])}">')
    tags.append(f'<meta property="og:title" content="{esc(title)}">')
    if page.get("image"):
        image = page["image"]
        if image.startswith("https://"):
            source = image
        else:
            shutil.copyfile(project / "web" / image, output / image)
            source = page["url"].rstrip("/") + "/" + image
        tags.append(f'<meta property="og:image" content="{esc(source)}">')
    if page.get("url"):
        tags.append(f'<meta property="og:url" content="{esc(page["url"])}">')
    card = "summary_large_image" if page.get("image") else "summary"
    tags.append(f'<meta name="twitter:card" content="{card}">')
    block = "".join(tags)
    if re.search(r"(?i)</head>|<title\b|<body\b|<main\b", text):
        text = re.sub(r"(?i)(?=</head>|<title\b|<body\b|<main\b)", lambda _m: block, text, count=1)
    else:
        text = block + text
    path.write_text(text, encoding="utf-8")



def stage_macos(output: Path, binary: Path, name: str, app: dict, *, accessory=False) -> None:
    symbols = output / "symbols"
    symbols.mkdir()
    shutil.copy2(binary, symbols / name)

    contents = output / f"{name}.app" / "Contents"
    executables = contents / "MacOS"
    executables.mkdir(parents=True)
    shutil.copy2(binary, executables / name)
    resources = contents / "Resources"
    resources.mkdir()
    nativebit.write_info(resources, app)
    with (contents / "Info.plist").open("wb") as plist:
        plistlib.dump(
            {
                "CFBundleExecutable": name,
                "CFBundleIdentifier": app["identifier"],
                "CFBundleShortVersionString": app["version"],
                "CFBundleVersion": app["build"],
                "CFBundleInfoDictionaryVersion": "6.0",
                "CFBundleName": app["name"],
                "CFBundlePackageType": "APPL",
                "NSHighResolutionCapable": True,
                **({"LSUIElement": True} if accessory else {}),
            },
            plist,
        )


def first_frame_options(value: str) -> tuple[str, str, str]:
    samples = {}
    for pair in value.split(","):
        match = re.fullmatch(r"([1-9][0-9]{0,3})x([1-9][0-9]{0,3})", pair)
        if not match:
            raise ValueError("expected --first-frame WIDTHxHEIGHT,... (for example 390x844,1280x800)")
        width, height = map(int, match.groups())
        if width in samples or max(width, height) > 4096 or len(samples) == 8:
            raise ValueError("--first-frame takes up to 8 distinct widths, dimensions 1 to 4096")
        samples[width] = height
    explicit = os.environ.get("NATIVEBIT_CHROMIUM")
    paths = ["google-chrome", "google-chrome-stable", "msedge", "chromium", "chromium-browser"]
    if sys.platform == "darwin":
        for root in (Path("/Applications"), Path.home() / "Applications"):
            paths.extend(str(root / f"{name}.app/Contents/MacOS/{name}") for name in
                         ("Google Chrome", "Microsoft Edge", "Chromium"))
    elif sys.platform == "win32":
        for key in ("PROGRAMFILES", "PROGRAMFILES(X86)", "LOCALAPPDATA"):
            if key in os.environ:
                paths.extend(str(Path(os.environ[key]) / path) for path in
                             ("Google/Chrome/Application/chrome.exe", "Microsoft/Edge/Application/msedge.exe",
                              "Chromium/Application/chrome.exe"))
    chrome = next((path for name in ([explicit] if explicit else paths) if (path := shutil.which(name))), None)
    if not chrome:
        raise ValueError("Install Chrome, Edge or Chromium (e.g. brew install --cask google-chrome) "
                         "and set NATIVEBIT_CHROMIUM to its executable for --first-frame")
    node = shutil.which("node")
    if not node:
        raise ValueError("Install Node.js 22 or newer for --first-frame")
    return node, chrome, json.dumps(sorted(samples.items()))


def package(project: Path, target: str, output: Path, *, locked: bool = False,
            first_frame: str | None = None) -> Path:
    if first_frame is not None and target != "web":
        raise ValueError("--first-frame requires --target web")
    capture = first_frame_options(first_frame) if first_frame is not None else None
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"output path already exists: {output}")
    if not output.parent.is_dir():
        raise ValueError(
            f"output parent must be an existing directory: {output.parent}"
        )
    if (nativebit.SDK / sdk_snapshot.MANIFEST).exists() and nativebit.within_directory(output, nativebit.SDK):
        raise ValueError("choose an output directory outside the extracted NativeBit SDK")
    project = project.resolve()
    module = nativebit.preflight(project, "package", target, locked=locked)
    config = nativebit.launch_config(project)
    if "assets" in config and nativebit.within_directory(output, config["assets"]):
        raise ValueError("choose an output directory outside the assets directory")
    name = module.rsplit("/", 1)[-1]
    if target in DESKTOP_HOSTS and not re.fullmatch(
        r"[A-Za-z0-9_][A-Za-z0-9_.-]*", name
    ):
        raise ValueError(
            f"module name cannot be used as an application filename: {module}"
        )

    build = project / "_build"
    if build.is_symlink():
        raise ValueError(f"expected a local build directory: {build}")
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="nativebit-", dir=build) as tmp:
        work = Path(tmp)
        (work / "moon.work").write_text("members = []\n", encoding="utf-8")
        subprocess.run(
            ["moon", "work", "use", project, nativebit.SDK], cwd=work, check=True
        )
        binary = nativebit.build_app(work, project, module, target, release=True)

        # Claim the path exclusively even if another build finished while Moon was running.
        output.mkdir()
        try:
            folder = None
            if target == "macos":
                stage_macos(output, binary, name, config["app"], accessory=config["accessory"])
                contents = output / f"{name}.app/Contents"
                if "assets" in config:
                    bundle.copy_assets(config["assets"], contents / "Resources")
                if "icon" in config:
                    bundle.mac_icon(contents, config["icon"])
            elif target == "linux":
                stage = work / 'distribution' / name
                stage.mkdir(parents=True)
                shutil.copy2(binary, stage / name)
                (stage / name).chmod(0o755)
                nativebit.write_info(stage, config["app"])
                if "assets" in config:
                    bundle.copy_assets(config["assets"], stage)
                linux_entries(stage, name, config)
                linux_archive(stage, output / f"{name}-linux-x64.tar.gz")
            elif target == "windows":
                shutil.copy2(binary, output / f"{name}.exe")
                if "assets" in config:
                    folder = bundle.copy_assets(config["assets"], output, versioned=True)
                if not config.keys() & {"updates", "icon", "assets"}:
                    nativebit.write_info(output, config["app"])
            else:
                nativebit.stage_web(output, project, binary)
            if ((target == "macos" and "updates" in config)
                    or (target == "windows" and config.keys() & {"updates", "icon", "assets"})):
                import updates
                updates.embed(output, name, target, config, folder=folder)
            if target != "linux":
                stage_launch(output, target, name, config)
            if target == "macos":
                app_bundle = output / f"{name}.app"
                strip_and_sign(app_bundle / "Contents" / "MacOS" / name, app_bundle)
            if target not in DESKTOP_HOSTS:
                stage_page(output, project, name, nativebit.page_config(project))
                if capture:
                    node, chrome, dimensions = capture
                    subprocess.run([node, Path(__file__).with_name("first_frame.mjs"),
                                    chrome, output, dimensions], check=True)
        except BaseException:
            shutil.rmtree(output)
            raise
    return output.absolute()


def add_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("project", type=Path)
    parser.add_argument("--target", required=True, choices=[*DESKTOP_HOSTS, "web"])
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--first-frame", nargs="?", const="390x844,820x1180,1440x900",
                        metavar="WIDTHxHEIGHT,...", help="write the public first Web frame into index.html")
    parser.add_argument("--locked", action="store_true", help="require a matching nativebit.lock")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    add_arguments(parser)
    args = parser.parse_args()
    print(package(args.project, args.target, args.out_dir, locked=args.locked, first_frame=args.first_frame))
    return 0


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"package_app: {exc}", file=sys.stderr)
        raise SystemExit(1)
