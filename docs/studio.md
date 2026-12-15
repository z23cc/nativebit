# NativeBit Studio

Studio is a macOS integration example for the [desktop application packages](phase8.md). A single window combines a watched project tree, editable source buffers, a local shell and a small activity panel.

## Run

From the source checkout on macOS with the MoonBit toolchain and Xcode command line tools installed, run the following commands.

```sh
bash scripts/build_macos_host.sh
state_dir="$(mktemp -d)"
export NATIVEBIT_STUDIO_ROOT="$state_dir/project"
mkdir "$NATIVEBIT_STUDIO_ROOT"
cp examples/studio/main.mbt "$NATIVEBIT_STUDIO_ROOT/demo.mbt"
cp examples/studio/view.mbt "$NATIVEBIT_STUDIO_ROOT/view.mbt"
export NATIVEBIT_STUDIO_LAYOUT="$state_dir/layout.json"
moon run --target native --deny-warn examples/studio
```

Select a source file, edit it, open another file, then return to the first. Each document keeps its own undo history. Drag the divider or move the Activity tab to another group. Close the window and run the last command again from the same shell. The split, tab order, selected panels and window size should return. **Save each file before closing. Studio discards unsaved edits on exit without prompting.** The layout file contains no source, shell history or terminal output.

- **Files** uses the [file tree](files.md) and a virtual list. Refresh retries failed directory reads. A folder marked **Manual refresh** has no live watch. Collapse a folder if the open-folder limit is reached. A watch updates listings, leaving open buffers untouched. The example reads regular UTF-8 files up to 128 KiB synchronously on first activation. It skips symlinks inside the root and keeps up to 16 project buffers plus the welcome buffer. Use a local directory because slow file reads can block input.
- **Editor** uses [controlled text editing](editor.md). Files ending in `.mbt` use MoonBit lexical colors. Messages carry a document path so a delayed undo still reaches its owner after a switch.
- **Terminal** runs a real interactive local shell with your permissions. Type `pwd` in the input and press Enter. The shell inherits the launch directory. Setting the file browser root leaves the shell directory unchanged. Commands can modify files. This panel displays plain text with line submission. For key sequences, colors and scrollback use the [terminal demo](terminal.md).
- **Activity** shows the file root, open buffer count and number of delivered terminal chunks. The [stream group](streams.md) owns the PTY session until exit or window teardown.

By default the tree starts at the working directory and layout saving is off. Choose an absolute, application-owned layout path in an existing directory outside the project to opt in. The [store](workspace.md) preserves an unreadable or malformed file and uses defaults for that launch. The window manager chooses the window position.

## Save and resolve a conflict

1. Edit `demo.mbt`. A dot marks the changed file. Switch to `view.mbt` and back. Click **Save** or press **⌘S** with focus inside the editor panel. Undo and redo remain available. Typing immediately after saving starts a separate undo group. Returning to the saved text clears the dot.
2. Make another edit. From a second terminal, change the temporary copy of `demo.mbt` on disk. Click **Save** again. Studio keeps both versions separate. **Next buffer** also reaches open drafts whose files disappeared from the tree.
3. To preserve your edits, copy them out before reloading. **Reload** asks before discarding a modified buffer. **Keep editing** cancels the request. **Discard & reload** replaces the editor and its undo history only after a successful read. If a lock was busy, retry **Save** after it clears. Every retry checks the same saved version.

The welcome buffer stays in memory. Studio never saves on file switches, refresh, layout restoration or exit. It checks for conflicts at save time. There is no automatic merge, Save As or crash recovery. See [source documents](files.md#source-documents) for file restrictions.

## Verify

After building the macOS host, run the following in the checkout.

```sh
moon test --target native --deny-warn platform/macos/files examples/studio
python3 -B scripts/test_studio.py -v
NATIVEBIT_METAL_DAMAGE=1 MTL_DEBUG_LAYER=1 python3 -B scripts/test_studio.py -v
```

The native tests exercise saving and conflict handling on disposable files. The Python smoke test creates separate files, opens real windows, routes file and editor messages through the window manager and checks terminal output from a fixed command. It covers a fresh start, restore, malformed layout preservation, and byte-for-byte preservation of the two project files. It does not automate physical keyboard, IME, VoiceOver or drag input. The separate [dock tests](dock.md) exercise captured input.

For a static initial frame, use `moon run --target native examples/studio -- --nb-snapshot "$state_dir/studio.png"`. Choose a fresh output path. The initial snapshot precedes asynchronous directory listings and terminal output.
