"""Build the Linux Counter, Catalog and Workbench together in one archive."""

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

import nativebit
from package_app import linux_archive


def examples(output: Path, *, test_host: Path | None = None) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        starters = list(nativebit.TEMPLATES) if test_host else ["counter"]
        projects = [work / name for name in starters]
        for project in projects:
            nativebit.new(project, project.name)
        # Font embedding writes generated sources beside the fonts. Keep the checkout read-only.
        apps = work / "apps"
        shutil.copytree(nativebit.SDK / "apps", apps,
                        ignore=shutil.ignore_patterns("_build", ".mooncakes", "node_modules"))
        (work / "moon.work").write_text("members = []\n", encoding="utf-8")
        subprocess.run(["moon", "work", "use", nativebit.SDK, apps, *projects], cwd=work, check=True)
        if test_host is None:
            nativebit.build_linux_host(work)
        else:
            (work / "_build/linux").mkdir(parents=True, exist_ok=True)
            shutil.copyfile(test_host, work / "_build/linux/host.o")
            nativebit.build_linux_http(work)
        flags = ["--release", "--strip"] if test_host is None else []
        result = subprocess.run(["moon", "build", "--frozen", "--deny-warn", "--output-json",
                                 "--target", "native", *flags, apps / "linux", *(p / "linux" for p in projects)],
                                cwd=work, text=True, stdout=subprocess.PIPE)
        if result.returncode:
            print(result.stdout)
            result.check_returncode()
        folder = work / "nativebit"
        folder.mkdir()
        binaries = [(nativebit.TEMPLATES[name].values["MODULE"], name) for name in starters]
        for module, name in [*binaries, ("z23cc/nativebit_apps", "catalog")]:
            binary = nativebit.artifact(result.stdout, f"{module}/linux", "native", work)
            shutil.copy2(binary, folder / name)
            (folder / name).chmod(0o755)
        linux_archive(folder, output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    examples(parser.parse_args().output)
