# Restart an external NativeBit project on save

From the NativeBit SDK directory, pass the path to an existing app created with
`scripts/nativebit.py new`. Use the same MoonBit toolchain and platform
prerequisites as [`nativebit.py run`](../README.mbt.md#quick-start). On Windows x64, run
from an x64 Visual Studio developer shell and use `python` if that is the
name of your Python executable.

```sh
python3 scripts/nativebit.py dev "../Counter Example"
python3 scripts/nativebit.py dev "../Counter Example" --target web
```

The first command opens a desktop app on macOS or Windows x64. The second
serves the Web build on any supported SDK platform. Open the printed
loopback URL once, even if the first build fails. Save an edit to reload the page
automatically. The address stays the same until you stop the watcher.
Restarting the watcher can change the port and therefore the browser storage
origin.

## Watch a pinned project

For a project with a [verified lock](sdk.md), run these commands from the matching extracted SDK.

```sh
python3 -B scripts/nativebit.py doctor "../Counter Example" --target web --locked
python3 -B scripts/nativebit.py dev "../Counter Example" --target web --locked
```

A mismatch at startup exits before the watcher starts. A later change to `nativebit.lock` triggers a restart. A failed check stops that build and leaves the watcher waiting. Restoring the correct project lock triggers another attempt. Stop and relaunch the watcher when switching SDK directories. The original `scripts/dev_nativebit.py` entry point accepts the same options.

## Working on Explorer

Use a new directory for the first command. You can also watch an existing
Counter, Gallery, Logviewer or Explorer project by running just the last command.

```sh
python3 -B scripts/nativebit.py new "../Explorer" --template explorer
python3 -B scripts/nativebit.py check "../Explorer"
python3 -B scripts/nativebit.py dev "../Explorer"
```

Open files inside the running app with the picker or by dropping them on
the window. To pass startup files, stop the watcher and use
`python3 -B scripts/nativebit.py run "../Explorer" --open README.mbt.md`.
The watcher accepts `--target web`, `--locked`, `--poll-interval` and `--debounce`. Pass `--open` to desktop `run` directly.

## What restarts

The tool starts a build immediately. It checks the project directory every
250 ms and rebuilds after observed edits have been quiet for at least 400 ms.
On desktop it stops the previous build or app and starts a fresh `nativebit.py run`.
On Web it builds a temporary site with `nativebit.py package` and keeps serving
the last successful build until the new one is ready. A development-only
script listens for updates over EventSource. Each update reloads the whole
page. If your content security policy
blocks the development script or EventSource, refresh the same URL manually.
Standalone packages and `run --target web` contain no reload script.

## State across restarts

An app keeps its state across these restarts with one call to
`signal_persist.keep_dev_state(driver, save, load)` (the counter does
this with its count): `load` applies the saved text once, `save` is
written back when changed, compared at most once every 500 ms. Under
`dev` the platform entry opens the existing app store for it: desktop
reads the folder in `NB_DEV_STATE` (`_build/dev-state`, so `moon clean`
resets it), the Web uses the store's localStorage adapter. Because that
is localStorage, Web state also survives closing the tab and restarting
`dev` on the same port; it ends when the port changes or browser storage
is cleared. Packaged runs keep nothing. State above the store's size
limit is not kept, and one printed line says so.

A build error or a closed window leaves the watcher running. Save another edit to try again. Press
**Ctrl+C** in the watcher terminal to stop it and its build and app
processes. The watcher does not transfer the open documents, pending tasks or
Recent list. [Explorer preferences](phase6.md#66-桌面文件选择与偏好) already saved
on disk can be read on the next launch. Stop the watcher before
[packaging the application](package-app.md).

## Recover from a build error

On Web, a failed first build opens a recovery page. A later failure shows
a collapsible **Build failed** panel over the last working app. Click its
heading to move the details out of the way. Each open tab gets the current
error, including tabs opened after the failure. A successful rebuild clears
the panel and reloads the app.

The panel shows up to three project compiler errors, each limited to the
first 400 characters of the first line. Look in the terminal for complete
messages, source excerpts and errors in dependencies. For example, look for
`app/counter.mbt:141:17-141:17: error [3002]` followed by the compiler message
and source excerpt. Fix the file and save it. If the watcher reports a missing
lock, restore the verified `nativebit.lock`. A lock mismatch at startup
stops the command before it opens a port.

## What triggers a build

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
