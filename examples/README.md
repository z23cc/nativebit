# NativeBit examples

## Standalone app

[RequestLab](https://github.com/z23cc/RequestLab) is a MoonBit HTTP client for macOS and Web. It lives in its own repository and uses the public NativeBit SDK. Follow its [build instructions](https://github.com/z23cc/RequestLab#从-github-开始) to recreate the SDK pinned by the app.

To see how cancellation works, send a slow request, open a second tab and send a faster request. Cancel the first one. The second tab keeps its response. Compare the [workspace logic](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt) with the [replay scenario](https://github.com/z23cc/RequestLab/blob/main/tests/concurrent.json).

## In this repository

- [Dock and SplitView](dock_demo/) · [Guide](../docs/dock.md)
- [Workspace snapshots](workspace_demo/) · [Guide](../docs/workspace.md)
- [File tree and directory watches](files_demo/) · [Guide](../docs/files.md)
- [Bounded streams](streams_demo/) · [Guide](../docs/streams.md)
- [Code editor](editor_demo/) · [Guide](../docs/editor.md)
- [Terminal and PTY](terminal_demo/) · [Guide](../docs/terminal.md)
- [NativeBit Studio](studio/) · [Guide](../docs/studio.md)
- [Peer windows](peers_app/app.mbt) runs two independent counters on [macOS](peers/) and [Windows](peers_win/). Move the smaller window aside, send a point to the other window and close one. The next send reopens its counterpart with a fresh ID. See the [launch commands](../docs/phase7.md#716-macos-多窗口).
- [Workbench](workbench_app/) combines a virtual list, text editing and a command palette.
- [Gallery](gallery_app/) shows controls, keyboard navigation and accessibility.
- [Log viewer](logviewer_app/) demonstrates search and batched updates in a virtual list.
- [Explorer](explorer_app/) opens local files and searches their contents.

See the [quick start](../README.mbt.md#quick-start) for build commands and the minimal Counter template.
