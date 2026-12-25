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
from urllib.parse import urlsplit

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
    if (folder / "nativebit.update").is_file():
        manifest.append("nativebit.update")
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


def release_tool(tool, *args):
    # Tools can echo credentials and paths even on failure. Never log their
    # output, argv or a CalledProcessError containing the command.
    try:
        return subprocess.run([tool, *args], check=True, capture_output=True,
                              stdin=subprocess.DEVNULL).stdout
    except (OSError, subprocess.SubprocessError) as exc:
        step = Path(tool).stem + " " + args[0]
        raise ValueError(f"{step} failed ({getattr(exc, 'returncode', 'unavailable')})") from None


def mac_sign(target, identity, grants=None):
    command = ["--force", "--sign", identity or "-", "--timestamp" if identity else "--timestamp=none"]
    if target.suffix != ".dmg" and (identity or grants):
        command += ["--options", "runtime"]
    with tempfile.TemporaryDirectory() as temp:
        if grants:
            entitlements = Path(temp) / "devices.plist"
            entitlements.write_bytes(plistlib.dumps(grants))
            command += ["--entitlements", entitlements]
        release_tool("/usr/bin/codesign", *command, target)
    mac_verify(target, identity)


def mac_verify(target, identity):
    verify = ["--verify", "--strict"]
    if identity:
        requirement = (f'certificate leaf = H"{identity}"' if re.fullmatch("[a-fA-F0-9]{40}", identity)
                       else f'certificate leaf[subject.CN] = "{identity}"')
        verify.append("-R=" + requirement)
        with tempfile.TemporaryDirectory() as temp:
            release_tool("/usr/bin/codesign", "-d", f"--extract-certificates={temp}/cert", target)
            if not (Path(temp) / "cert0").is_file():
                raise ValueError("missing signing certificate")
    release_tool("/usr/bin/codesign", *verify, target)


def disk_image(app, identity, credentials):
    image = app.with_suffix(".dmg")
    with tempfile.TemporaryDirectory() as temp:
        shutil.copytree(app, Path(temp) / app.name, symlinks=True)
        release_tool("/usr/bin/hdiutil", "create", "-format", "UDZO", "-fs", "HFS+",
                     "-srcfolder", temp, "-volname", app.stem, image)
    mac_sign(image, identity)
    if credentials:
        profile, key, key_id, issuer = credentials
        submit = ["/usr/bin/xcrun", "notarytool", "submit", image, "--wait", "--output-format", "json"]
        if profile:
            result = release_tool(*submit, "--keychain-profile", profile)
        else:
            # xcrun takes a path. Keep the key out of argv, TMPDIR and the project.
            with tempfile.NamedTemporaryFile(dir="/tmp" if os.name == "posix" else None, suffix=".p8") as p8:
                p8.write(key.encode())
                p8.flush()
                result = release_tool(*submit, "--key", p8.name, "--key-id", key_id, "--issuer", issuer)
        try:
            reply = json.loads(result)
        except ValueError:
            raise ValueError("invalid notarytool response") from None
        if not isinstance(reply, dict) or reply.get("status") != "Accepted":
            raise ValueError("notarization was not accepted")
        for step in ("staple", "validate"):
            release_tool("/usr/bin/xcrun", "stapler", step, image)


def windows_sign(path, identity, timestamp_url):
    unsigned_size = path.stat().st_size
    stamp = ["/tr", timestamp_url, "/td", "SHA256"] if timestamp_url else []
    release_tool("signtool.exe", "sign", "/fd", "SHA256", "/sha1", identity, *stamp, path)
    release_tool("signtool.exe", "verify", "/pa", *(["/tw"] if timestamp_url else []), path)
    if path.stat().st_size == unsigned_size:
        raise ValueError("missing embedded signature")


