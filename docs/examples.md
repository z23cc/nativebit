# Example apps

[Documentation](README.md) · [Quick start](../README.mbt.md#quick-start) · [Explorer](phase6.md#运行-explorer) · [Studio](studio.md)

## Shared workbench

The workbench scrolls 100,000 rows, edits text and runs commands from the keyboard. Build it from a checkout of the repository.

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

**Windows x64** · [Download and run the MSVC test kit](windows-acceptance.md) on a Windows PC, or build it from an x64 Visual Studio developer shell with the Windows SDK installed.

```powershell
python scripts/build_windows_host.py --package
```

Resize the [workbench](../apps/workbench_app/view.mbt) below 640 points to stack the list and editor. The editor keeps focus and any active IME composition as the panes move. The buttons follow the system's reduced motion setting. See [responsive layout and transitions](headless.md#响应式布局与动效) for `Ui::responsive_stack` and `Ui::transition`.

## Component Gallery

Generate a standalone copy of the [gallery](../apps/gallery_app/gallery.mbt) in a new directory. Edit `app/gallery.mbt` to change the view or update logic. The desktop and Web entry points share that file. The headless `probe` command is specific to the counter.

```sh
python3 scripts/nativebit.py new "../Gallery" --template gallery
python3 scripts/nativebit.py check "../Gallery"
# Desktop on macOS or Windows x64
python3 scripts/nativebit.py run "../Gallery"
# Web
python3 scripts/nativebit.py run "../Gallery" --target web
```

- Press Tab to move focus. Activate **Add one** with Space or Enter. **Reset** becomes available when the count is positive.
- Edit **Display name** and press Enter. Try submitting only spaces. The [required field](headless.md#表单验证) shows an error and **Last submitted** keeps the previous valid value.
- Open **Sort**, use the arrow keys to skip the disabled item, then press Enter or Escape. Pick a color in the virtual list and switch themes. The selection follows the color when the order changes. Use **Sort → Disable list** to try navigating past a disabled list.
- Tab to **Basics**, then use the Left and Right arrow keys to switch sections. **History** is disabled. Home and End select the first and last available tabs.
- In **Choices**, press Space to toggle **Email alerts**. Tab enters the **Delivery** segmented control once. Left and Right move the selection between **Daily** and **Instant**, skipping **Hourly**. Turn **Enable alerts** off and back on to see the previous choices restored.
- In **Schedule**, open **Time zone** with Space or Enter. Press Down to move from London to Tokyo, skipping Paris. Page Up and Page Down move by one page while the list is open. The preview keeps London until you confirm with Enter or Space. Escape, Tab and clicking outside cancel the change.
- In **Schedule**, open [**Date**](headless.md#日期选择). Move by day or week with the arrow keys, or by month with Page Up and Page Down. Enter commits the date and Escape cancels.
- In **Layers**, hover over or focus **Review changes** to see its tooltip. Press Escape to hide the tip, then open the dialog. Tab and Shift+Tab cycle between **Cancel** and **Save**. Escape returns focus to **Review changes**. Save shows a status message. Try **Show toast** twice, then **Dismiss toast**. In a wide window, open **Preview message**. Press Escape to return to the trigger or choose **Sync complete** to announce it.

Use `Ui::segmented_control` for a few short choices, `Ui::radio_group` for longer labels and `Ui::select` for a fixed list. For [searchable choices](headless.md#搜索和选择), `Ui::combo_box` opens a search field in a popup. To anchor custom content to a control, use [`Ui::popover`](headless.md#弹层与菜单). Both popups require a layered root. The [interaction guide](actions.md) shows how to share shortcut labels and handlers across a window, its menus and its command palette.

All four templates use the Signal entry points and publish NBAX v7. Pair the Web build with the JavaScript host from the same SDK.

## Standalone log viewer

Generate a [read-only log viewer](../apps/logviewer_app/logviewer.mbt) with 100,000 deterministic sample lines. It uses no external log files or services.

```sh
python3 scripts/nativebit.py new "../Log viewer" --template logviewer
python3 scripts/nativebit.py check "../Log viewer"
# macOS or Windows x64
python3 scripts/nativebit.py run "../Log viewer"
# Web
python3 scripts/nativebit.py run "../Log viewer" --target web
```

Search for `超时` and press Enter after committing the composition. The first match is line 100. **Next** moves to line 200 and **Clear** returns to that line in the full list. **Append 100** adds another batch of sample lines. Search for `#37` followed by a space to try **Copy line** on a long record. The app waits for the host to acknowledge the full text before showing **Copied**.

The app is pure Signal: it queues copy, cancel and append through its own [`FrameWork`](../packages/nativebit/signal_work/command.mbt), and the generated entries run it with `run_signal` on the desktop and `SignalWebEntry` on the Web. The Web entry forwards asynchronous copy results to the session that started them. See the [Web ABI](../platform/web/WEB_ABI.md) for the copy callback and the [log viewer measurements](benchmarks.md#log-viewer-resource-checks) for resource use.
