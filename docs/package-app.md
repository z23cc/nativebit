# Package a standalone NativeBit app

From the root of a checkout or [extracted source SDK](sdk.md),
use `scripts/nativebit.py package` to build an external
project created with `scripts/nativebit.py new`. The project needs the format 1
`nativebit.json`, the matching SDK version in `moon.mod`, and the entry point
for the selected target. Use the same Python and MoonBit toolchain as
[`nativebit.py run`](../README.mbt.md#quick-start). Keep the application outside
the SDK directory. Counter, Gallery, Logviewer and Explorer use the same commands.

The original `scripts/package_app.py` entry point accepts the same arguments. The project, application output and any build logs should stay outside the extracted SDK.

## Build a target

```sh
python3 -B scripts/nativebit.py new ../counter
python3 -B scripts/nativebit.py doctor ../counter --target web
python3 -B scripts/nativebit.py check ../counter
# On macOS
python3 -B scripts/nativebit.py package ../counter --target macos --out-dir ../counter-macos
# On any supported Web build host
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../counter-web
```

On Windows, create the same Counter project first. Run this command in an
x64 Visual Studio developer shell with the Windows SDK.

```powershell
python -B scripts/nativebit.py doctor ../counter --target windows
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

On macOS the packager removes local symbols from the executable and signs the finished bundle ad hoc. Ship only `counter.app` and keep the matching unstripped `symbols/counter` from the same output directory for crash reports. Check the UUID with `/usr/bin/dwarfdump --uuid symbols/counter`, then run `atos -o symbols/counter -l <load-address> <address>` using the addresses in the report.

## Rebuild against a pinned SDK

After validating an application with an extracted SDK, [record the snapshot](sdk.md) once. To reproduce it, use the SDK that matches the project's `nativebit.lock`. Keep the original ZIP and the lock with the source distribution.

```sh
python3 -B scripts/nativebit.py doctor ../counter --target web --locked
python3 -B scripts/nativebit.py check ../counter --locked
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../counter-rebuilt --locked
```

An SDK mismatch stops the build before compilation. Restore the correct extraction and retry. A lock does not select the compiler, sign the output or guarantee identical native binaries across machines.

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

Applications using the [optional HTTP adapter](../platform/web/WEB_ABI.md#6-optional-http-transport) must reference `./js/http_client.mjs` from `web/app.mjs`. The CLI then adds `js/http_client.mjs` from the SDK to the site. A reference to `./js/image_decoder.mjs` adds the [image decoder](../platform/web/WEB_ABI.md#11-optional-image-decoder) in the same way. The CLI checks the shared host modules and the target entry before compiling. Keep the JS and Wasm files from the same build together.

Packaging copies the compiled application and the listed Web deployment files.
Project source trees, SDK source trees, build caches, and user data directories
stay outside the output. Native entry points should use the system libraries
and statically linked dependencies. Custom DLLs, dylibs, resource bundles, and
extra Web assets require a separate application-specific packaging step.

This command creates local build output without launching the application.
Signing, notarization, installer creation, store submission, and deployment
are separate steps.

### Notification prerequisites

A macOS app needs a bundle identifier. Windows desktop toasts require a separately installed current-user Programs shortcut named `<AppUserModelID>.lnk` targeting the executable, with that AppUserModelID and a stub ToastActivatorCLSID, plus the registered launch scheme. Neither the build nor the runtime creates shortcuts or imports the registry file. Web staging copies the notification worker to the site root when the entry imports `./js/notify.mjs`. The app registers it explicitly. See [系统通知和应用图标](system.md#系统通知和应用图标).
