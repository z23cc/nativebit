# Restart an external NativeBit project on save

From the NativeBit SDK directory, pass the path to an existing app created with
`scripts/nativebit.py new`. Use the same MoonBit toolchain and platform
prerequisites as [`nativebit.py run`](../README.mbt.md). On Windows x64, run
from an x64 Visual Studio developer shell and use `python` if that is the
name of your Python executable.

```sh
python3 scripts/dev_nativebit.py "../Counter Example"
python3 scripts/dev_nativebit.py "../Counter Example" --target web
```

The first command opens a desktop app on macOS or Windows x64. Use the
second on any supported SDK platform to serve the Web build. Open the
loopback URL printed by the current run. A Web restart can choose a new port,
so use the newly printed URL after an edit.

The tool starts a build immediately. It checks the project directory every
250 ms and starts a new `nativebit.py run` after observed edits have been
quiet for at least 400 ms. A restart stops the previous build or app and
starts a fresh build, so app state starts over. A build error or a closed
window leaves the watcher running. Save another edit to try again. Press
**Ctrl+C** in the watcher terminal to stop it and its build and app
processes.

Edits, additions, removals, and renames of regular project files count.
The watcher skips VCS metadata, `_build`, `target`, `.mooncakes`,
`.moonagent`, `node_modules`, Python caches, `.DS_Store`, and links.
Redirected standard output and error files are ignored by file identity, so writing a build log inside the project does not trigger another restart.
It watches the external project directory. SDK sources and dependencies
elsewhere are outside the watch scope. The watcher only reads the project.
The existing CLI uses a temporary workspace under the project's `_build`
directory for each run. If a child has to be force-stopped, its temporary
workspace may remain under `_build`.

Use `--poll-interval SECONDS` and `--debounce SECONDS` to adjust the check
interval and quiet period. Both accept positive fractional seconds.
