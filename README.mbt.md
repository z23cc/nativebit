# NativeBit

NativeBit is a self-drawn UI framework for [MoonBit](https://www.moonbitlang.com). Write one view and run it on macOS, Windows x64 and the Web. Desktop apps draw with Metal or D3D11 and need no bundled browser. Web apps compile to Wasm-GC and draw on a canvas. All three expose an accessibility tree.

[Quick start](#quick-start) · [Components](#components) · [Platforms](#platforms) · [Examples](#examples) · [Documentation](#documentation) · [中文文档](docs/README.md)

![NativeBit Studio: a file browser, an editor and a terminal in one macOS window](docs/studio-toolbar.png)

**Status** · Version 0.2.0-rc.1 is a source SDK for local evaluation. It is not in the package registry yet. APIs still change between versions.

## Quick start

You need MoonBit (tested with `0.1.20261207`) and Python 3.9 or later. Add Xcode for a macOS window, or Visual Studio with the Windows SDK for a Windows one. The Web build needs only a browser with Wasm-GC. `check` tests the app on every target, so it also needs Node.js and a C compiler.

In a checkout, run `moon update` once. Then create a project outside it:

```sh
python3 scripts/nativebit.py new "../Counter"
python3 scripts/nativebit.py check "../Counter"
python3 scripts/nativebit.py run "../Counter"                # a desktop window
python3 scripts/nativebit.py run "../Counter" --target web   # prints a local URL
```

Edit `app/counter.mbt` in the new project. Use `dev` in place of `run` to [restart the app on save](docs/dev-restart.md), and `package` to [build an app or a static site](docs/package-app.md). On Windows, use `python` in an x64 developer shell. To work without a checkout, [install the SDK offline](docs/sdk.md).

## A small view

State lives in signals. A binding that reads a signal runs again when it changes, and only that part of the scene is updated.

```mbt nocheck
let count = sc.signal(0)
let page = ui.column(sc, root, gap=12.0)
ui.text(sc, page, () => "Count: \{count.get()}", size=20.0, color=p => p.text_primary)
|> ignore
ui.button(sc, page, 1UL, () => "Add one", () => count.update(n => n + 1)) |> ignore
```

The [Counter template](templates/counter/app/counter.mbt.in) shows a complete app, and the [Gallery](apps/gallery_app/gallery.mbt) shows larger views.

## Components

| Group | Included |
|---|---|
| Buttons and labels | Button, toggle, link, badge, avatar, card |
| Inputs | Text fields, select, combo box, sliders, dates and times, [colors](docs/color.md), emoji, tags, form validation |
| Navigation and overlays | Tabs, toolbar, menus, command palette, dialog, sheet, popover, toast, carousel |
| Data and layout | Virtual list, tree, [data grid](docs/headless.md#虚拟表格), split view, [dock](docs/dock.md), drag and drop, CSS-style grid |
| Text | [Rich text](docs/text.md), selection, [Markdown](docs/text-view.md), [code editor](docs/editor.md), [diff and ANSI log](docs/diff-log.md), [terminal](docs/terminal.md) |
| Graphics and media | [Charts](docs/charts.md), [images and canvas](docs/images.md), [gradients](docs/box-fill.md), [vector paths](docs/vector.md), [lines](docs/strokes.md), [node graph](docs/node-graph.md), [timeline editor](docs/timeline.md), [video](docs/video.md) |

The [component table](docs/parity.md) lists each one with its limits and what is still missing. To see them all on macOS, build the host and run the catalog:

```sh
bash scripts/build_macos_host.sh
moon run --target native apps/catalog_mac
```

## Platforms

| Platform | State |
|---|---|
| macOS | Metal, CoreText, native menus, input methods and VoiceOver tree. Tested in CI |
| Windows x64 | D3D11, DirectWrite, TSF and UI Automation. Tested in CI with a software renderer, not yet on real hardware |
| Web | Canvas 2D with Wasm-GC. Tested in Chromium and WebKit, not yet in Safari on a device |
| iOS, Android | Experimental probes only |
| Linux | The portable packages are tested. There is no window host |

Real devices, Chinese input methods and screen readers still need manual checks before 0.2.0. See [what is verified on each platform](docs/platforms.md).

## Examples

| Example | What it shows |
|---|---|
| [Gallery](docs/examples.md#component-gallery) | Controls, keyboard navigation and themes |
| [Log viewer](docs/examples.md#standalone-log-viewer) | 100,000 virtual rows with search and copy |
| [Explorer](docs/phase6.md#运行-explorer) | Local files, cross-file search and sorting |
| [Workbench](docs/examples.md#shared-workbench) | One app on all three platforms, with a [frame inspector](docs/ui-testing.md#工作台-inspector) on macOS |
| [Studio](docs/studio.md) | A macOS code editor with project search, language service and terminal |

Create the first three with `new --template gallery`, `logviewer` or `explorer`.

## Documentation

- **Build apps** · [Task index](docs/README.md) · [Widgets and layout](docs/headless.md) · [Shortcuts, commands and extensions](docs/actions.md) · [UI tests and replay](docs/ui-testing.md)
- **Write views in TypeScript** · The optional [TSX compiler](tools/nb-tsx/README.md) runs on macOS and the Web
- **Upgrade** · [From the Elm API to Signal](docs/README.md#升级到-signal) · [Pin an SDK version](docs/sdk.md)
- **Internals** · [Architecture](docs/architecture.md) · [Web ABI](platform/web/WEB_ABI.md) · [Benchmarks and size budgets](docs/benchmarks.md)

## Contributing

[Develop NativeBit](docs/development.md) lists the packages and the test commands for each platform. Format and check your change with `moon fmt` and `moon info`, then run the tests of the packages you touched.

NativeBit is available under the [Apache License 2.0](LICENSE).
