"""The portable asset tree and the three representations of one app icon."""
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import zlib


def checked(path):
    info = path.lstat()
    if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise ValueError(f"links are not allowed in bundles: {path}")
    return info


def source(project, name):
    if not isinstance(name, str) or not name or "\\" in name or ":" in name:
        raise ValueError("expected a project-relative path with / separators")
    for part in name.split("/"):
        if part in ("", ".", ".."):
            raise ValueError("expected a project-relative path")
        project = project / part
        checked(project)
    return project


def files(folder):
    """Shared by package and update-archive. Reject collisions at every level."""
    if not stat.S_ISDIR(checked(folder).st_mode):
        raise ValueError("assets must name a directory")
    result, pending, size = [], [folder], 0
    while pending:
        seen = set()
        for path in pending.pop().iterdir():
            name = path.name
            if (not re.fullmatch(r"[A-Za-z0-9_ -][A-Za-z0-9_. -]*", name)
                    or name.endswith((".", " ")) or name.lower() in seen
                    or re.fullmatch(r"(?i)(?:con|aux|prn|nul|com\d|lpt\d) *", name.split(".")[0])):
                raise ValueError(f"invalid or colliding asset name: {path}")
            seen.add(name.lower())
            info = checked(path)
            if stat.S_ISDIR(info.st_mode):
                pending.append(path)
            elif stat.S_ISREG(info.st_mode):
                size += info.st_size
                if len(result) >= 4096 or size > 256 << 20:
                    raise ValueError("assets exceed 4096 files or 256 MiB")
                result.append((path.relative_to(folder).as_posix(), path))
            else:
                raise ValueError(f"expected a regular asset file: {path}")
    return sorted(result)


def content_name(entries):
    digest = hashlib.sha256()
    for name, path in entries:
        digest.update(struct.pack("<QQ", len(name), path.stat().st_size))
        digest.update(name.encode("ascii"))
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                digest.update(chunk)
    return "assets-" + digest.hexdigest()[:16]


def copy_assets(folder, output, *, versioned=False, extra=None):
    dest = output / "assets"
    entries = files(folder) if folder else []
    if not entries and not extra:
        return None
    dest.mkdir()
    for name, src in entries:
        path = dest / name
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, path)
    if extra:
        extra(dest)
    if versioned:
        name = content_name(files(dest))
        dest.rename(output / name)
        return name


def icon(path):
    error = "app.icon must be a square 1024 x 1024 PNG file"
    if not path.is_file():
        raise ValueError(error)
    with path.open("rb") as f:
        header = f.read(33)
        if (not header.startswith(b"\x89PNG\r\n\x1a\n" + struct.pack(">I4sII", 13, b"IHDR", 1024, 1024))
                or zlib.crc32(header[12:29]) != int.from_bytes(header[29:], "big")):
            raise ValueError(error)
        pixels = False
        while len(chunk := f.read(8)) == 8:
            length, tag = struct.unpack(">I4s", chunk)
            crc = zlib.crc32(tag)
            while length:
                block = f.read(min(length, 65536))
                if not block:
                    raise ValueError(error)
                crc = zlib.crc32(block, crc)
                length -= len(block)
            if f.read(4) != struct.pack(">I", crc):
                raise ValueError(error)
            pixels |= tag == b"IDAT"
            if tag == b"IEND" and pixels:
                return path
    raise ValueError(error)


def mac_icon(contents, png):
    with tempfile.TemporaryDirectory() as tmp:
        icons = Path(tmp) / "AppIcon.iconset"
        icons.mkdir()
        for side in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                suffix = "@2x" if scale == 2 else ""
                target = icons / f"icon_{side}x{side}{suffix}.png"
                subprocess.run(["sips", "-Z", str(side * scale), png, "--out", target],
                               check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["iconutil", "-c", "icns", icons, "-o", contents / "Resources/AppIcon.icns"],
                       check=True)
    plist = contents / "Info.plist"
    plist.write_bytes(plistlib.dumps(dict(plistlib.loads(plist.read_bytes()), CFBundleIconFile="AppIcon.icns")))


def win_icons(png):
    # Group entries refer to separate RT_ICON resource IDs, unlike ICO offsets.
    sizes = (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)
    group = bytearray(struct.pack("<HHH", 0, 1, len(sizes)))
    resources = {}
    with tempfile.TemporaryDirectory() as tmp:
        win_images(png, sizes, tmp)
        for index, side in enumerate(sizes, 1):
            image = (Path(tmp) / f"{side}.png").read_bytes()
            resources[3, index] = image
            group.extend(struct.pack("<BBBBHHIH", side % 256, side % 256, 0, 0, 1, 32, len(image), index))
    resources[14, 1] = bytes(group)
    return resources


def win_images(png, sizes, tmp):
    script = """
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName System.Drawing
    if ([IO.Path]::GetExtension($env:NB_ICON) -eq '.exe') {
        $src = [Drawing.Icon]::ExtractAssociatedIcon($env:NB_ICON).ToBitmap()
    } else {
        $src = [Drawing.Image]::FromFile($env:NB_ICON)
    }
    foreach ($n in $env:NB_SIZES.Split(',')) {
        $side = [int]$n
        $bmp = [Drawing.Bitmap]::new($side, $side)
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.DrawImage($src, 0, 0, $side, $side)
        $g.Dispose()
        $bmp.Save((Join-Path $env:NB_OUT "$n.png"), [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    }
    $src.Dispose()
    """
    subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
                   env=dict(os.environ, NB_ICON=str(png), NB_SIZES=",".join(map(str, sizes)),
                            NB_OUT=str(tmp)), check=True)
