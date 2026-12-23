# NativeBit (`z23cc/nativebit`)

NativeBit is a self-drawn UI framework for MoonBit. Write one view for macOS, Windows x64 and the Web. Signal binds widget properties to application state and updates a retained scene. Each host draws the scene and publishes an accessibility tree for each accepted frame.

Try the [shared workbench](#run-the-shared-workbench) to scroll 100,000 rows, edit text and run commands from the keyboard. The desktop hosts draw with Metal or D3D11 and run without a bundled browser. iOS and Android are experimental [platform probes](#ios-and-android-probes).

[Quick start](#quick-start) · [Signal and TSX](#signal-and-tsx) · [Studio](#nativebit-studio) · [Gallery](#component-gallery) · [Inspector](#inspect-a-frame) · [Platforms](#implementation-status) · [Benchmarks](#benchmarks) · [Build and test](#commands) · [中文文档](docs/README.md)

**[Source SDK 0.2.0-rc.1](#local-source-sdk)** is available for local evaluation from a source checkout or an extracted SDK. The **0.2.0 Developer Preview** still needs [device and accessibility checks](#implementation-status).

**[Migrating from Elm](docs/README.md#升级到-signal)** · Replace the platform entries and port the view to Signal. Pin the exact SDK snapshot so the app and its host use the same interfaces.

## What to try

| Goal | Start here |
|---|---|
| Build a desktop or Web app | [Run Counter](#quick-start) and see how the [Signal bindings](#quick-example) fit together |
| Build a code editor | [Run Studio](#nativebit-studio) or embed the [editor](docs/editor.md) and [project scanner](docs/files.md#project-scans) in your own app |
| Style a panel | [Scope a theme](docs/phase7.md#局部主题与密度) with `Ui::with_theme` or use `Metrics::touch()` for larger controls |
| Browse large datasets | Explore the [virtual tree](docs/headless.md#文件树) and [data grid](docs/headless.md#虚拟表格) in [Explorer](#file-and-log-explorer), or scroll the [log viewer](#standalone-log-viewer) |
| Share document state | [Tie models and tasks to a window](docs/studio.md#window-and-document-lifetimes) and release editor buffers when their last view unmounts |
| Add commands and panels | [Register a window extension](#window-extensions) to share actions between shortcuts and the command palette |
| Manage tabs and requests | [RequestLab](https://github.com/z23cc/RequestLab) demonstrates [concurrent requests](docs/phase7.md#79-并发任务组) on macOS and Web with its pinned 0.1.0 SDK |
| Coordinate macOS and Windows peers | Run two counters on [macOS](docs/phase7.md#716-macos-多窗口) or [Windows](docs/phase7.md#717-windows-多窗口) with independent state and [send a message to the other window](apps/peers_app/app.mbt) |
| Inspect a frame | [Trace a click](#inspect-a-frame) in the macOS workbench and compare the component's layout with its position on screen |
| Check an interaction | [Capture screenshots and replay UI tests](docs/ui-testing.md) in Chromium and WebKit, or capture a native macOS first frame |
| Bind a form to a Webbit operation | Try the [Issues client](https://github.com/z23cc/op_binding/tree/main/examples/web_preview) with a local HTTP server |
| Compare Signal and TSX | Run the [same workloads](#signal-and-tsx-benchmarks) and inspect frame output and timing separately |

## Quick Start

For a standalone app, [install the source SDK offline](#local-source-sdk) and run the commands from its root. If you work from a fresh checkout, run `moon update` at the repository root first. Both workflows use MoonBit (tested with `0.1.20261207`). Keep the project outside the SDK.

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

For [automatic reload on save](docs/dev-restart.md), run `python3 scripts/nativebit.py dev "../Counter Example" --target web`. The URL stays the same across edits. If a build fails, the browser shows diagnostics over the last successful build, or on a recovery page if the first build failed. Save a fix to reload the app.

Builds use the SDK containing the CLI. The CLI creates a temporary workspace under the project's `_build/` and leaves existing `moon.work` files alone. If your counter predates `nativebit.json` or lacks a platform entry, create a fresh project with `new` and copy your `app/` sources into it. Keep the new platform entries.

## Signal and TSX

**MoonBit apps** use [Signal](packages/nativebit/signal/) directly. Start with the [Counter view](templates/counter/app/counter.mbt.in) or use [widgets](packages/nativebit/widgets/) for editable fields, menus and lists. A scope owns the bindings. Reading a signal with `get()` inside a binding subscribes it to updates.

**TypeScript apps** can use the optional [Run-Once TSX compiler](tools/nb-tsx/README.md). It compiles a screen into a bundle for the [runtime ABI](packages/nativebit/runtime_abi/). The macOS TSX host uses [QuickJS-NG](packages/runtime/quickjs/). The [Web TSX example](examples/web_tsx_smoke/README.md) loads the bundle alongside a Wasm-GC module. The MoonBit templates run without QuickJS or Bun.

**Connecting a service** is optional. [Webbit](https://github.com/z23cc/webbit) defines operations and serves them over HTTP or MCP. For a MoonBit client, [op_binding](https://github.com/z23cc/op_binding) turns an `OpSpec` into a Signal form and tracks drafts, conflicts and retries. For TSX, export Contract IR and generate the TypeScript types with [webbit-tsgen](https://github.com/z23cc/webbit/tree/main/tools/webbit-tsgen).

## NativeBit Studio

[Studio](apps/studio/) is a macOS example that combines a watched file tree, a code editor, a local shell and dockable panels. Its [search controller](apps/studio/search.mbt) searches open drafts first, then scans the project in the background. It checks each disk result again before opening it.

Studio puts buffer navigation next to the window title and groups editing, file and project actions in the [AppKit toolbar](docs/studio.md#native-macos-toolbar). Press **⇧⌘P** for [window commands](docs/studio.md#window-commands), including **Show Activity**. Press **⌘F** for Find and Replace or **⇧⌘F** to search the project. On macOS 26 and later, apps linked against the macOS 26 SDK or newer get the system Liquid Glass toolbar. Code, file lists, search results and terminal output keep opaque backgrounds.

In a MoonBit file, press **⌘D** repeatedly to edit matching selections together. **Ctrl+Space** offers completions, **F8** visits delimiter errors and **⇧⌘O** opens the [folded source navigator](docs/editor.md#studio-editing-tools). Press **Return** to jump back to the selected line. Enable [moon-lsp in Studio](docs/studio.md#moonbit-language-service) for project completions and type diagnostics on unsaved edits. Use **F12** to jump to a definition, **Ctrl+-** to return and **Shift+F12** to see a signature. Press **⌘T** to search project symbols by name. In a saved file, **Ctrl+F12** lists [project references](docs/studio.md#navigate-a-moonbit-project) and **F2** opens a [cross-file rename preview](docs/studio.md#rename-a-symbol). Press **⇧⌘M** for [project problems](docs/studio.md#project-problems-and-quick-fixes), **Return** to jump and **Ctrl+.** to preview a suggested fix.

To [check open drafts together](docs/studio.md#check-open-drafts-together), set `NATIVEBIT_STUDIO_LSP_DRAFTS=1` with a trusted `NATIVEBIT_STUDIO_LSP`. After a rename, you can check callers and jump to an unsaved definition before saving any file. By default only the active draft goes to the server. Reference search still uses the disk index.

![NativeBit Studio with a native macOS toolbar above the file browser, editor and terminal](docs/studio-toolbar.png)

[Project search with highlighted matches](docs/studio-search.png) · [Studio command palette](docs/studio-commands.png)

### Try it on a copy

Run these commands from the repository root on macOS with MoonBit and Xcode installed. They create a temporary project and keep layout and draft data outside it. **Draft recovery stores plain text.** The local shell runs with your permissions in the launch directory.

```sh
bash scripts/build_macos_host.sh
state_dir="$(mktemp -d)"
project="$state_dir/project"
mkdir "$project"
cp apps/studio/main.mbt "$project/demo.mbt"
cp apps/studio/state.mbt apps/studio/view.mbt "$project/"
NATIVEBIT_STUDIO_ROOT="$project" \
NATIVEBIT_STUDIO_LAYOUT="$state_dir/layout.json" \
NATIVEBIT_STUDIO_DRAFTS="$state_dir/drafts" \
  moon run --target native apps/studio
```

1. Open `demo.mbt` and add `// unique draft` on a new line. Leave it unsaved and switch to `view.mbt`.
2. Press **⇧⌘F**, search for `unique draft` and press **Return**. Studio selects the text in the original draft. Press **⇧⌘F** again and replace the query with `Studio` to see matches across files. Use **↑** and **↓** to choose a result or **Esc** to cancel.
3. Press **⌘S** in the editor to save. If another program changed the file, Studio keeps your draft and [reports a conflict](docs/studio.md#save-and-resolve-a-conflict). Use **⌘P** to find an open file by name and **⌘W** to close it.
4. Drag the **Activity** tab to another group, then switch to the editor. Press **⇧⌘P**, type `Show Activity` and press **Return**. Studio selects the tab in its new group.

[Project search](docs/studio.md#search-project-text) matches case-sensitive, single-line text and shows up to 200 results. The scanner reads regular UTF-8 files up to 128 KiB each. See [scan limits and exclusions](docs/files.md#project-scans) and [draft recovery](docs/studio.md#recover-drafts).

### Window extensions

[Studio](apps/studio/extensions.mbt) registers its project, editor and console with one `ExtensionHost[Msg]` per window. Each extension contributes typed commands and dockable panels. Extensions compile with the app and run in its process, so use trusted code only.

1. Follow the [registration example](docs/actions.md#按窗口注册扩展) to define commands, shortcuts and panels. A duplicate extension name, command ID, shortcut or panel ID within the host rejects the entire installation.
2. Call `bind_dock` after installing the initial extensions. Keep panel IDs stable so later changes preserve user moves and split ratios. See [workspace persistence](docs/workspace.md) for saving layouts.
3. Use `uninstall` to release the extension's scope. A shortcut callback captured before uninstall cannot invoke a replacement with the same command ID.

## Desktop examples

These examples use the same macOS host archive as Studio. The [shared workbench](#run-the-shared-workbench) also runs on Windows x64 and Web.

| Example | What to try |
|---|---|
| [Terminal and PTY](examples/terminal_demo/) | [Run a shell with ANSI colors and scrollback](docs/terminal.md) |

### Run the shared workbench

These commands build the repository's workbench directly. They do not use the project generated above.

**Web** · With Node.js 24 and `moon-wasm-opt` on PATH, run the following commands and open the printed localhost URL in Chrome. Stop the server with Ctrl+C.

```sh
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
python3 scripts/build_web_workbench.py --serve
```

**macOS** · With Xcode installed, build the Apple host library before linking the workbench.

```sh
./scripts/build_macos_host.sh
moon run --target native --release apps/workbench
```

**Windows x64** · [Download and run the MSVC test kit](docs/windows-acceptance.md) on a Windows PC, or build it from an x64 Visual Studio developer shell with the Windows SDK installed.

```powershell
python scripts/build_windows_host.py --package
```

Resize the [workbench](apps/workbench_app/view.mbt) below 640 points to stack the list and editor. The editor keeps focus and any active IME composition as the panes move. The buttons follow the system's reduced motion setting. See [responsive layout and transitions](docs/headless.md#响应式布局与动效) for `Ui::responsive_stack` and `Ui::transition`.

### Inspect a frame

1. In the macOS workbench, press **Option+Command+I** to open the [Inspector](docs/ui-testing.md#工作台-inspector). Click a control in the workbench, then select the event in **Trace**.
2. The Inspector pauses on the last accepted frame at dispatch. If the target is available, **Box & Props** opens. Click the [geometry preview](docs/inspector-geometry.png) to compare layout, presented bounds and clipping.
3. Use **Previous** and **Next** to compare frames. Check **Perf & Audit** for active springs and layout issues. Press **Live** to follow new frames. The workbench keeps running while you inspect history.

The Inspector retains up to eight accepted frames and 128 input events. If a frame has expired, repeat the action. Events omit typed text, key codes and clipboard contents. Frame snapshots can include text previews.

For scripted checks, the [Signal replay protocol](docs/ui-testing.md#signal-回放查询) supports `query inspector` and `query pick X Y`. Send `trace on` before the interaction, then `query trace` to read up to 64 events.

## Component Gallery

Generate a standalone copy of the [gallery](apps/gallery_app/gallery.mbt) in a new directory. Edit `app/gallery.mbt` to change the view or update logic. The desktop and Web entry points share that file. The headless `probe` command is specific to the counter.

```sh
python3 scripts/nativebit.py new "../Gallery" --template gallery
python3 scripts/nativebit.py check "../Gallery"
# Desktop on macOS or Windows x64
python3 scripts/nativebit.py run "../Gallery"
# Web
python3 scripts/nativebit.py run "../Gallery" --target web
```

- Press Tab to move focus. Activate **Add one** with Space or Enter. **Reset** becomes available when the count is positive.
- Edit **Display name** and press Enter. Try submitting only spaces. The [required field](docs/headless.md#表单验证) shows an error and **Last submitted** keeps the previous valid value.
- Open **Sort**, use the arrow keys to skip the disabled item, then press Enter or Escape. Pick a color in the virtual list and switch themes. The selection follows the color when the order changes. Use **Sort → Disable list** to try navigating past a disabled list.
- Tab to **Basics**, then use the Left and Right arrow keys to switch sections. **History** is disabled. Home and End select the first and last available tabs.
- In **Choices**, press Space to toggle **Email alerts**. Tab enters the **Delivery** segmented control once. Left and Right move the selection between **Daily** and **Instant**, skipping **Hourly**. Turn **Enable alerts** off and back on to see the previous choices restored.
- In **Schedule**, open **Time zone** with Space or Enter. Press Down to move from London to Tokyo, skipping Paris. Page Up and Page Down move by one page while the list is open. The preview keeps London until you confirm with Enter or Space. Escape, Tab and clicking outside cancel the change.
- In **Schedule**, open [**Date**](docs/headless.md#日期选择). Move by day or week with the arrow keys, or by month with Page Up and Page Down. Enter commits the date and Escape cancels.
- In **Layers**, hover over or focus **Review changes** to see its tooltip. Press Escape to hide the tip, then open the dialog. Tab and Shift+Tab cycle between **Cancel** and **Save**. Escape returns focus to **Review changes**. Save shows a status message. Try **Show toast** twice, then **Dismiss toast**. In a wide window, open **Preview message**. Press Escape to return to the trigger or choose **Sync complete** to announce it.

Use `Ui::segmented_control` for a few short choices, `Ui::radio_group` for longer labels and `Ui::select` for a fixed list. For [searchable choices](docs/headless.md#搜索和选择), `Ui::combo_box` opens a search field in a popup. To anchor custom content to a control, use [`Ui::popover`](docs/headless.md#弹层与菜单). Both popups require a layered root. The [interaction guide](docs/actions.md) shows how to share shortcut labels and handlers across a window, its menus and its command palette.

All four templates use the Signal entry points and publish NBAX v6. Pair the Web build with the JavaScript host from the same SDK.

## Standalone log viewer

Generate a [read-only log viewer](apps/logviewer_app/logviewer.mbt) with 100,000 deterministic sample lines. It uses no external log files or services.

```sh
python3 scripts/nativebit.py new "../Log viewer" --template logviewer
python3 scripts/nativebit.py check "../Log viewer"
# macOS or Windows x64
python3 scripts/nativebit.py run "../Log viewer"
# Web
python3 scripts/nativebit.py run "../Log viewer" --target web
```

Search for `超时` and press Enter after committing the composition. The first match is line 100. **Next** moves to line 200 and **Clear** returns to that line in the full list. **Append 100** adds another batch of sample lines. Search for `#37` followed by a space to try **Copy line** on a long record. The app waits for the host to acknowledge the full text before showing **Copied**.

The app is pure Signal: it queues copy, cancel and append through its own [`FrameWork`](packages/nativebit/signal_work/command.mbt), and the generated entries run it with `run_signal` on the desktop and `SignalWebEntry` on the Web. The Web entry forwards asynchronous copy results to the session that started them. See the [Web ABI](platform/web/WEB_ABI.md) for the copy callback and the [log viewer measurements](#log-viewer-resource-checks) for resource use.

## File and log explorer

Start [Explorer](apps/explorer_app/) with 100,000 sample lines or open your own UTF-8 text files. On macOS, Windows and the Web, select **Open files** or drop files onto the window. On desktop, you can also press ⌘O on macOS or Ctrl+O on Windows, or pass `--open` at startup. A batch can contain up to eight files, 8 MiB in total and 120,000 lines per file.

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

Drag the right edge of **Line** or **File** to resize it. With the handle focused, use Left or Right for 8 pt steps and Home to reset. Right-click a row or press Shift+F10 on the focused list for **Copy line**, **Settings** and **Reset column widths**.

Select **File**, **Line** or **Text** to sort the table. Select the same column again to reverse the order. [Large sorts run across frames](docs/phase6.md#64-排序和导入也可取消). You can select and copy rows while sorting. **Cancel sort** or Esc keeps the previous order. When the sort finishes, Explorer scrolls to the row you last selected.

The [desktop app](docs/phase6.md#66-桌面文件选择与偏好) keeps up to four successfully opened files in **Recent** for this window. Reopening a file reads its current contents. **Clear recent** forgets the list. Explorer saves only the theme, text size and sidebar width on normal close.

Right-click a row to copy the complete line. Use F2, F3 and F4 to switch between File, Matches and Settings. Drag the sidebar divider or change text size in Settings. Narrow windows offer **Next file** in place of the sidebar.

The Web app reads and decodes files locally in a [module worker](docs/phase6.md#65-后台读取文件). If the worker cannot start, Explorer falls back to FileReader. On both platforms Explorer splits large files across frames and replaces the table only after the whole batch succeeds. **Cancel import** keeps the previous documents. On the desktop you can also press Esc while a file is being read. Only the theme and sidebar width are saved in browser storage. See [Explorer and the new controls](docs/phase6.md) for keyboard behavior and current limits.

Use [restart on save](docs/dev-restart.md) during development. On Web, open the printed URL once. A failed build shows [diagnostics in the browser](docs/dev-restart.md#recover-from-a-build-error) and keeps the last working version available. Save a fix to reload the page at the same address. Stop the watcher with Ctrl+C before [packaging](docs/package-app.md) into a new directory.

```sh
python3 scripts/nativebit.py dev "../Explorer" --target web
python3 scripts/nativebit.py package "../Explorer" --target web --out-dir "../Explorer-site"
```

## Implementation Status

**Ready to try** · The source SDK includes four standalone templates. Start with [Counter](#quick-start) for a minimal app, [Gallery](#component-gallery) for controls and accessibility, [Logviewer](#standalone-log-viewer) for a large virtual list or [Explorer](#file-and-log-explorer) for local files.

**Before 0.2.0** · The [developer preview checklist](docs/phase5-spec.md#55-开发者预览准备) still requires an [interactive Windows desktop](docs/windows-acceptance.md), [Safari on real devices](docs/web-acceptance.md), Chinese IME candidate windows and screen reader testing. Automated copy tests use clipboard substitutes.

[RequestLab](https://github.com/z23cc/RequestLab) is a standalone HTTP client. Its [pinned sources](https://github.com/z23cc/RequestLab/tree/82ee536c3e58e7e674aeae091d189686df7e2f98) use the Elm UI packages from 0.1.0. Follow the [rebuild instructions](examples/README.md) to run it or migrate its UI and platform entries to Signal before upgrading. [Studio](#nativebit-studio) uses macOS file and PTY adapters. Its [editor and text search](docs/editor.md#literal-search) are portable. See [text styles](docs/text.md) for weights, runs, alignment and links.

[Phase 5.3](docs/phase5-spec.md#53-资源与性能验收) records resource use and performance. [Phase 5.4](docs/phase5-spec.md#54-移动端准入决定) adds mobile probes. Both mobile platforms still need physical device results. See [main CI](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain), [iOS and Web probes](https://github.com/z23cc/nativebit/actions/workflows/phase4_probes.yml) and [Android builds](https://github.com/z23cc/nativebit/actions/workflows/android_spike.yml) for results by commit.

| Platform | Verified scope | Remaining checks |
|---|---|---|
| [macOS](apps/workbench/) | The SDK supports [peer windows](apps/peers/) with AppKit, Metal and CoreText. The workbench also exercises native menus, IME and accessibility. CI runs 13 scripted scenarios. The 120 Hz probe presented 90/90 frames in one window. In [W7](docs/phase5-spec.md#53-资源与性能验收), both peers presented 72/72 frames in each of three runs on a 120 Hz screen. | W7 used fixed window placement on the 120 Hz screen. Sustained performance and moving between screens remain unverified. |
| [Windows x64](docs/windows-acceptance.md) | [Peer windows](apps/peers_win/), Win32, D3D11, DirectWrite, TSF and UI Automation. MSVC tests, 14 replays and a WARP smoke test of the extracted kit passed. | Mixed DPI, Microsoft Pinyin, Narrator, single-display DXGI counters and paired hardware benchmarks. |
| [Web](platform/web/WEB_ABI.md) | Wasm-GC and Canvas2D. Chrome tests cover EditContext and the accessibility tree. WebKit and Chromium cover fallback input, simulated composition, touch and pixels at DPR 1 and 2. | Safari on real devices, desktop and mobile Chinese IMEs, screen readers and visual checks. |
| [iOS / iPadOS](docs/probes/p40c-ios-probe-report.md) | Device and Simulator builds. UIKit rendered to Metal drawables in Simulator. The [admission checker](scripts/check_ios_admission.py) evaluates recorded composition and display callbacks. | Signed-device tests of composition while scrolling and 120 Hz callbacks, then a custom input host. |
| [Android](docs/probes/p45-android-vulkan-spike-report.md#前台绘制与后台销毁) | Local Android 14 and 16 arm64 emulators each passed 100 rotation and background recovery cycles using software Vulkan. A [separate text probe](docs/probes/p45-android-text-route-report.md) verified mixed text and color glyphs. Both APKs build for arm64-v8a and x86_64. | The window draws rectangles and clips only. Glyph upload, Adreno/Mali measurements, IME and TalkBack remain open. |

See the [Phase 4 evidence and next checks](docs/phase4-spec.md#验证记录). The portable packages also run in Linux CI. There is no native Linux window host in this repository.

## Quick Example

In the [Counter template](templates/counter/app/counter.mbt.in), the root scope owns a signal for the count. The button updates it, and the label subscribes through `bind_text`. Inside `Counter::view`, the local `line` helper creates a text node. Its binding reads `get()` on every update.

```mbt nocheck
line(4UL, "", 84.0, mint).bind_text(() => "\{self.count.get()}")
```

The action updates the same signal. To read the count once without subscribing, use `peek()`.

```mbt nocheck
///|
pub fn Counter::increment(self : Counter) -> Unit {
  self.count.update(count => count + 1)
}

///|
pub fn Counter::count(self : Counter) -> Int32 {
  self.count.peek()
}
```

See [the Gallery](apps/gallery_app/) for reusable [widgets](packages/nativebit/widgets/pkg.generated.mbti) and the [platform templates](templates/counter/) for how a host loads the app.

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

### Signal and TSX benchmarks

On macOS, follow the [native benchmark setup](bench/bench_gate/README.md), then run `python3 -B bench/run_bench.py --mode compare`. The default run interleaves three rounds of Signal and TSX for W2, W3, W5, W6 and W8. These cover list scrolling, editing, IME composition and key handling.

Open `_build/bench/compare_results.json` to check each workload. Signal supplies the reference frames. Matching draw output and passing the timing thresholds are separate results. A successful command can still report a timing failure.

#### W2 · Scrolling 100,000 rows

At [`8aaca52`](https://github.com/z23cc/nativebit/commit/8aaca52de86b17e8241294c20d96590407fa7f59), Signal and TSX matched on visible text and normalized drawing commands across 11,520 accepted frames. TSX passed both timing thresholds over 24 interleaved rounds on an Apple M5 Max running macOS 27.3.

| Median of per-round p95s | Signal | TSX | Rounds with lower TSX time |
|---|---:|---:|---:|
| Thread CPU | 0.5241 ms | 0.5176 ms | 17 of 24 |
| Elapsed | 0.5726 ms | 0.5671 ms | 15 of 24 |

To repeat the W2 check after the [native setup](bench/bench_gate/README.md), run this from the repository root and inspect `verdict` in the output file.

```sh
MACOSX_DEPLOYMENT_TARGET=14.0 python3 -B bench/run_bench.py --mode compare \
  --workloads W2 --rounds 24 --out-json _build/bench/w2.json
```

#### W2 · Earlier TSX renderer comparison

At [`d0d9b54`](https://github.com/z23cc/nativebit/commit/d0d9b54d5008682f073b5b508fdfe6bdb1ceff23), each TSX row owns its fixed template subtree. Scrolling no longer allocates a separate Signal handle and cleanup callback for every child. A separate 36-round comparison rotated the order of the two TSX versions and the Signal reference. Each value is the median of the per-round p95s, measured in milliseconds.

| W2 metric | TSX before (`9d57bcb`) | TSX after (`d0d9b54`) | Signal (`d0d9b54`) |
|---|---:|---:|---:|
| Thread CPU p95 | 0.5006 | 0.4927 | 0.5099 |
| Elapsed p95 | 0.5059 | 0.4994 | 0.5163 |

The updated TSX renderer beat the previous version in 21 of 36 rounds for each metric. The gains were small and varied with system load. These results cover W2 only.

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

- **macOS** · The Signal app passed 30 seconds each of idle and scroll checks and 100 window cycles in one process. From window 11 to 100, resident memory grew by 2.12 MiB, down from 32.41 MiB before the fix. Each close left zero live windows and zero in-flight submissions. After two stalled runs, the [30-minute Signal scroll check](docs/phase5-spec.md#53-资源与性能验收) passed on `6bf6572`. All 30 samples reported a visible window, and each minute added at least 516 accepted frames. After five minutes of warmup, RSS stayed between 91.92 and 92.31 MiB.
- **Web** · Chromium 151 and WebKit 26.5 each completed 100 remounts of the Signal app on the same canvas. Every disposal left zero tracked listeners, observers, shapes, icons, Scene nodes and pending frames. At 1060 × 720 and DPR 1, both browsers held 165 live nodes before scrolling and recorded no animation frame callbacks, accepted frames or submit attempts during 10 seconds of idle time. GPU and Wasm heap reclamation were not measured.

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

The first three cases of the [128-row benchmark](packages/nativebit/engine/frame_bench_test.mbt) measure reconciliation and packet encoding in isolation. Each entry is the median of five run means on the same M5 Max, alternating the two builds. These timings exclude view construction, layout, host submission and GPU work.

| Operation | Before (`d166935`) | After (`1fd6a37`) |
|---|---:|---:|
| Reconcile unchanged keys | 24.74 µs | 14.88 µs |
| Shift the visible range by one row | 25.34 µs | 17.85 µs |
| Encode 128 visible rectangles | 9.22 µs | 6.79 µs |

```sh
moon bench --target native --release packages/nativebit/engine/frame_bench_test.mbt
```

The fourth case includes both reconciliation and layout. It alternates two prebuilt trees of 128 keyed rows, each with an empty child, shifting the key range by one. On an M5 Max with MoonBit 0.1.20261207, the median of five native Release run means was 39.28 µs at `c6e9224` and 24.99 µs at `00df894` with the same benchmark file. This synthetic case excludes text shaping, drawing and presentation.

### Web size budgets

Local release measurements on top of [`d87b68e`](https://github.com/z23cc/nativebit/commit/d87b68e9dd5d98d56bc9314fb5949bca52c6f7ad) cover two Web builds. The [preview](examples/web_preview/) tracks dead code elimination. The [workbench](apps/web_workbench/) includes the browser host, text input and accessibility.

| Local Signal release build | Measured | CI limit |
|---|---:|---:|
| Preview Wasm, uncompressed | 97,758 B | 98,200 B |
| Preview defined functions / imports | 477 / 0 | 484 / 0 |
| Workbench Wasm, JS and HTML | 493,524 B | 600,000 B |
| Workbench assets, gzip | 198,468 B | 230,000 B |

The workbench build runs the MoonBit toolchain's `moon-wasm-opt --closed-world` after linking and bundles its JavaScript with the esbuild version pinned in [bench/web](bench/web/package.json). The browser tests, benchmark and local server use the optimized `_build/dist/web_workbench.wasm` and `_build/dist/app.mjs`. Moon's intermediate Wasm stays in its build cache. Keep both `moon` and `moon-wasm-opt` on PATH.

The preview limit is a working budget under the unchanged `102,400 B` (100 KiB) and zero-import red lines; [`bench/run_bench.py`](bench/run_bench.py) records the measured section breakdown behind each change to it. The workbench download budget is enforced at build time. The workbench total includes its Wasm, production JavaScript and HTML. Each file is compressed separately at gzip level 9. The [four templates and RequestLab](docs/phase7.md#74-本地验证记录) are measured separately. The workbench limits apply only to the workbench.

## Package Layout

The [MoonBit workspace](moon.work) has seven modules. The root [moon.mod](moon.mod) points to [packages/nativebit](packages/nativebit/), so existing SDK imports such as `z23cc/nativebit/signal` stay the same. Run the commands below from the checkout root.

[Apps](apps/) contains the workbench and Studio. [Examples](examples/) contains small programs. [Benchmarks](bench/), [experiments](experiments/) and [cross-package tests](tests/) have their own manifests. Native QuickJS users add [packages/runtime](packages/runtime/) to their workspace and import `z23cc/nativebit_runtime/quickjs`. See the [module map and migration guide](docs/architecture/workspace.md).

[The shared package list](scripts/check_core_semantic_purity.py) drives checks for `wasm`, `wasm-gc`, `js` and `native`. Each platform host has its own build and test commands.

| Directory | Responsibility |
|---|---|
| [Root](packages/nativebit/nativebit.mbt) | Color, rectangles and math primitives |
| [engine](packages/nativebit/engine/) | Retained scene, layout, virtual lists, text editing, focus, animation, NBFP drawing packets and NBEX extensions |
| [signal_host](packages/nativebit/signal_host/) and [runtime_abi](packages/nativebit/runtime_abi/) | Mounting, frame scheduling, input and host callbacks |
| [tools/nb-tsx](tools/nb-tsx/) and [packages/runtime/quickjs](packages/runtime/quickjs/) | Optional TSX compiler and native JavaScript runtime |
| [signal_work](packages/nativebit/signal_work/), [signal_inspector](packages/nativebit/signal_inspector/) and [signal_replay](packages/nativebit/signal_replay/) | Tasks, accepted frame history, input tracing and script replay |
| [signal](packages/nativebit/signal/) | Fine-grained signals, memos, scopes, order-preserving control flow, virtual list binding and the frame driver that writes straight into the retained scene |
| [widgets](packages/nativebit/widgets/) | Scoped themes, responsive layouts, transitions, text inputs, virtual trees, grids and command palettes |
| [extensions](packages/nativebit/extensions/) | Window-scoped registration and removal of commands, shortcuts and dock panels |
| [http](packages/nativebit/http/) | Portable request validation, JSON diagnostics, formatting and response types |
| [dock/layout](packages/nativebit/dock/layout/), [dock/signal](packages/nativebit/dock/signal/) and [workspace](packages/nativebit/workspace/) | Split panes, tab groups, layout validation and workspace snapshots |
| [filetree](packages/nativebit/filetree/) | Directory expansion, selection and visible rows |
| [CodeEditor](packages/nativebit/widgets/editor_model.mbt) | Source editing, syntax colors, literal search and match selection |
| [streams](packages/nativebit/streams/) | Ordered delivery, cancellation, backpressure and incremental UTF-8 decoding |
| [terminal](packages/nativebit/terminal/) | Terminal screen, scrollback, escape sequences and key encoding |
| [macOS files](packages/nativebit/platform/macos/files/), [workspace store](packages/nativebit/platform/macos/workspace_store/) and [PTY](packages/nativebit/platform/macos/pty/) | Directory watches, project scans, file saves, recovery, layout persistence and local shell sessions |
| [apps/studio](apps/studio/) | macOS integration of project search, open buffers, close confirmation and recovery |
| [macOS HTTP](packages/nativebit/platform/macos/http_client/) and [Web HTTP](platform/web/http_client.mjs) | Per-window libcurl client and opt-in Fetch adapter |
| [apps/catalog](apps/catalog/) | Every widget on one page per group, used to look at them in each host. The [parity table](docs/parity.md) lists what is still missing |
| [apps/gallery_app](apps/gallery_app/) | Editable gallery application shared by the desktop and Web templates |
| [apps/logviewer_app](apps/logviewer_app/) | Virtual log list with search, batch append and acknowledged copy commands |
| [apps/explorer_app](apps/explorer_app/) | Local file navigation, virtualized rows, cross-file search, sorting and settings |
| [apps/workbench_app](apps/workbench_app/) | Signal scene, commands and shared application state |
| [apps/workbench_gates](apps/workbench_gates/) | Runs the workbench's deterministic scripts, `--script <name>`. They stay out of the workbench executable |
| [templates](templates/) | Shared macOS, Windows and Web entry templates with application-specific overrides |
| [platform/common](platform/common/) | Wire format and shared host ABI headers |
| [platform/apple/native](platform/apple/native/) | Shared Metal renderer, CoreText, glyph atlases and GPU submission control |
| [platform/macos](packages/nativebit/platform/macos/), [platform/windows/signal](packages/nativebit/platform/windows/signal/) | Desktop windows, input, text, graphics and accessibility |
| [platform/web_core](packages/nativebit/platform/web_core/), [platform/web_signal](packages/nativebit/platform/web_signal/) and [platform/web/js](platform/web/js/) | Shared browser ports, Signal entry point and JavaScript host for [NBAX v6](platform/web/WEB_ABI.md) |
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

[GitHub Actions](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) runs the portable suite on Linux, macOS and Windows, plus desktop host and Web checks. The optional Woodpecker configuration in `.woodpecker.yaml` covers Linux, the wire ABI and Web preview budgets. On Linux, build release binaries with clang or gcc 13 or 14: gcc 15.2 miscompiles them at `-O2`.

```sh
packages=$(mktemp)
python3 -B scripts/check_core_semantic_purity.py --github-output "$packages"
moon check --deny-warn --target all $(sed -n 's/^paths=//p' "$packages")
moon test --target all --deny-warn $(sed -n 's/^tests=//p' "$packages")
moon test --target all --release --deny-warn $(sed -n 's/^tests=//p' "$packages")
rm "$packages"
python3 scripts/check_wire_abi_parity.py
python3 scripts/test_nativebit.py -v
python3 scripts/test_explorer.py -v
python3 -B scripts/test_dev_nativebit.py -v
python3 -B scripts/test_package_app.py -v
```

### Local Source SDK

Use the candidate kit supplied with your build, or download the **NativeBit-source-sdk** artifact from a [successful check run](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) for the same commit. Unpack the outer artifact. Keep the SDK ZIP intact alongside `install-sdk.pyz` and `SHA256SUMS`. Use a trusted source for both files. The checksum list detects transfer errors and does not authenticate the publisher.

From that folder, install into a **new** directory with Python 3.9+. The installer needs no network, MoonBit installation or administrator access. It verifies the manifest and files before moving the SDK into place. It leaves your PATH unchanged.

```sh
# macOS and Linux with shasum
shasum -a 256 -c SHA256SUMS
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip NativeBitSDK
cd NativeBitSDK
```

On Windows, compare `Get-FileHash install-sdk.pyz,nativebit-sdk-0.2.0-rc.1.zip` with `SHA256SUMS` in PowerShell, then run the Python command with `python`. Continue with [Quick Start](#quick-start). When given a trusted ZIP digest, append `--sha256 HEX` to the install command. To restore a pinned project from the download folder, use a fresh destination and pass the project's lock file.

```sh
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip RestoredSDK --lock "Counter Example/nativebit.lock"
python3 -B RestoredSDK/scripts/nativebit.py check "Counter Example" --locked
```

**Build from source** · The [packager](scripts/package_sdk.py) writes the ZIP and installer under `_build/dist/`. Run these commands from a checkout.

```sh
python3 -B scripts/package_sdk.py
python3 -B scripts/package_sdk.py --verify _build/dist/nativebit-sdk-0.2.0-rc.1.zip
python3 -B scripts/test_package_sdk.py -v
python3 -B scripts/test_sdk_cli.py -v
```

**Upgrade from 0.1.0** · Keep a copy of the project, its lock file and its old SDK. In a separate project copy, change the dependency in `moon.mod` to `"z23cc/nativebit@0.2.0-rc.1"`. Leave the application's own version alone. Compare custom platform entries with a fresh project of the same template. Run `doctor`, `check` and the target builds with the new SDK before using `pin`. A snapshot mismatch warning is expected until you pin. If `doctor` lists missing imports such as `z23cc/nativebit/element`, migrate those entries to Signal first. The project lock covers all platform entries, so `pin` checks their direct SDK imports even when you tested only one target. To roll back, restore the old project and SDK together. See the [candidate checklist](docs/preview.md).

**Pin a tested SDK** · From the installed SDK root, run [Quick Start](#quick-start) or use an existing format 1 project. `new` verifies the snapshot before copying templates. Test the intended targets before recording the SDK. The example assumes the verified Counter project is a sibling of the SDK.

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
moon test --target native --deny-warn packages/nativebit/platform/macos
moon test --target native --deny-warn packages/nativebit/platform/macos/files packages/nativebit/widgets apps/studio
python3 -B scripts/test_studio.py -v
python3 scripts/check_apple_shared_purity.py --build-iossim
python3 -m unittest -v bench.test_mac_logviewer bench.test_run_bench
MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/platform/macos/metal_tests -p z23cc/nativebit_apps/peers -p z23cc/nativebit_apps/workbench
moon build --target native --release --strip apps/workbench apps/workbench_gates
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

Put the MoonBit toolchain (including `moon-wasm-opt`) and Node.js 24 on PATH. The build optimizes a copy of the linked Wasm and bundles the JavaScript before measuring and serving them. Put Chrome or Chromium on PATH or set `CHROME_PATH`. The Playwright browsers are only needed for cross-browser tests on macOS.

```sh
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
python3 scripts/build_web_workbench.py
PLAYWRIGHT_SKIP_BROWSER_GC=1 bench/web/node_modules/.bin/playwright install chromium webkit
python3 scripts/build_web_workbench.py --cross-browser
NATIVEBIT_TEST_WEB=1 python3 scripts/test_nativebit.py NativeBitTests.test_web_counter NativeBitTests.test_web_gallery NativeBitTests.test_web_logviewer -v
node platform/web/js/test_explorer_files.mjs
NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_explorer.py -v
```

Run `python3 -B scripts/build_web_workbench.py --package` to test both engines and save the tested site to `_build/dist/NativeBit-web-acceptance.zip`. The [Safari checklist](docs/web-acceptance.md) covers the system IME and VoiceOver on Mac and mobile devices.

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

- [Themes and density](docs/phase7.md#局部主题与密度) · [Widgets and layouts](docs/headless.md) · [Window extensions](docs/actions.md#按窗口注册扩展) · [Inspector and replay](docs/ui-testing.md#工作台-inspector)
- [Phase 9 · Project search, file saves and recovery](docs/phase9.md) · [Document API](docs/files.md#source-documents)
- [Phase 8 · Editor, terminal and desktop integration](docs/phase8.md) · [Studio walkthrough](docs/studio.md)
- [Phase 7 · Tasks, HTTP, themes, code text, SDK snapshots and UI testing](docs/phase7.md) · [Build and test results](docs/phase7.md#74-本地验证记录)
- [Explorer and controls](docs/phase6.md) · [Restart on save](docs/dev-restart.md) · [Application packaging](docs/package-app.md) · [Device evidence](docs/device-evidence.md)
- [Phase 5 · Standalone SDK, components, application and platform gates](docs/phase5-spec.md)
- [Architecture and roadmap](docs/architecture.md) · [Phase 4 platform requirements and verification](docs/phase4-spec.md) · [Web ABI](platform/web/WEB_ABI.md)
- [Phase 1 · Layout and NBFP v1](docs/phase1-spec.md)
- Phase 2 · [Input and workbench](docs/phase2-spec.md) · [Components and verification](docs/phase2-batch2-spec.md) · [Springs](docs/phase2-p210-spring-spec.md) · [NBEX and inspector](docs/phase2-p211-inspector-spec.md)
- Phase 3 · [Desktop features](docs/phase3-spec.md) · [Hardware measurements](docs/phase3-benchmark-report.md) · [Optimization decisions](docs/phase3-gate-decisions.md)
