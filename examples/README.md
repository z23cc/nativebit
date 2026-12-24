# NativeBit examples

## Standalone app

[RequestLab](https://github.com/z23cc/RequestLab) is a MoonBit HTTP client for macOS and Web. The [tested revision](https://github.com/z23cc/RequestLab/tree/82ee536c3e58e7e674aeae091d189686df7e2f98) uses the Elm packages in [NativeBit 0.1.0](https://github.com/z23cc/nativebit/tree/36ae92dfee2d508672c7bd34cc27b27f60666527). Keep that SDK and its lock together. For Signal, migrate the view and bind [the HTTP port](../docs/phase7.md#71-http) once per window. Replace macOS client polling and Web request exports with one scoped byte request per tab. Supply `@desktop_http.port(bus)` on macOS and `@web_http.port()` on Web. Follow its [build instructions](https://github.com/z23cc/RequestLab#从-github-开始) to recreate the SDK pinned by the app.

To see how cancellation works, send a slow request, open a second tab and send a faster request. Cancel the first one. The second tab keeps its response. Compare the [workspace logic](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt) with the [replay scenario](https://github.com/z23cc/RequestLab/blob/main/tests/concurrent.json).

## In this repository

- [Terminal and PTY](terminal_demo/) · [Guide](../docs/terminal.md)
- [NativeBit Studio](../apps/studio/) · [Guide](../docs/studio.md)
- [Peer windows](../apps/peers_app/app.mbt) runs two independent counters on [macOS](../apps/peers/) and [Windows](../apps/peers_win/). Move the smaller window aside, send a point to the other window and close one. The next send reopens its counterpart with a fresh ID. See the [launch commands](../docs/phase7.md#716-macos-多窗口).
- [Workbench](../apps/workbench_app/) combines a virtual list, text editing and a command palette.
- [Gallery](../apps/gallery_app/) shows controls, keyboard navigation and accessibility.
- [macOS form validation](ax_validation_mac/) checks AppKit error messages and links for single-line and multiline fields. See the [VoiceOver checklist](../docs/macos-acceptance.md).
- [Images and a canvas](image_demo/app.mbt) in an ordinary Signal window, on [macOS](image_demo_mac/) · [Guide](../docs/images.md)
- [Text styles](text_styles_mac/) puts weights, runs, links, alignment, ellipsis and mixed scripts on one macOS page. See the [text guide](../docs/text.md).
- [Log viewer](../apps/logviewer_app/) demonstrates search and batched updates in a virtual list.
- [Explorer](../apps/explorer_app/) opens local files and searches their contents.

See the [quick start](../README.mbt.md#quick-start) for build commands and the minimal Counter template.
