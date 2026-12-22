"""Collect the four preview artifacts from one successful NativeBit main run."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import re
import subprocess
import tempfile
from pathlib import Path
from zipfile import BadZipFile, ZipFile, ZipInfo

from nativebit import SDK, WEB_HOST_FILES
from package_sdk import verify_archive
from sdk_snapshot import MANIFEST

REPO = "z23cc/nativebit"
SOURCE = "NativeBit-source-sdk"
MAC = "NativeBit-macos-ax-acceptance"
WEB = "NativeBit-web-acceptance"
WINDOWS = "NativeBit-windows-x64-acceptance"
SAFARI_CHECKS = (
    "Safari 版本、输入法、VoiceOver 与硬件键盘配置",
    "中文排版、圆角、阴影、滚动裁剪",
    "滚动列表及编辑器时的候选窗位置、组字保留、选词提交次数",
    "VoiceOver 对编辑器和主题按钮的实际朗读、激活次数、焦点与原文",
    "硬件键盘 Enter、空格激活结果（无键盘时注明）",
)
MANUAL = {
    "windows-x64": (WINDOWS, "Windows x64", (
        "显卡、驱动、显示器型号、刷新率、双屏 DPI",
        "双屏移动、K1/K2 分别输入与切回焦点，附 focus 日志",
        "微软拼音改词、翻页、滚动、切焦和最终文本",
        "Narrator 实际朗读及主题切换",
        "单屏滚动、画面异常、DXGI 呈现进度，附 dxgi 日志",
        "同机 W0、W1、W2、W5 对照，附原始 JSON",
    )),
    "safari-macos": (WEB, "macOS Safari", SAFARI_CHECKS),
    "safari-ios-ipados": (WEB, "iPhone 或 iPad Safari", SAFARI_CHECKS),
    "macos-voiceover-ime": (MAC, "macOS VoiceOver 与输入法", (
        "输入法、VoiceOver 设置、选词提交次数",
        "姓名单行，初始、报错和清除时的朗读与选区",
        "备注多行，初始、报错和清除时的朗读与选区",
        "双向错误关联、默认无效提示与再次清除",
        "工作台滚动时的候选窗位置、组字保留与提交次数",
    )),
}
KITS = {
    MAC: {"NativeBit-AX", "BUILD.txt", "README.md", "LICENSE"},
    WEB: {"README.md", "LICENSE", "site/apps/web_workbench/index.html",
          "site/apps/web_workbench/app.mjs", "site/apps/web_workbench/web_workbench.wasm",
          *("site/" + name for name in WEB_HOST_FILES)},
    WINDOWS: {"NativeBit.exe", "focus_probe.exe", "LICENSE", "docs/windows-acceptance.md",
              "scripts/windows_acceptance.py", *("bench/electron-baseline/" + name for name in
              ("package.json", "main.js", "preload.js", "renderer.js", "index.html"))},
}


def api(endpoint: str) -> bytes:
    reply = subprocess.run(
        ["gh", "api", "--hostname", "github.com", f"repos/{REPO}/actions/{endpoint}"],
        capture_output=True, timeout=120,
    )
    if reply.returncode:
        # Download errors can include temporary signed URLs.
        raise ValueError(f"gh api failed for {endpoint} (exit {reply.returncode})")
    return reply.stdout


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sums(files: dict[str, bytes]) -> bytes:
    return "".join(f"{digest(data)}  {name}\n" for name, data in sorted(files.items())).encode()


def read_files(data: bytes) -> dict[str, bytes]:
    with ZipFile(io.BytesIO(data)) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError("duplicate artifact entry")
        return {name: archive.read(name) for name in names}


def check_files(files: dict[str, bytes], expected: set[str]) -> None:
    recorded = files.pop("SHA256SUMS")
    if files.keys() != expected or not all(files.values()):
        raise ValueError("missing, empty or unexpected artifact files")
    # The three kit builders and the SDK job use different file orders.
    if sorted(recorded.splitlines()) != sorted(sums(files).splitlines()):
        raise ValueError("SHA256SUMS mismatch")


def check_sdk(files: dict[str, bytes]) -> str:
    names = [name for name in files if re.fullmatch(r"nativebit-sdk-[\w.+-]+\.zip", name)]
    if len(names) != 1:
        raise ValueError("expected exactly one SDK ZIP")
    name = names[0]
    check_files(files, {name, "install-sdk.pyz"})
    with ZipFile(io.BytesIO(files[name])) as sdk:
        verify_archive(sdk)
        version = json.loads(sdk.read(MANIFEST))["version"]
        if name != f"nativebit-sdk-{version}.zip":
            raise ValueError("SDK filename does not match its manifest")
        installer = read_files(files["install-sdk.pyz"])
        scripts = ("install_sdk.py", "package_sdk.py", "nativebit.py", "sdk_snapshot.py")
        expected = {
            "__main__.py" if script == "install_sdk.py" else script: sdk.read("scripts/" + script)
            for script in scripts
        }
        if installer != expected:
            raise ValueError("installer does not match SDK sources")
    return version


def download(run_id: int, commit: str) -> tuple[dict, dict]:
    """Check the GitHub run and artifact digests before opening any nested kit."""
    endpoint = f"runs/{run_id}"
    run = json.loads(api(endpoint))
    expected = {"id": run_id, "path": ".github/workflows/stable_check.yml", "event": "push",
                "head_branch": "main", "head_sha": commit, "status": "completed", "conclusion": "success"}
    for key, value in expected.items():
        if run[key] != value:
            raise ValueError(f"expected run {key}={value}, got {run[key]}")
    items = json.loads(api(f"{endpoint}/artifacts?per_page=100"))["artifacts"]
    archives = {}
    sources = {}
    for name in (SOURCE, *KITS):
        matches = [item for item in items if item["name"] == name]
        if len(matches) != 1 or matches[0]["expired"]:
            raise ValueError(f"{name}: need one unexpired artifact")
        item = matches[0]
        origin = item["workflow_run"]
        if origin["id"] != run_id or origin["head_sha"] != commit:
            raise ValueError(f"{name}: different run or commit")
        data = api(f"artifacts/{int(item['id'])}/zip")
        if item["digest"] != f"sha256:{digest(data)}":
            raise ValueError(f"{name}: GitHub artifact digest mismatch")
        parts = read_files(data)
        archives[name] = parts
        sources[name] = {"id": item["id"], "digest": item["digest"],
                         "files": {path: digest(content) for path, content in parts.items()}}

    return archives, sources


def manual_form(title: str, checks: tuple[str, ...], commit: str, url: str,
                kit: str, checksum: str) -> bytes:
    rows = "".join(f"| {item} | 未测 |\n" for item in checks)
    return f"""# {title} 验收记录