def windows_package(exe, config, identity, publisher, timestamp_url=None):
    windows_sign(exe, identity, timestamp_url)
    if not publisher:
        return
    app = config["app"]
    version = list(map(int, app["build"].split(".")))
    if not 3 <= len(app["identifier"]) <= 50 or not version[0] or max(version) > 65535:
        raise ValueError("MSIX needs a 3–50 character identifier and build 1–65535[.minor[.patch]]")
    v = ".".join(map(str, version + [0] * (4 - len(version))))
    title, subject = map(html_lib.escape, (app["name"], publisher))
    manifest = f'''<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
 xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
 xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
 IgnorableNamespaces="uap rescap">
 <Identity Name="{app['identifier']}" Publisher="{subject}" Version="{v}" ProcessorArchitecture="x64"/>
 <Properties><DisplayName>{title}</DisplayName><PublisherDisplayName>{subject}</PublisherDisplayName>
  <Logo>50.png</Logo></Properties>
 <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0" MaxVersionTested="10.0.22621.0"/></Dependencies>
 <Resources><Resource Language="en-us"/></Resources>
 <Applications><Application Id="App" Executable="{exe.name}" EntryPoint="Windows.FullTrustApplication">
  <uap:VisualElements DisplayName="{title}" Description="{title}" BackgroundColor="transparent"
   Square150x150Logo="150.png" Square44x44Logo="44.png"/>
 </Application></Applications>
 <Capabilities><rescap:Capability Name="runFullTrust"/></Capabilities>
</Package>'''
    package = exe.with_suffix(".msix")
    with tempfile.TemporaryDirectory() as tmp:
        stage = Path(tmp) / "app"
        shutil.copytree(exe.parent, stage)
        (stage / "associations.reg").unlink(missing_ok=True)
        (stage / "AppxManifest.xml").write_text(manifest, encoding="utf-8")
        bundle.win_images(config.get("icon", exe), (44, 50, 150), stage)
        release_tool("makeappx.exe", "pack", "/d", stage, "/p", package, "/h", "SHA256")
    windows_sign(package, identity, timestamp_url)


def strip_and_sign(binary: Path, bundle: Path | None = None, identity=None) -> None:
    # The MoonBit runtime archive can retain absolute debug paths after moon --strip.
    subprocess.run(["/usr/bin/strip", "-S", "-x", binary], check=True)
    target = bundle or binary
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes()) if bundle else {}
    devices = {"NSMicrophoneUsageDescription": "audio-input", "NSCameraUsageDescription": "camera"}
    grants = {"com.apple.security.device." + device: True for key, device in devices.items() if key in info}
    mac_sign(target, identity, grants)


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


def stage_loader(output: Path, source: Path) -> None:
    loader = output / "WebView2Loader.dll"
    if not source.is_file():
        raise ValueError(f"missing WebView2Loader.dll at {source}")
    shutil.copyfile(source, loader)
    with loader.open("rb") as f:
        dos = f.read(64)
        f.seek(int.from_bytes(dos[60:64], "little"))
        pe = f.read(24)
    if dos[:2] != b"MZ" or pe[:6] != b"PE\0\0\x64\x86" or len(pe) < 24 or not pe[23] & 0x20:
        raise ValueError("expected a Windows x64 WebView2Loader.dll")
    check = """
    $ErrorActionPreference = 'Stop'
    Import-Module "$PSHOME/Modules/Microsoft.PowerShell.Security/Microsoft.PowerShell.Security.psd1"
    $sig = Get-AuthenticodeSignature -LiteralPath $env:NB_LOADER
    $file = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($env:NB_LOADER)
    if ($sig.Status -ne 'Valid' -or
        $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation' -or
        $file.OriginalFilename -ne 'WebView2Loader.dll') { exit 1 }
    """
    shell = Path(os.environ.get("SystemRoot", "C:/Windows")) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    if subprocess.run([shell, "-NoProfile", "-NonInteractive", "-Command", check],
                      env=dict(os.environ, NB_LOADER=str(loader.resolve()))).returncode:
        raise ValueError("expected WebView2Loader.dll with a valid Microsoft signature")


