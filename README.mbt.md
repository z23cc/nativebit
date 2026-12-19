# NativeBit (`z23cc/nativebit`)

NativeBit is a self-drawn UI framework for MoonBit. Write a view as `view(state) -> Element[Msg]` and handle messages in `update`. NativeBit reconciles the view with a retained scene, computes layout and sends drawing commands to the host.

The [same workbench](examples/workbench_app/app.mbt) runs on macOS, Windows x64 and the Web. It includes a 100,000-row list, a multiline editor and a command palette. The desktop hosts draw with Metal or D3D11 and run without a bundled browser. iOS and Android are experimental [platform probes](#ios-and-android-probes).

[Quick start](#quick-start) · [NativeBit Studio](#nativebit-studio) · [Gallery](#component-gallery) · [Log viewer](#standalone-log-viewer) · [Explorer](#file-and-log-explorer) · [RequestLab](https://github.com/z23cc/RequestLab) · [Platforms](#implementation-status) · [Benchmarks](#benchmarks) · [Build and test](#commands) · [中文文档](docs/README.md)

**[Phase 9.3](docs/phase9.md#93-项目搜索与跨文件跳转) · Project search**

In Studio on macOS, press **⇧⌘F** to search unsaved edits and files on disk. Press **Return** to open a result with the matching text selected. The [source SDK](#local-source-sdk) remains at `0.1.0`. Pin the exact snapshot for reproducible builds.

## What to try

| Goal | Start here |
|---|---|
| Build a desktop or Web app | [Run Counter](#quick-start) and see how the [view and update functions](#quick-example) fit together |
| Build a code editor | [Run Studio](#nativebit-studio) or embed the [editor](docs/editor.md) and [project scanner](docs/files.md#project-scans) in your own app |
| Customize controls | [Headless controls and skins](docs/headless.md) share keyboard behavior and accessibility across themes |
| Manage tabs and requests | [RequestLab](https://github.com/z23cc/RequestLab) uses [actions and subscriptions](docs/actions.md), [concurrent tasks](docs/phase7.md#79-并发任务组) and [JSON diagnostics](docs/phase7.md#73-代码排版与-json) on macOS and Web |
| Coordinate macOS and Windows peers | Run two counters on [macOS](docs/phase7.md#716-macos-多窗口) or [Windows](docs/phase7.md#717-windows-多窗口) with independent state and [send a message to the other window](examples/peers_app/app.mbt) |
| Check an interaction | [Capture screenshots and replay UI tests](docs/ui-testing.md) in Chromium and WebKit, or capture a native macOS first frame |
| Find repeated work | Inspect [view builds](docs/phase7.md#711-局部更新与子树复用) with `--updates` and [layout reuse](docs/phase7.md#712-布局复用与工作量统计) with `--layout` |

## Quick Start

Run commands from the repository root with MoonBit (tested with `0.1.20261207`) and Python 3. Start with `moon update` on a fresh checkout. For a standalone app you can also run the CLI from the root of an [extracted SDK](#local-source-sdk). Keep the project outside that directory.

**Standalone counter** · Choose a directory that does not exist. Use Python 3.9+, Node.js for the JS test and a C compiler for the native test. Desktop builds require Xcode on macOS or an x64 Visual Studio developer shell with the Windows SDK on Windows. Use `python` in place of `python3` on Windows.

```sh
python3 scripts/nativebit.py new "../Counter Example"
python3 scripts/nativebit.py doctor "../Counter Example"
python3 scripts/nativebit.py check "../Counter Example"
# macOS or Windows x64
python3 scripts/nativebit.py probe "../Counter Example"
python3 scripts/nativebit.py run "../Counter Example"
# Web
python3 scripts/nativebit.py run "../Counter Example" --target web
```

Edit `app/counter.mbt` in the generated project. The `check` command tests a click on Wasm, Wasm-GC, JS and native. The desktop `probe` checks six protocol versions and ARC on macOS, then prints `NATIVEBIT_PROBE_OK count=1` without opening a window.

- Desktop `run` selects the system host and rebuilds its native library. Click the counter to increment it. Close the window to return to the shell. The macOS entry also handles Cmd+Q. The Windows SDK entry passed the x64 MSVC and WARP checks. Interactive desktop validation remains open. Use `python scripts/nativebit.py probe "../Counter Example" --warp` on Windows to test offscreen drawing and a synthetic click.
- Web `run` prints a local URL. Open it in a browser with Wasm-GC support. Press Ctrl+C in the terminal to stop the server. Only the generated site is served.

Builds use the SDK containing the CLI. The CLI creates a temporary workspace under the project's `_build/` and leaves existing `moon.work` files alone. If your counter predates `nativebit.json` or lacks a platform entry, create a fresh project with `new` and copy your `app/` sources into it. Keep the new platform entries.

## NativeBit Studio

[Studio](examples/studio/) is a macOS example that combines a watched file tree, a code editor, a local shell and dockable panels. Its [search controller](examples/studio/search.mbt) searches open drafts first, then scans the project in the background. It checks each disk result again before opening it.

Studio puts buffer navigation next to the window title and groups editing, file and project actions in the [AppKit toolbar](docs/studio.md#native-macos-toolbar). Press **⌘F** for Find and Replace or **⇧⌘F** to search the project. On macOS 26 and later, apps linked against the macOS 26 SDK or newer get the system Liquid Glass toolbar. Code, file lists, search results and terminal output keep opaque backgrounds.

![NativeBit Studio with a native macOS toolbar above the file browser, editor and terminal](docs/studio-toolbar.png)

[See project search with highlighted matches](docs/studio-search.png)

### Try it on a copy

Run these commands from the repository root on macOS with MoonBit and Xcode installed. They create a temporary project and keep layout and draft data outside it. **Draft recovery stores plain text.** The local shell runs with your permissions in the launch directory.

```sh
bash scripts/build_macos_host.sh
state_dir="$(mktemp -d)"
project="$state_dir/project"
mkdir "$project"
cp examples/studio/main.mbt "$project/demo.mbt"
cp examples/studio/state.mbt examples/studio/view.mbt "$project/"
NATIVEBIT_STUDIO_ROOT="$project" \
NATIVEBIT_STUDIO_LAYOUT="$state_dir/layout.json" \
NATIVEBIT_STUDIO_DRAFTS="$state_dir/drafts" \
  moon run --target native examples/studio
```

1. Open `demo.mbt` and add `// unique draft` on a new line. Leave it unsaved and switch to `view.mbt`.
2. Press **⇧⌘F**, search for `unique draft` and press **Return**. Studio selects the text in the original draft. Press **⇧⌘F** again and replace the query with `Studio` to see matches across files. Use **↑** and **↓** to choose a result or **Esc** to cancel.
3. Press **⌘S** in the editor to save. If another program changed the file, Studio keeps your draft and [reports a conflict](docs/studio.md#save-and-resolve-a-conflict). Use **⌘P** to find an open file by name and **⌘W** to close it.

[Project search](docs/studio.md#search-project-text) matches case-sensitive, single-line text and shows up to 200 results. The scanner reads regular UTF-8 files up to 128 KiB each. See [scan limits and exclusions](docs/files.md#project-scans) and [draft recovery](docs/studio.md#recover-drafts).

## Desktop examples

These examples use the same macOS host archive as Studio. The [shared workbench](#run-the-shared-workbench) also runs on Windows x64 and Web.

| Example | What to try |
|---|---|
| [Terminal and PTY](examples/terminal_demo/) | [Run a shell with ANSI colors and scrollback](docs/terminal.md) |

### Run the shared workbench

These commands build the repository's workbench directly. They do not use the project generated above.

**Web** · With Node.js 24 installed, run the following command and open the printed localhost URL in Chrome. Stop the server with Ctrl+C.

```sh
python3 scripts/build_web_workbench.py --serve
```

**macOS** · With Xcode installed, build the Apple host library before linking the workbench.

```sh
./scripts/build_macos_host.sh
moon run --target native --release examples/workbench
```

**Windows x64** · [Download and run the MSVC test kit](docs/windows-acceptance.md) on a Windows PC, or build it from an x64 Visual Studio developer shell with the Windows SDK installed.

```powershell
python scripts/build_windows_host.py --package
```

## Component Gallery

Generate a standalone copy of the [gallery](examples/gallery_app/gallery.mbt) in a new directory. Edit `app/gallery.mbt` to change the view or update logic. The desktop and Web entry points share that file. The headless `probe` command is specific to the counter.

```sh
python3 scripts/nativebit.py new "../Gallery" --template gallery
python3 scripts/nativebit.py check "../Gallery"
# Desktop on macOS or Windows x64
python3 scripts/nativebit.py run "../Gallery"
# Web
python3 scripts/nativebit.py run "../Gallery" --target web
```

- Press Tab to move focus. Activate **Add one** with Space or Enter. **Reset** becomes available when the count is positive.
- Edit **Display name** and press Enter. The disabled field shows the last submitted value.
- Open **Sort**, use the arrow keys to skip the disabled item, then press Enter or Escape. Pick a color in the virtual list and switch themes. The selection follows the color when the order changes. Use **Sort → Disable list** to try navigating past a disabled list.
- Tab to **Basics**, then use the Left and Right arrow keys to switch sections. **History** is disabled. Home and End select the first and last available tabs.
- In **Choices**, press Space to toggle **Email alerts**. Tab enters **Delivery** once. Arrow keys move the selection between **Daily** and **Instant**, skipping **Hourly**. Turn **Enable alerts** off and back on to see the previous choices restored.
- In **Schedule**, open **Time zone** with Space or Enter. Press Down to move from London to Tokyo, skipping Paris. The preview keeps London until you confirm with Enter or Space. Escape, Tab and clicking outside cancel the change.
- In **Layers**, hover over or focus **Review changes** to see its tooltip. Press Escape to hide the tip, then open the dialog. Tab and Shift+Tab cycle between **Cancel** and **Save**. Escape returns focus to **Review changes**. Save shows a status message. Try **Show toast** twice, then **Dismiss toast**.

The Gallery template, like the counter, runs on the Signal entry points, which always publish NBAX v5 and need no opt-in. Elm projects still opt in to [NBAX v4](docs/phase5-spec.md#51b4-对话框提示与通知): to use [Dialog, Tooltip or Toast](base/overlays.mbt) in an existing Elm project, pass `nbax_v4=true` to both desktop `@host.run` calls and the Web `WebDriver::new`. Export `driver.protocol_version(index)` from the Web entry. Each version includes the earlier roles. [Tabs](base/tabs.mbt) and [Select](base/select.mbt) require at least v3, and [checkboxes, radio groups and switches](base/checkable.mbt) require at least v2. An Elm Web entry without an opt-in stays on v1.

## Standalone log viewer

Generate a [read-only log viewer](examples/logviewer_app/logviewer.mbt) with 100,000 deterministic sample lines. It uses no external log files or services.

```sh
python3 scripts/nativebit.py new "../Log viewer" --template logviewer
python3 scripts/nativebit.py check "../Log viewer"
# macOS or Windows x64
python3 scripts/nativebit.py run "../Log viewer"
# Web
python3 scripts/nativebit.py run "../Log viewer" --target web
```

Search for `超时` and press Enter after committing the composition. The first match is line 100. **Next** moves to line 200 and **Clear** returns to that line in the full list. **Append 100** adds another batch of sample lines. Search for `#37` followed by a space to try **Copy line** on a long record. The app waits for the host to acknowledge the full text before showing **Copied**.

The app is pure Signal: it queues copy, cancel and append through its own [`FrameWork`](signal_work/command.mbt), and the generated entries run it with `run_signal` on the desktop and `SignalWebEntry` on the Web. The Web entry forwards asynchronous copy results to the session that started them. See the [Web ABI](platform/web/WEB_ABI.md) for the copy callback and the [log viewer measurements](#log-viewer-resource-checks) for resource use.

## File and log explorer

Start [Explorer](examples/explorer_app/) with 100,000 sample lines or open your own UTF-8 text files. On macOS, Windows and the Web, select **Open files** or drop files onto the window. On desktop, you can also press ⌘O on macOS or Ctrl+O on Windows, or pass `--open` at startup. A batch can contain up to eight files, 8 MiB in total and 120,000 lines per file.

```sh
python3 scripts/nativebit.py new "../Explorer" --template explorer
python3 scripts/nativebit.py check "../Explorer"
# Desktop
python3 scripts/nativebit.py run "../Explorer" --open README.mbt.md --open LICENSE
# Web
python3 scripts/nativebit.py run "../Explorer" --target web
```

Pass one `--open` per file to desktop `run`. Omit both flags to use the samples. Explorer opens the batch read-only. A failed import keeps the existing table. See the [file limits and line counting rules](docs/phase6.md#62-文件合同).

Press Enter in **Search files** to search across all open files. [Large searches run in slices](docs/phase6.md#63-可取消的分帧搜索). You can keep reading and copying from the current table until the full result is ready. Choose **Cancel search** or press Esc to keep the current table. Submit another query to replace a running search.

Select **File**, **Line** or **Text** to sort the table. Select the same column again to reverse the order. [Large sorts run across frames](docs/phase6.md#64-排序和导入也可取消). You can select and copy rows while sorting. **Cancel sort** or Esc keeps the previous order. When the sort finishes, Explorer scrolls to the row you last selected.

The [desktop app](docs/phase6.md#66-桌面文件选择与偏好) keeps up to four successfully opened files in **Recent** for this window. Reopening a file reads its current contents. **Clear recent** forgets the list. Explorer saves only the theme, text size and sidebar width on normal close.

Right-click a row to copy the complete line. Use F2, F3 and F4 to switch between File, Matches and Settings. Drag the sidebar divider or change text size in Settings. Narrow windows offer **Next file** in place of the sidebar.

The Web app reads and decodes files locally in a [module worker](docs/phase6.md#65-后台读取文件). If the worker cannot start, Explorer falls back to FileReader. On both platforms Explorer splits large files across frames and replaces the table only after the whole batch succeeds. **Cancel import** keeps the previous documents. On the desktop you can also press Esc while a file is being read. Only the theme and sidebar width are saved in browser storage. See [Explorer and the new controls](docs/phase6.md) for keyboard behavior and current limits.

Use [restart on save](docs/dev-restart.md) during development. Stop the watcher with Ctrl+C before [packaging](docs/package-app.md) into a new directory.

```sh
python3 scripts/nativebit.py dev "../Explorer" --target web
python3 scripts/nativebit.py package "../Explorer" --target web --out-dir "../Explorer-site"
```

## Implementation Status

**Source SDK 0.1.0** · Four standalone templates cover a minimal app (`counter`), controls and accessibility (`gallery`), synthetic logs (`logviewer`) and local files (`explorer`). The [developer preview checklist](docs/phase5-spec.md#55-开发者预览准备) tracks the remaining work before a 0.2.0 release. Interactive Windows checks, Safari, real IME candidate windows and screen readers remain open. Automated copy tests use clipboard substitutes.

The four templates support macOS, Windows x64 and Web. [RequestLab](https://github.com/z23cc/RequestLab) is a standalone HTTP client for macOS and Web that pins the SDK in its own repository. [Studio](#nativebit-studio) uses macOS file and PTY adapters. Its [editor and text search](docs/editor.md#literal-search) are portable. Windows currently falls back to ordinary text for colored code spans.

[Phase 5.3](docs/phase5-spec.md#53-资源与性能验收) records resource use and performance. [Phase 5.4](docs/phase5-spec.md#54-移动端准入决定) adds mobile probes. Both mobile platforms still need physical device results. See [main CI](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain), [iOS and Web probes](https://github.com/z23cc/nativebit/actions/workflows/phase4_probes.yml) and [Android builds](https://github.com/z23cc/nativebit/actions/workflows/android_spike.yml) for results by commit.

| Platform | Verified scope | Remaining checks |
|---|---|---|
| [macOS](examples/workbench/) | The SDK supports [peer windows](examples/peers/) with AppKit, Metal and CoreText. The workbench also exercises native menus, IME and accessibility. CI runs 13 scripted scenarios. | The 7.14 single-window 120 Hz probe presented 90/90 frames. Multi-window measurements at 120 Hz remain open. |
| [Windows x64](docs/windows-acceptance.md) | [Peer windows](examples/peers_win/), Win32, D3D11, DirectWrite, TSF and UI Automation. MSVC tests, 14 replays and a WARP smoke test of the extracted kit passed. | Mixed DPI, Microsoft Pinyin, Narrator, single-display DXGI counters and paired hardware benchmarks. |
| [Web](platform/web/WEB_ABI.md) | Wasm-GC and Canvas2D. Chrome tests cover EditContext and the accessibility tree. WebKit and Chromium cover fallback input, simulated composition, touch and pixels at DPR 1 and 2. | Safari on real devices, desktop and mobile Chinese IMEs, screen readers and visual checks. |
| [iOS / iPadOS](docs/probes/p40c-ios-probe-report.md) | Device and Simulator builds. UIKit rendered to Metal drawables in Simulator. The [admission checker](scripts/check_ios_admission.py) evaluates recorded composition and display callbacks. | Signed-device tests of composition while scrolling and 120 Hz callbacks, then a custom input host. |
| [Android](docs/probes/p45-android-vulkan-spike-report.md#前台绘制与后台销毁) | Local Android 14 and 16 arm64 emulators each passed 100 rotation and background recovery cycles using software Vulkan. A [separate text probe](docs/probes/p45-android-text-route-report.md) verified mixed text and color glyphs. Both APKs build for arm64-v8a and x86_64. | The window draws rectangles and clips only. Glyph upload, Adreno/Mali measurements, IME and TalkBack remain open. |

See the [Phase 4 evidence and next checks](docs/phase4-spec.md#验证记录). The portable packages also run in Linux CI. There is no native Linux window host in this repository.

## Quick Example

Import `"z23cc/nativebit/element"` and `"z23cc/nativebit/base"` in your package’s `moon.pkg`. The button takes a label, a message, a theme and a stable key. The application owns the count.

```mbt nocheck
///|
enum Msg {
  Increment
}

///|
fn update(count : Int32, msg : Msg) -> Int32 {
  match msg {
    Increment => count + 1
  }
}

///|
fn view(count : Int32) -> @element.Element[Msg] {
  @base.button(
    "Clicks: \{count}",
    Increment,
    @base.Theme::light(),
    1UL,
    primary=true,
  )
}

///|
pub fn counter_app() -> @element.App[Int32, Msg] {
  { update, view, on_host: _ => None, }
}
```

The [counter template](templates/counter/app/counter.mbt.in) that `nativebit new` creates by default is the same app on the Signal frontend, without `element`: one `Signal` holds the count and a custom button built from Signal nodes reads it. The Gallery, Logviewer and Explorer templates still use `element`. See the [Phase 5 implementation plan](docs/phase5-spec.md) for the single-window API and platform acceptance criteria.

To test just the root package and the geometry example below, run `moon test --target all -p z23cc/nativebit`.

```mbt check
///|
test "basic color and geometry primitives" {
  let accent = @nativebit.Color::rgba(59, 130, 246, 255)
  assert_eq(accent.r(), 59)
  assert_eq(accent.g(), 130)
  assert_eq(accent.b(), 246)
  assert_eq(accent.with_opacity(0.5).a(), 128)

  let clip = @nativebit.Rect::new(0.0, 0.0, 100.0, 80.0).intersect(
    @nativebit.Rect::new(40.0, 20.0, 100.0, 100.0),
  )
  assert_eq(clip, Some(@nativebit.Rect::new(40.0, 20.0, 60.0, 60.0)))
}
```

## Benchmarks

### Partial repaint

Applications still submit complete frames. Set desktop flags before launch. Remove them to return to full drawing.

| Renderer | Default | How to check |
|---|---|---|
| [Web Canvas](docs/phase7.md#713-web-局部重绘) | Automatic | [`inspect --damage`](docs/ui-testing.md) reports pixels copied to the display canvas |
| [macOS Metal](docs/phase7.md#714-macos-metal-局部重绘) | Full | Set `NATIVEBIT_METAL_DAMAGE=1` and read `NB_METAL_DAMAGE` on exit. [Measured costs](#metal-repaint-costs) vary between typing and scrolling |
| [Windows x64 D3D11](docs/phase7.md#715-windows-d3d11-局部重绘) | Full | Set `NATIVEBIT_D3D11_DAMAGE=1` and read `NB_D3D11_DAMAGE` on exit. [Compare WARP pixels and check DXGI on hardware](docs/windows-acceptance.md#局部重绘对照) |

Desktop counters measure the area drawn, excluding copies to the display buffer. Measure frame time on the target device before enabling partial repaint by default.

### Metal repaint costs

On an M5 Max at `1454ec5`, 5K text entry took 0.639 ms of GPU time per frame with default rendering and 0.152 ms with partial repaint. A scrolling list took 0.164 and 0.192 ms respectively. These are medians of five run medians from the offscreen W5 and W2 workloads. They include the full texture copy when the backing is used. [Reproduce the measurements](docs/phase7.md#714-macos-metal-局部重绘) with the workbench and the [4K grid benchmark](bench/metal_damage.m).

### Log viewer resource checks

These measurements come from [Phase 5.3](docs/phase5-spec.md#53-资源与性能验收). The 7.4 verification covers the benchmark build and recording tests.

- **macOS** · These figures are from the Elm app; the Signal soak is pending. During a 30-minute scroll run on a 60 Hz display, each of the 25 post-warm-up samples had 203 live nodes, 113 text shapes and two atlas pages. A separate 100-window run ended each cycle with zero live window contexts and zero in-flight submissions.
- **Web** · On the Signal app, Chromium and WebKit each recorded zero animation frame callbacks, zero accepted frames and zero submit attempts during 10 seconds of idle time, as the Elm app did. The Scene holds 165 live nodes at 1060 × 720 and 145 at 390 × 600, against 163 and 142 before the switch. In the remount probe, each dispose released observers, shapes, icons, Scene nodes, mirror and IME resources, the debug handle and pending frames, but two tracked listeners remained after the first dispose in both browsers. The Elm app at `463bc0f` left the same two, so the 100-cycle run stops there. GPU and Wasm heap reclamation were not measured.

See [macOS commands and sampling details](docs/phase5-spec.md#53-资源与性能验收), the [browser benchmark](bench/web/README.md) and the [Windows W1 workbench test](docs/windows-acceptance.md#同机基准).

### Desktop comparison

These are [Phase 3 measurements](docs/phase3-benchmark-report.md) from 2026-12-11 on an Apple M5 Max with 128 GiB RAM, macOS 27.0.1, AC power, a warm file cache and Metal validation disabled. CPU and memory figures cover the process tree. NativeBit opened on a 60 Hz display and Electron on a 120 Hz display.

| Workload | NativeBit | Electron 35.0.0 |
|---|---:|---:|
| Stripped workbench executable / Electron.app | 2.66 MiB | 243.59 MiB |
| W0 · Startup p50, 10 launches | 228.7 ms | 396.7 ms |
| W1 · Idle CPU over 10 s | 0.0606% | 5.1501% |
| W1 · Idle RSS | 110.6 MiB | 450.5 MiB |
| W2 · 100k-row scroll, total CPU over 240 frames | 688 ms | 1,170 ms |
| W3 · Stream and typing, total CPU over 120 frames | 353 ms | 916 ms |
| W5 · 5K typing, total CPU over 60 frames | 213 ms | 717 ms |
| W7 · Three windows, physical footprint | 382.7 MiB | 764.0 MiB |

For W0, NativeBit used Metal presentation timestamps and Electron signaled after two animation frame callbacks. Those endpoints differ. See the [benchmark harness](bench/electron-baseline/README.md) for reproduction and the separate Windows protocol.

### Engine CPU cost

The first three cases of the [128-row benchmark](engine/frame_bench_test.mbt) measure reconciliation and packet encoding in isolation. Each entry is the median of five run means on the same M5 Max, alternating the two builds. These timings exclude view construction, layout, host submission and GPU work.

| Operation | Before (`d166935`) | After (`1fd6a37`) |
|---|---:|---:|
| Reconcile unchanged keys | 24.74 µs | 14.88 µs |
| Shift the visible range by one row | 25.34 µs | 17.85 µs |
| Encode 128 visible rectangles | 9.22 µs | 6.79 µs |

```sh
moon bench --target native --release engine/frame_bench_test.mbt
```

The fourth case includes both reconciliation and layout. It alternates two prebuilt trees of 128 keyed rows, each with an empty child, shifting the key range by one. On an M5 Max with MoonBit 0.1.20261207, the median of five native Release run means was 39.28 µs at `c6e9224` and 24.99 µs at `00df894` with the same benchmark file. This synthetic case excludes text shaping, drawing and presentation.

### Web size budgets

The two Web builds serve different purposes. The [preview](examples/web_preview/) tracks dead code elimination. The [workbench](examples/web_workbench/) includes the browser host, text input and accessibility.

| Release build on `main` (`fbd2b1c`) | Measured | CI limit |
|---|---:|---:|
| Preview Wasm, uncompressed | 95,596 B | 98,200 B |
| Preview defined functions / imports | 478 / 0 | 484 / 0 |
| Workbench Wasm, JS and HTML | 566,523 B | 600,000 B |
| Workbench assets, gzip | 198,542 B | 225,000 B |

The preview limit is a working budget under the unchanged `102,400 B` (100 KiB) and zero-import red lines; [`bench/run_bench.py`](bench/run_bench.py) records the measured section breakdown behind each change to it. The workbench download budget is a hard limit and has not moved. The workbench total includes its Wasm, production JavaScript and HTML. Each file is compressed separately at gzip level 9. The [four templates and RequestLab](docs/phase7.md#74-本地验证记录) are measured separately. The workbench limits apply only to the workbench.

## Package Layout

The root, `cmd/main`, `engine`, `element`, `headless`, `signal`, `base`, `http`, `dock`, `workspace`, `filetree`, `streams`, `editor`, `terminal`, `examples/workbench_app`, `examples/gallery_app`, `examples/logviewer_app` and `examples/explorer_app` target `wasm`, `wasm-gc`, `js` and `native`.

| Directory | Responsibility |
|---|---|
| [Root](nativebit.mbt) | Color, rectangles and math primitives |
| [engine](engine/) | Retained scene, layout, virtual lists, text editing, focus, animation, NBFP drawing packets and NBEX extensions |
| [element](element/) | Declarative elements, application runtime, host commands, replaceable task handles, accessibility snapshots, inspection and script replay |
| [headless](headless/) | Controlled activation, roving focus and accessibility roles for custom skins |
| [signal](signal/) | Fine-grained signals, memos, scopes, order-preserving control flow, virtual list binding and the frame driver that writes straight into the retained scene |
| [base](base/) | Layout helpers, buttons, checkboxes, radio groups, switches, tabs, select controls, searchable comboboxes, popovers, dialogs, tooltips, toasts, text inputs, menus, command palette, lists, grid, tree, data grid, split pane, slider, progress, images, inspector, themes and code documents |
| [http](http/) | Portable request validation, JSON diagnostics, formatting and response types |
| [dock](dock/) and [workspace](workspace/) | Split panes, tab groups, layout validation and workspace snapshots |
| [filetree](filetree/) | Directory expansion, selection and visible rows |
| [editor](editor/) | Source editing, syntax colors, literal search and match selection |
| [streams](streams/) | Ordered delivery, cancellation, backpressure and incremental UTF-8 decoding |
| [terminal](terminal/) | Terminal screen, scrollback, escape sequences and key encoding |
| [macOS files](platform/macos/files/), [workspace store](platform/macos/workspace_store/) and [PTY](platform/macos/pty/) | Directory watches, project scans, file saves, recovery, layout persistence and local shell sessions |
| [examples/studio](examples/studio/) | macOS integration of project search, open buffers, close confirmation and recovery |
| [macOS HTTP](platform/macos/http_client/) and [Web HTTP](platform/web/http_client.mjs) | Per-window libcurl client and opt-in Fetch adapter |
| [examples/gallery_app](examples/gallery_app/) | Editable gallery application shared by the desktop and Web templates |
| [examples/logviewer_app](examples/logviewer_app/) | Virtual log list with search, batch append and acknowledged copy commands |
| [examples/explorer_app](examples/explorer_app/) | Local file navigation, virtualized rows, cross-file search, sorting and settings |
| [examples/workbench_app](examples/workbench_app/) | Shared state, messages, view and update logic |
| [templates](templates/) | Shared macOS, Windows and Web entry templates with application-specific overrides |
| [platform/common](platform/common/) | Wire format and shared host ABI headers |
| [platform/apple/native](platform/apple/native/) | Shared Metal renderer, CoreText, glyph atlases and GPU submission control |
| [platform/macos](platform/macos/), [platform/windows](platform/windows/), [platform/web](platform/web/) | Window, input, text, graphics and accessibility integrations |
| [scripts](scripts/) | Project CLI, SDK verification, build and acceptance tools |
| [bench](bench/) | Deterministic CI checks, hardware comparisons and browser tests |

## Commands

Use package filters for local tests. Both desktop hosts target `native`, so an unfiltered test run on macOS also tries to link Windows SDK libraries.

### Pre-Merge Check

Before merging, run `scripts/pre_merge_check.sh`. It runs `moon fmt` on the selected packages (`--pkg <dir>`, default: the portable packages) and fails if any file under them changed, `.mbt` or `moon.pkg`, or if a formatter input differs from the git index (stage the formatted files). It prints any `moon info` change, compiles with `moon check --deny-warn` for `--target` (default `all`), and runs each `--test` command with `bash -eo pipefail -c`. Sibling checkouts named in `moon.work` are compared before and after, so the check fails rather than writing them. It runs under `/bin/bash` 3.2:

```sh
bash scripts/pre_merge_check.sh --test "python3 -B scripts/test_dev_nativebit.py -v"
```

### Pure MoonBit Packages

[GitHub Actions](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) runs the portable suite on Linux, macOS and Windows, plus desktop host and Web checks. The optional Woodpecker configuration in `.woodpecker.yaml` covers Linux, the wire ABI and Web preview budgets.

In local tests of [Phase 9.3](https://github.com/z23cc/nativebit/actions/runs/49465397765), Wasm, Wasm-GC and JS each passed all 590 portable tests in both Debug and Release. Native passed 573. Its runner reports 17 panic tests as unsupported, including three for [element construction](element/element_test.mbt), two for [v3 encoding](element/p51b3_nbax_v3_packet_test.mbt) and twelve for [v4 encoding](element/p51b4_nbax_v4_packet_test.mbt).

```sh
moon check --deny-warn --target all README.mbt.md nativebit.mbt cmd/main engine element headless signal base http dock workspace filetree streams editor terminal examples/workbench_app examples/gallery_app examples/logviewer_app examples/explorer_app
moon test --target all --deny-warn -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/headless -p z23cc/nativebit/signal -p z23cc/nativebit/base -p z23cc/nativebit/http -p z23cc/nativebit/dock -p z23cc/nativebit/workspace -p z23cc/nativebit/filetree -p z23cc/nativebit/streams -p z23cc/nativebit/editor -p z23cc/nativebit/terminal -p z23cc/nativebit/examples/workbench_app -p z23cc/nativebit/examples/gallery_app -p z23cc/nativebit/examples/logviewer_app -p z23cc/nativebit/examples/explorer_app
moon test --target all --release --deny-warn -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/headless -p z23cc/nativebit/signal -p z23cc/nativebit/base -p z23cc/nativebit/http -p z23cc/nativebit/dock -p z23cc/nativebit/workspace -p z23cc/nativebit/filetree -p z23cc/nativebit/streams -p z23cc/nativebit/editor -p z23cc/nativebit/terminal -p z23cc/nativebit/examples/workbench_app -p z23cc/nativebit/examples/gallery_app -p z23cc/nativebit/examples/logviewer_app -p z23cc/nativebit/examples/explorer_app
python3 scripts/check_core_semantic_purity.py
python3 scripts/check_wire_abi_parity.py
python3 scripts/test_nativebit.py -v
python3 scripts/test_explorer.py -v
python3 -B scripts/test_dev_nativebit.py -v
python3 -B scripts/test_package_app.py -v
```

### Local Source SDK

Build a ZIP from a source checkout. The [packager](scripts/package_sdk.py) writes the archive under `_build/dist/`. The manifest `nativebit-sdk.json` lists the module, version, targets and file hashes. Verify the ZIP against a trusted digest before running scripts from it. Manifest checks alone cannot authenticate a publisher.

```sh
python3 -B scripts/package_sdk.py
python3 -B scripts/package_sdk.py --verify _build/dist/nativebit-sdk-0.1.0.zip
python3 -B scripts/test_package_sdk.py -v
python3 -B scripts/test_sdk_cli.py -v
```

Extract into an empty directory and keep the project and output outside the SDK. From the extraction root, run [Quick Start](#quick-start) or use an existing format 1 project. Test the intended targets before recording the SDK. The following example assumes the verified Counter project is a sibling of the SDK.

```sh
python3 -B scripts/nativebit.py pin "../Counter Example"
python3 -B scripts/nativebit.py doctor "../Counter Example" --target web --locked
python3 -B scripts/nativebit.py check "../Counter Example" --locked
python3 -B scripts/nativebit.py package "../Counter Example" --target web --out-dir "../Counter-site" --locked
```

- Commit `nativebit.lock` with the application and retain the matching ZIP and toolchain versions. Only `pin` writes the lock. It records a SHA-256 digest of the canonical manifest. Even documentation changes inside the ZIP can change it.
- `doctor` checks project files, the SDK and tool paths without compiling. Use `doctor PROJECT --sdk DIR --locked` to compare a different extraction without running its scripts. Only `doctor` and `pin` accept `--sdk`.
- `doctor`, `check`, `run`, `probe`, `dev` and `package` accept `--locked`. A missing or mismatched lock stops a strict build before compilation. Ordinary development allows an unpinned project or a different intact snapshot with a warning on mismatch. Restore damaged SDK files from a fresh extraction.
- A checkout without a manifest supports ordinary development. Use a packaged SDK for `pin` and `--locked`. Earlier CLIs ignore the lock file. See [upgrade and recovery](docs/phase7.md#比较旧版与升级).

On macOS with `sandbox-exec`, the read-only SDK rebuild test blocks network access for the consumer commands. The SDK is a local development build. Registry installation and signing remain unverified.

### Browser Preview

From the source checkout, run the same [Web preview checks](scripts/check_web_preview.py) as Ubuntu CI. This builds a stripped Wasm-GC module, enforces the [size and import limits](#web-size-budgets) and exercises interactions in Node.js. The full [Web workbench](#web-workbench) has separate browser tests.

```sh
python3 -B scripts/nativebit.py release-check
```

### macOS

```sh
./scripts/build_macos_host.sh --run-tests
moon test --target native --deny-warn platform/macos
moon test --target native --deny-warn platform/macos/files editor examples/studio
python3 -B scripts/test_studio.py -v
python3 scripts/check_apple_shared_purity.py --build-iossim
python3 -m unittest -v bench.test_mac_logviewer bench.test_run_bench
MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/platform/macos/metal_tests -p z23cc/nativebit/examples/peers -p z23cc/nativebit/examples/workbench
moon build --target native --release --strip examples/workbench
python3 bench/run_bench.py --mode ci --skip-wasm
./scripts/package_macos_app.sh --verify-reproducible
```

### Windows x64

Run in the developer shell. The package step tests the host, builds the ZIP under `_build/dist/` and runs a smoke test after extraction. Follow the [desktop acceptance guide](docs/windows-acceptance.md) for interactive checks.

```powershell
python scripts/build_win_warp_probe.py --compiler cl
python scripts/test_windows_acceptance.py
python -B scripts/test_windows_templates_unit.py -v
python -B scripts/test_windows_templates.py
python scripts/build_windows_host.py --package
```

### Web Workbench

Use Node.js 24 and Chrome or Chromium on PATH, or set `CHROME_PATH`. The pinned Playwright dependencies are only needed for cross-browser tests on macOS.

```sh
python3 scripts/build_web_workbench.py
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
PLAYWRIGHT_SKIP_BROWSER_GC=1 bench/web/node_modules/.bin/playwright install chromium webkit
python3 scripts/build_web_workbench.py --cross-browser
NATIVEBIT_TEST_WEB=1 python3 scripts/test_nativebit.py NativeBitTests.test_web_counter NativeBitTests.test_web_gallery NativeBitTests.test_web_logviewer NativeBitTests.test_web_nbax NativeBitTests.test_web_nbax_v4 -v
node platform/web/js/test_explorer_files.mjs
NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_explorer.py -v
```

For the [fixed scroll benchmark](docs/phase4-spec.md#canvas2d-固定滚动基准), run `python3 scripts/build_web_workbench.py --bench` with hardware-accelerated Chromium in the foreground. For the separate [batch and font probe](docs/probes/p40c-web-probe-report.md), run `python3 scripts/run_web_probe.py`.

### iOS and Android Probes

On macOS with Xcode and an iOS Simulator runtime, run the [UIKit probe](docs/probes/p40c-ios-probe-report.md). The command fails if Simulator is unavailable. For a build-only check, replace both flags with `--build-only`.

```sh
python3 scripts/test_check_ios_admission.py
python3 scripts/test_device_evidence.py
python3 scripts/build_ios_probe.py --run-sim --require-sim
```

For Android on macOS or Linux, set `JAVA_HOME` to JDK 21 and `ANDROID_HOME` to the SDK with platform 35, Build Tools 35.0.0 and [NDK 27.2.12479018](platform/android_spike/runtime_patch.json) installed. The [Vulkan window](docs/probes/p45-android-vulkan-spike-report.md) and [system text](docs/probes/p45-android-text-route-report.md) probes produce separate debug APKs.

```sh
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/27.2.12479018"
python3 scripts/build_android_spike.py --build-only
python3 scripts/build_android_text_spike.py --build-only
python3 scripts/test_android_lifecycle.py
python3 scripts/test_build_android_text_spike.py
```

On a dedicated, unlocked emulator or test device without the debug probes installed, run the two APKs separately. Add `--serial` with the adb serial if multiple devices are connected.

```sh
python3 scripts/build_android_spike.py --run-emu --lifecycle 100
python3 scripts/build_android_text_spike.py --run-emu
```

For hardware validation, follow the [10-cycle Adreno and Mali procedure](docs/probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证) with `--require-physical-gpu` and the [signed iOS device procedure](docs/probes/p40c-ios-probe-report.md#74-真机复测入口) on a 120 Hz device.

## Documentation

Start with the [documentation index](docs/README.md) for task-based navigation, [Windows acceptance](docs/windows-acceptance.md) for hardware checks or [browser tests](bench/web/README.md) for replay instructions.

- [Phase 9 · Project search, file saves and recovery](docs/phase9.md) · [Document API](docs/files.md#source-documents)
- [Phase 8 · Editor, terminal and desktop integration](docs/phase8.md) · [Studio walkthrough](docs/studio.md)
- [Phase 7 · Tasks, HTTP, themes, code text, SDK snapshots and UI testing](docs/phase7.md) · [Build and test results](docs/phase7.md#74-本地验证记录)
- [Explorer and controls](docs/phase6.md) · [Restart on save](docs/dev-restart.md) · [Application packaging](docs/package-app.md) · [Device evidence](docs/device-evidence.md)
- [Phase 5 · Standalone SDK, components, application and platform gates](docs/phase5-spec.md)
- [Architecture and roadmap](docs/architecture.md) · [Phase 4 platform requirements and verification](docs/phase4-spec.md) · [Web ABI](platform/web/WEB_ABI.md)
- [Phase 1 · Layout and NBFP v1](docs/phase1-spec.md)
- Phase 2 · [Input and workbench](docs/phase2-spec.md) · [Components and verification](docs/phase2-batch2-spec.md) · [Springs](docs/phase2-p210-spring-spec.md) · [NBEX and inspector](docs/phase2-p211-inspector-spec.md)
- Phase 3 · [Desktop features](docs/phase3-spec.md) · [Hardware measurements](docs/phase3-benchmark-report.md) · [Optimization decisions](docs/phase3-gate-decisions.md)
