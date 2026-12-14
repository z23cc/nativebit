# NativeBit examples

## Standalone app

[RequestLab](https://github.com/z23cc/RequestLab) is a MoonBit HTTP client for macOS and Web. It lives in its own repository and uses the public NativeBit SDK. Follow its [build instructions](https://github.com/z23cc/RequestLab#从-github-开始) to recreate the SDK pinned by the app.

To see how cancellation works, send a slow request, open a second tab and send a faster request. Cancel the first one. The second tab keeps its response. Compare the [workspace logic](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt) with the [replay scenario](https://github.com/z23cc/RequestLab/blob/main/tests/concurrent.json).

## In this repository

- [Workbench](workbench_app/) combines a virtual list, text editing and a command palette.
- [Gallery](gallery_app/) shows controls, keyboard navigation and accessibility.
- [Log viewer](logviewer_app/) demonstrates search and batched updates in a virtual list.
- [Explorer](explorer_app/) opens local files and searches their contents.

See the [quick start](../README.mbt.md#quick-start) for build commands and the minimal Counter template.
