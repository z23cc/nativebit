# Package a standalone NativeBit app

From the root of a checkout or [extracted source SDK](../README.mbt.md#local-source-sdk),
use `scripts/nativebit.py package` to build an external
project created with `scripts/nativebit.py new`. The project needs the format 1
`nativebit.json`, the matching SDK version in `moon.mod`, and the entry point
for the selected target. Use the same Python and MoonBit toolchain as
[`nativebit.py run`](../README.mbt.md#quick-start). Keep the application outside
the SDK directory. Counter, Gallery, Logviewer and Explorer use the same commands.

The original `scripts/package_app.py` entry point remains available. Add `--locked` to require the [pinned SDK](../README.mbt.md#local-source-sdk) before building. Use `nativebit.py doctor PROJECT --target web` to check the Web entry without creating an output directory.

## Build a target

```sh
python3 -B scripts/nativebit.py new ../counter
python3 -B scripts/nativebit.py check ../counter
# On macOS
python3 -B scripts/nativebit.py package ../counter --target macos --out-dir ../counter-macos
# On any supported Web build host
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../counter-web
```

On Windows, create the same Counter project first. Run this command in an
x64 Visual Studio developer shell with the Windows SDK.

```powershell
python -B scripts/nativebit.py package ../counter --target windows --out-dir ../counter-windows
```

Each target uses `moon build --release --strip`. Select one target per invocation. The output directory must be new, and its
parent must exist. An existing directory, file, or symlink at the destination
is rejected. If staging fails, the tool removes the output directory it created.
The command prints the output path on success. The desktop app name comes
from the last component of the module name in `moon.mod`.

| Target | Build host | Output for `outside/counter` |
| --- | --- | --- |
| `macos` | macOS with Xcode command-line tools | `counter.app` with `Contents/Info.plist` and `Contents/MacOS/counter`, built for the toolchain's architecture and deployment target |
| `windows` | Windows x64 with MSVC | `counter.exe`, linked with the NativeBit host and using Windows system libraries |
| `web` | A host that supports the MoonBit `wasm-gc` build | `index.html`, `app.mjs`, `web.wasm`, and the SDK's browser runtime modules under `js/`, plus `files.mjs` and `files-worker.mjs` for Explorer |

## Run the packaged Explorer

For a project created with [`--template explorer`](phase6.md#运行-explorer),
choose the commands for the host you are using. Desktop users can omit
`--open` to start with the sample workspace and use **Open files** or drop files.

```sh
# macOS
python3 -B scripts/nativebit.py package ../Explorer --target macos --out-dir ../Explorer-macos
../Explorer-macos/explorer.app/Contents/MacOS/explorer --open README.mbt.md
```

```powershell
# Windows x64
python -B scripts/nativebit.py package ../Explorer --target windows --out-dir ../Explorer-windows
..\Explorer-windows\explorer.exe --open README.mbt.md
```

```sh
# Web
python3 -B scripts/nativebit.py package ../Explorer --target web --out-dir ../Explorer-site
python3 -m http.server 8000 --bind 127.0.0.1 --directory ../Explorer-site
```

Open `http://127.0.0.1:8000/`, select a UTF-8 file and check that its name
appears in the workspace. Press Ctrl+C in the terminal to stop the server.
For a repeatable check, run the [Explorer browser replay](../bench/web/README.md#explorer-replay).

## Deployment contents

Serve the Web directory over HTTP or HTTPS on a static host. Use
`application/wasm` for `.wasm` and a JavaScript MIME type for `.mjs`, and use a
browser with WebAssembly GC support. The output can also be served at a URL
subpath because its generated asset URLs are relative.

Ship the whole site from one build. Each template includes six host modules
under `js/`. Explorer adds two modules beside `app.mjs`, for eleven files in
total. The packager copies `files-worker.mjs` when present and checks for
the literal Worker or URL references used by the template. Older FileReader-only
entries can still package without it. A worker startup failure makes Explorer
use FileReader on the main thread. A successful import alone does not establish
that the worker ran. See the [Web entry contract](../platform/web/WEB_ABI.md#5-explorer-template).

Packaging copies the compiled application and the listed Web deployment files.
Project source trees, SDK source trees, build caches, and user data directories
stay outside the output. Native entry points should use the system libraries
and statically linked dependencies. Custom DLLs, dylibs, resource bundles, and
extra Web assets require a separate application-specific packaging step.

This command creates local build output without launching the application.
Signing, notarization, installer creation, store submission, and deployment
are separate steps.