提交 `{commit}` · [主线检查]({url})

验收包 `{kit}` · SHA-256 `{checksum}`

请在包外保存副本，每台设备单独填写。按包内手册操作，附上观察结果和原始记录。

| 记录项 | 本次观察 |
| --- | --- |
| UTC 时间、设备型号、系统版本 | 未测 |
{rows}| 结论及异常复现步骤 | 未测 |
""".encode()


def collect(run_id: int, commit: str, output: Path) -> Path:
    archives, sources = download(run_id, commit)
    files = archives[SOURCE]
    version = check_sdk(files)
    for name, expected in KITS.items():
        parts = archives[name]
        if parts.keys() != {name + ".zip"}:
            raise ValueError(f"{name}: expected one kit ZIP")
        inner = read_files(parts[name + ".zip"])
        # Older CI kits ship just the AX example. Require exactly the declared binaries.
        if name == MAC and b"workbench NativeBit-Workbench" in inner["BUILD.txt"].splitlines():
            expected = expected | {"NativeBit-Workbench"}
        check_files(inner, expected)
        if name == MAC and inner["BUILD.txt"].splitlines()[:1] != [f"commit {commit}".encode()]:
            raise ValueError("macOS build does not match the requested commit")
        files.update(parts)

    url = f"https://github.com/{REPO}/actions/runs/{run_id}"
    report = {
        "commit": commit, "run": url, "sdk_version": version, "artifacts": sources,
        "manual_required": list(MANUAL),
    }
    for area, (name, title, checks) in MANUAL.items():
        kit = name + ".zip"
        files[f"manual/{area}.md"] = manual_form(title, checks, commit, url, kit, digest(files[kit]))
    files["preview.json"] = (json.dumps(report, indent=2, sort_keys=True) + "\n").encode()
    files["README.md"] = instructions(version, commit, url)
    files["SHA256SUMS"] = sums(files)
    output.mkdir(parents=True, exist_ok=True)
    dest = output / f"NativeBit-preview-{commit[:12]}-{run_id}.zip"
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        path = Path(tmp) / dest.name
        with ZipFile(path, "w") as archive:
            for name, data in sorted(files.items()):
                archive.writestr(ZipInfo(name), data)
        path.replace(dest)
    return dest


def instructions(version: str, commit: str, url: str) -> bytes:
    return f"""# NativeBit {version} 验收包

构建提交 `{commit}` · [主线检查]({url})

先核对来源和外层 ZIP 摘要，解压到空目录。在本目录执行 `shasum -a 256 -c SHA256SUMS`。
`preview.json` 记录 CI 产物及其摘要。文件核对通过后，可在新目录安装源码 SDK。

```sh
python3 -I install-sdk.pyz nativebit-sdk-{version}.zip NativeBitSDK
python3 -B NativeBitSDK/scripts/nativebit.py new Counter
python3 -B NativeBitSDK/scripts/nativebit.py check Counter
```

操作指南见 `NativeBitSDK/docs/preview.md`。三份验收 ZIP 各自解压到新目录，核对各自的 SHA256SUMS。

- Windows x64 按包内 docs/windows-acceptance.md 检查双屏、输入法、Narrator 和 DXGI。
- Mac 和 iPhone 或 iPad 上的 Safari 使用同一个 Web 包，按包内 README.md 检查。
- macOS 按 AX 包内 README.md 验证 VoiceOver，工作台另测中文候选窗和滚动。

以上人工项目均待验收。将 manual/ 中的表格复制到包外，逐台填写。请保留原件供摘要复核。
旧版 AX 包若未附工作台，请用相同提交的源码运行 `moon run --target native --release apps/workbench`，
先执行 `bash scripts/build_macos_host.sh` 并在记录中注明工作台来源。
""".encode()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_id", type=int)
    parser.add_argument("--commit", required=True)
    args = parser.parse_args()
    if args.run_id <= 0 or not re.fullmatch("[0-9a-f]{40}", args.commit):
        parser.error("expected a positive run ID and a full lowercase commit SHA")
    try:
        result = collect(args.run_id, args.commit, SDK / "_build/dist")
    except (BadZipFile, OSError, ValueError, KeyError, subprocess.TimeoutExpired) as exc:
        parser.exit(1, f"preview collection failed: {exc}\n")
    print(f"{digest(result.read_bytes())}  {result}")


if __name__ == "__main__":
    main()