def package(project: Path, target: str, output: Path, *, locked: bool = False,
            first_frame: str | None = None, identity=None, dmg=False, notarize=False,
            msix=False, publisher=None, timestamp_url=None, webview2_loader: Path | None = None) -> Path:
    if identity is not None:
        if (target not in ("macos", "windows") or not identity.strip()
                or identity.startswith("-") or not identity.isprintable() or re.search(r'["\\]', identity)):
            raise ValueError("expected a signing identity on macOS or Windows")
        if target == "windows" and not re.fullmatch("[0-9a-fA-F]{40}", identity):
            raise ValueError("Windows requires the certificate's 40-digit SHA1 thumbprint")
    if timestamp_url is not None:
        url = urlsplit(timestamp_url)
        if (target != "windows" or not identity or url.scheme not in ("http", "https")
                or not url.hostname or url.username is not None or re.search(r"[\\\s]", timestamp_url)):
            raise ValueError("--timestamp-url requires Windows, --identity and an HTTP or HTTPS server URL")
    if dmg and (target != "macos" or not identity):
        raise ValueError("--dmg requires --target macos and --identity")
    if notarize and not dmg:
        raise ValueError("--notarize requires --dmg")
    if msix or publisher is not None:
        if not (msix and target == "windows" and identity and (publisher or "").strip()):
            raise ValueError("--msix requires --target windows, --identity and --publisher")
    # Project build commands must not inherit notarization credentials.
    keys = ["NATIVEBIT_NOTARY_" + name for name in ("PROFILE", "KEY", "KEY_ID", "ISSUER")]
    saved = {k: os.environ.pop(k) for k in keys if k in os.environ}
    try:
        credentials = [saved.get(k, "") for k in keys] if notarize else None
        if credentials and not (credentials[0] or all(credentials[1:])):
            raise ValueError("provide a notary keychain profile or App Store Connect credentials")
        return _package(project, target, output, locked, first_frame, identity, dmg, credentials, publisher,
                        timestamp_url, webview2_loader)
    finally:
        os.environ.update(saved)


def _package(project, target, output, locked, first_frame, identity, dmg, credentials, publisher, timestamp_url,
             webview2_loader):
    if first_frame is not None and target != "web":
        raise ValueError("--first-frame requires --target web")
    capture = first_frame_options(first_frame) if first_frame is not None else None
    if webview2_loader is not None and target != "windows":
        raise ValueError("--webview2-loader requires --target windows")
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
                if "updates" in config:
                    import updates
                    updates.embed(stage, name, target, config)
                linux_entries(stage, name, config)
                linux_archive(stage, output / f"{name}-linux-x64.tar.gz")
            elif target == "windows":
                shutil.copy2(binary, output / f"{name}.exe")
                loader = webview2_loader and (lambda path: stage_loader(path, webview2_loader))
                # An update replaces the EXE and its versioned folder, nothing else.
                kept = loader if "updates" in config else None
                if kept and "assets" in config and any(
                        n.lower() == "webview2loader.dll" for n, _ in bundle.files(config["assets"])):
                    raise ValueError("assets already contain a WebView2Loader.dll")
                if "assets" in config or kept:
                    folder = bundle.copy_assets(config.get("assets"), output, versioned=True, extra=kept)
                if not config.keys() & {"updates", "icon", "assets"}:
                    nativebit.write_info(output, config["app"])
                if loader and not kept:
                    loader(output)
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
                strip_and_sign(app_bundle / "Contents" / "MacOS" / name, app_bundle, identity)
                if dmg:
                    disk_image(app_bundle, identity, credentials)
            if target == "windows" and identity:
                windows_package(output / f"{name}.exe", config, identity, publisher, timestamp_url)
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
    parser.add_argument("--identity", help="macOS certificate name or SHA1 thumbprint, Windows SHA1 thumbprint")
    parser.add_argument("--dmg", action="store_true", help="create a signed macOS disk image")
    parser.add_argument("--notarize", action="store_true", help="submit the DMG to Apple and staple the ticket")
    parser.add_argument("--msix", action="store_true", help="create a signed Windows package")
    parser.add_argument("--timestamp-url", help="Windows RFC 3161 timestamp server (HTTP or HTTPS)")
    parser.add_argument("--publisher", help="MSIX signing certificate subject")
    parser.add_argument("--webview2-loader", type=Path, help="path to Microsoft's signed x64 WebView2Loader.dll")
    parser.add_argument("--locked", action="store_true", help="require a matching nativebit.lock")


def package_args(args):
    return package(args.project, args.target, args.out_dir, locked=args.locked, first_frame=args.first_frame,
                   identity=args.identity, dmg=args.dmg, notarize=args.notarize, msix=args.msix,
                   publisher=args.publisher, timestamp_url=args.timestamp_url,
                   webview2_loader=args.webview2_loader)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    add_arguments(parser)
    args = parser.parse_args()
    print(package_args(args))
    return 0


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"package_app: {exc}", file=sys.stderr)
        raise SystemExit(1)
