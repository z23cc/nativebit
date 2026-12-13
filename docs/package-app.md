# Package a standalone NativeBit app

From a NativeBit SDK checkout, use `scripts/package_app.py` to build an external
project created with `scripts/nativebit.py new`. The project needs the format 1
`nativebit.json`, the matching SDK version in `moon.mod`, and the entry point
for the selected target. Use the same Python and MoonBit toolchain as
`nativebit.py run`.

```sh
python3 -B scripts/nativebit.py new ../counter
python3 -B scripts/package_app.py ../counter --target macos --out-dir ../counter-macos
python3 -B scripts/package_app.py ../counter --target web --out-dir ../counter-web
```

In an x64 Visual Studio developer shell on Windows with the Windows SDK:

```powershell
python -B scripts/package_app.py ../counter --target windows --out-dir ../counter-windows
```

Each target uses `moon build --release --strip`. Select one target per invocation. The output directory must be new, and its
parent must exist. An existing directory, file, or symlink at the destination
is rejected. The command prints the output path on success.

| Target | Build host | Output for `outside/counter` |
| --- | --- | --- |
| `macos` | macOS with Xcode command-line tools | `counter.app` with `Contents/Info.plist` and `Contents/MacOS/counter`, built for the toolchain's architecture and deployment target |
| `windows` | Windows x64 with MSVC | `counter.exe`, linked with the NativeBit host and using Windows system libraries |
| `web` | A host that supports the MoonBit `wasm-gc` build | `index.html`, `app.mjs`, `web.wasm`, and the SDK's browser runtime modules under `js/`, plus `files.mjs` and `files-worker.mjs` for Explorer |

Serve the Web directory over HTTP or HTTPS on a static host. Use
`application/wasm` for `.wasm` and a JavaScript MIME type for `.mjs`, and use a
browser with WebAssembly GC support. The output can also be served at a URL
subpath because its generated asset URLs are relative.

Keep both Explorer file modules beside `app.mjs`. The packager checks for
`files-worker.mjs` when the entry point or importer references it. Older projects
that only use FileReader still package without a worker. If a browser cannot
start a module worker, Explorer uses FileReader and decodes on the main thread.

Packaging copies the compiled application and the listed Web deployment files.
Project source trees, SDK source trees, build caches, and user data directories
stay outside the output. Native entry points should use the system libraries
and statically linked dependencies. Custom DLLs, dylibs, resource bundles, and
extra Web assets require a separate application-specific packaging step.

This command creates local build output without launching the application.
Signing, notarization, installer creation, store submission, and deployment
are separate steps.
