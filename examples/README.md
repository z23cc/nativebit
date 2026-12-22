# NativeBit examples

## Standalone app

[RequestLab](https://github.com/z23cc/RequestLab) is a MoonBit HTTP client for macOS and Web. It lives in its own repository and uses the public NativeBit SDK. Follow its [build instructions](https://github.com/z23cc/RequestLab#从-github-开始) to recreate the SDK pinned by the app.

To see how cancellation works, send a slow request, open a second tab and send a faster request. Cancel the first one. The second tab keeps its response. Compare the [workspace logic](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt) with the [replay scenario](https://github.com/z23cc/RequestLab/blob/main/tests/concurrent.json).

## In this repository

- [Terminal and PTY](terminal_demo/) · [Guide](../docs/terminal.md)
- [NativeBit Studio](../apps/studio/) · [Guide](../docs/studio.md)
- [Peer windows](../apps/peers_app/app.mbt) runs two independent counters on [macOS](../apps/peers/) and [Windows](../apps/peers_win/). Move the smaller window aside, send a point to the other window and close one. The next send reopens its counterpart with a fresh ID. See the [launch commands](../docs/phase7.md#716-macos-多窗口).
- [Workbench](../apps/workbench_app/) combines a virtual list, text editing and a command palette.
- [Gallery](../apps/gallery_app/) shows controls, keyboard navigation and accessibility.
- [macOS form validation](ax_validation_mac/) checks AppKit error messages and links for single-line and multiline fields. See the [VoiceOver checklist](../docs/macos-acceptance.md).
- [Log viewer](../apps/logviewer_app/) demonstrates search and batched updates in a virtual list.
- [Explorer](../apps/explorer_app/) opens local files and searches their contents.

See the [quick start](../README.mbt.md#quick-start) for build commands and the minimal Counter template.
