"""Build and exercise the macOS VoiceOver example and IME workbench before publishing its ZIP."""

import hashlib
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

from nativebit import artifact
from probe_source import git_commit

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "_build/dist/NativeBit-macos-ax-acceptance.zip"


def build_examples(target: Path) -> tuple[Path, Path]:
    env = dict(os.environ, MACOSX_DEPLOYMENT_TARGET="14.0")
    subprocess.run(["bash", "scripts/build_macos_host.sh"], cwd=ROOT, env=env, check=True)
    build = subprocess.run(
        ["moon", "build", "--target", "native", "--release", "--strip", "--deny-warn",
         "--target-dir", target, "--output-json", "examples/ax_validation_mac", "apps/workbench"],
        cwd=ROOT, env=env, stdout=subprocess.PIPE, text=True,
    )
    if build.returncode:
        print(build.stdout)
        build.check_returncode()
    return (
        artifact(build.stdout, "z23cc/nativebit_examples/ax_validation_mac", "native", ROOT),
        artifact(build.stdout, "z23cc/nativebit_apps/workbench", "native", ROOT),
    )


def stage_binary(source: Path, app: Path) -> tuple[str, str]:
    shutil.copy(source, app)
    # The MoonBit runtime archive can retain absolute debug paths after moon --strip.
    subprocess.run(["/usr/bin/strip", "-S", app], check=True)
    if os.fsencode(ROOT) in app.read_bytes():
        raise ValueError("the executable still contains the checkout path")
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", app], check=True)
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    arch = subprocess.check_output(["lipo", "-archs", app], text=True).strip()
    build_info = subprocess.check_output(["vtool", "-show-build", app], text=True)
    (minimum,) = [line.split()[1] for line in build_info.splitlines()
                  if line.strip().startswith("minos ")]
    return arch, minimum


def main() -> None:
    revision = git_commit(ROOT)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT.parent) as tmp:
        stage = Path(tmp)
        # The external host archive is a linker flag. Force a fresh link for this revision.
        ax_bin, workbench_bin = build_examples(stage / "build")
        app = stage / "NativeBit-AX"
        workbench = stage / "NativeBit-Workbench"
        arch, minimum = stage_binary(ax_bin, app)
        if stage_binary(workbench_bin, workbench) != (arch, minimum):
            raise ValueError("the macOS executables target different systems")
        shutil.copy(ROOT / "docs/macos-acceptance.md", stage / "README.md")
        shutil.copy(ROOT / "LICENSE", stage)
        (stage / "BUILD.txt").write_text(
            f"commit {revision}\narchitecture {arch}\nmacOS {minimum}+\nworkbench {workbench.name}\n",
            encoding="utf-8",
        )
        subprocess.run([app, "--check"], cwd=stage, check=True, timeout=45)
        subprocess.run([workbench, "--snap", stage / "workbench.png"], cwd=stage, check=True, timeout=45)
        files = [stage / "BUILD.txt", stage / "LICENSE", app, workbench, stage / "README.md"]
        sums = stage / "SHA256SUMS"
        sums.write_text("".join(
            f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in files
        ), encoding="utf-8")
        with ZipFile(stage / OUT.name, "w", compression=ZIP_DEFLATED) as archive:
            for path in [*files, sums]:
                archive.write(path, path.name)
        (stage / OUT.name).replace(OUT)
    print(OUT)


if __name__ == "__main__":
    main()
