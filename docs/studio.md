# NativeBit Studio

Studio is a macOS integration example for the [desktop application packages](phase8.md). A single window combines a watched project tree, editable source buffers, a local shell and a small activity panel.

## Run

From the source checkout on macOS with the MoonBit toolchain and Xcode command line tools installed, run the following commands.

```sh
bash scripts/build_macos_host.sh
state_dir="$(mktemp -d)"
export NATIVEBIT_STUDIO_ROOT="$state_dir/project"
mkdir "$NATIVEBIT_STUDIO_ROOT"
cp apps/studio/main.mbt "$NATIVEBIT_STUDIO_ROOT/demo.mbt"
cp apps/studio/view.mbt "$NATIVEBIT_STUDIO_ROOT/view.mbt"
export NATIVEBIT_STUDIO_LAYOUT="$state_dir/layout.json"
export NATIVEBIT_STUDIO_DRAFTS="$state_dir/drafts"
moon run --target native --deny-warn apps/studio
```

Select a source file, edit it, open another file, then return to the first. Each document keeps its own undo history. Drag the divider or move the Activity tab to another group. Close the window and run the last command again from the same shell. The split, tab order, selected panels and window size should return. Studio asks about modified buffers before closing. The layout file contains no source, shell history or terminal output.

To try search and saving in the copied project:

1. Open `demo.mbt` and add `// unique draft` on a new line. Leave it unsaved and switch to `view.mbt`.
2. Press **⇧⌘F**, search for `unique draft` and press **Return**. Studio selects the text in the original draft. Press **⇧⌘F** again and replace the query with `Studio` to see [matches across files](studio-search.png).
3. Press **⌘S** in the editor to save. If another program changed the file, Studio keeps your draft and [reports a conflict](#save-and-resolve-a-conflict).
4. Drag the **Activity** tab to another group, then switch to the editor. Press **⇧⌘P**, type `Show Activity` and press **Return** in the [command palette](studio-commands.png). Studio selects the tab in its new group.

- **Files** uses the [file tree](files.md) and a virtual list. Refresh retries failed directory reads. A folder marked **Manual refresh** has no live watch. Collapse a folder if the open-folder limit is reached. A watch updates listings, leaving open buffers untouched. The example reads regular UTF-8 files up to 128 KiB synchronously on first activation. It skips symlinks inside the root and keeps up to 16 project buffers plus the welcome buffer. Use a local directory because slow file reads can block input.
- **Editor** uses [controlled text editing](editor.md). Files ending in `.mbt` use MoonBit lexical colors. Messages carry a document path so a delayed undo still reaches its owner after a switch.
- **Terminal** runs a real interactive local shell with your permissions. Type `pwd` in the input and press Enter. The shell inherits the launch directory. Setting the file browser root leaves the shell directory unchanged. Commands can modify files. This panel displays plain text with line submission. For key sequences, colors and scrollback use the [terminal demo](terminal.md).
- **Activity** shows the file root, open buffer count and number of delivered terminal chunks. The [stream group](streams.md) owns the PTY session until exit or window teardown.

By default the tree starts at the working directory and layout saving is off. Choose an absolute, application-owned layout path in an existing directory outside the project to opt in. The [store](workspace.md) preserves an unreadable or malformed file and uses defaults for that launch. The window manager chooses the window position.

## MoonBit language service

Studio uses local suggestions and delimiter checks by default. To check types and complete names from other files, set the absolute paths of a trusted MoonBit module and its language server. Run this from the NativeBit checkout after building the macOS host.

```sh
export NATIVEBIT_STUDIO_ROOT="$PWD"
export NATIVEBIT_STUDIO_LSP="$(command -v moon-lsp)"
moon run --target native --deny-warn apps/studio
```

Open a project `.mbt` file and pause for a check. Try changing a function's return value to the wrong type without saving. Press **F8** to select the issue. Type a prefix from a neighboring file and use **Ctrl+Space** or **Complete**, then **Return** to insert a name. **Escape** cancels a pending request. Studio accepts snippets, explicit UTF-16 replacement ranges and disjoint import edits in one undo step. Commands and completion lists that require item defaults are skipped.

### Check open drafts together

The configured server runs locally with your permissions. By default Studio sends only the active file’s committed text, including unsaved changes. To let a trusted server read other open project drafts in the same window, set `NATIVEBIT_STUDIO_LSP_DRAFTS=1` alongside `NATIVEBIT_STUDIO_LSP` before launching Studio. Unset the drafts flag and relaunch to restore single-file checks. Neither mode saves your edits.

Studio sends the full committed text of each open project `.mbt` file, up to the window’s 16-file limit. This includes recovered drafts still bound to their original files. Scratch text, detached recovery copies, other file types and uncommitted IME input are excluded. Unopened files still come from disk.

For example, apply a three-file rename with **F2**. Without saving, change the return type in the definition, open **⇧⌘M** and select a caller’s error. **F12** and the problems list can now jump into another modified draft. Use **Ctrl+.** to preview a supported fix, **⌘Z** to undo it there and **Ctrl+-** to return. If any participating draft changes, request a fresh fix. References and project symbol search still use the disk index. Save the affected files before another rename.

### Navigate a MoonBit project

With a single caret in the code editor, press **⌘T** and type a symbol name. Studio queries the MoonBit project index after a short pause and lists up to 512 distinct matches in project `.mbt` files. Refine the name to narrow the list. Use **↑** and **↓** to select a declaration, **Return** to jump to its name or **Escape** to return to the editor. You can search from an unsaved draft. Save a modified destination before jumping, even in the same file. Studio checks the name at the reported location before changing navigation history.

For a lookup at the caret, place it inside a symbol.

- **F12** selects its definition in the current draft or opens the matching project file. Studio accepts one unambiguous `.mbt` location inside the project. In single-file mode, save a modified destination buffer before jumping into it. For cross-file jumps the selected word must still match the reference. Studio refuses a mismatched location without changing history. Navigation never saves the source draft.
- **Ctrl+F12** lists references and declarations in project `.mbt` files. Type part of a file name or line number to filter, use **↑** and **↓** to select, then press **Return** to jump or **Escape** to dismiss. The list shows up to 512 unique locations, sorted by path, line and column. Lines and UTF-16 columns start at 1.
- **Shift+F12** shows a one-line signature or summary in the document header without moving focus. **Escape** dismisses it or cancels a pending lookup. Moving the caret or editing also invalidates the request.
- **Ctrl+-** goes back and **Ctrl+Shift+-** goes forward. Each direction retains up to 16 locations per window. History skips modified or closed buffers. A new definition jump clears the forward list.

Reference lookup uses the project on disk. Save the current file first, or reload it if it changed outside Studio. Other unsaved buffers can differ from the listed locations. Studio checks the source again on selection and refuses a jump into a modified destination or a mismatched word. It never saves files during a lookup.

The editor waits 350 ms after changes before launching a check. Explicit completion and navigation requests skip that delay. Since moon-lsp can omit document versions, Studio retires the process when the checked set of drafts changes. In multi-file mode, switching between these drafts reuses the process and the diagnostics for each file. A fresh project check or a window close releases the previous process.

On a fresh toolchain, moon-lsp may need to check the standard library for every backend. Studio allows up to 45 seconds for the first completion or symbol lookup until the mounted editor gets its first successful response. Later lookups and draft checks each have a 10-second limit. A navigation timeout cancels just that lookup. You can retry immediately. A failed launch, disconnected server, or timeout during checking or completion returns that editor to local assistance. Switch away and back to retry. In multi-file mode you can also retry with a navigation command. Unset `NATIVEBIT_STUDIO_LSP` before launch to disable the integration.

### Project problems and quick fixes

With moon-lsp enabled, focus a MoonBit editor with one caret or selection.

1. Press **⇧⌘M** to check the current draft and other project files on disk. The panel lists errors first, then warnings and information. Type a severity, code, path or part of a message to filter the list. Line numbers and UTF-16 columns start at 1.
2. Use **↑** and **↓**, then **Return** to open the file and select the reported range. **Ctrl+-** takes you back. **Escape** closes the list without jumping. If a file changed on disk or a modified target was outside the check, save or reload it and reopen the panel.
3. Press **Ctrl+.** on the diagnostic to request quick fixes. For example, moon-lsp can suggest removing an unnecessary `mut` from a binding reported as E0015. Compare the two excerpts, then choose **Apply fix** or **Cancel**. **Next fix** cycles through alternatives when available. The edit stays in the current buffer. Use **⌘Z** to undo or **⌘S** to save.

While the panel is open, each new batch of diagnostics replaces the previous results for that file. An empty batch clears that file. Reopen the panel to start a fresh project check. Studio checks up to 64 sibling files with reported issues. It checks open participants against the same draft snapshot and verifies disk-only results across a fresh language-service check. The list shows up to 256 issues per file and 512 overall. It reflects the server’s reports. MoonBit RC3 can merge identical messages at the same line and column across files. The current draft is included separately. A partial check is flagged if files cannot be verified or limits are reached.

If a quick fix request fails, press **Ctrl+.** to retry. A successful request with no supported edit shows **No supported quick fix here**.

Studio previews up to 16 quick fixes, each replacing or deleting a single nonempty span on one line of the active file. The original span and replacement are each limited to 128 UTF-16 units. Studio skips actions that require commands, multiple edits or file operations. If the draft, selection or disk file changes during review, request a new preview.

### Rename a symbol

1. Save the affected files. With `NATIVEBIT_STUDIO_LSP` configured, put one caret inside a name in a project `.mbt` file and press **F2**.
2. Enter a different name and press **Return** or **Preview**. Studio asks moon-lsp for the declaration and its uses, snapshots the affected files, then verifies the same edits with a fresh process. Each rename lookup has its own 45-second deadline. Select a location to compare the old and new excerpts. Editing the new name invalidates the preview. **Escape** cancels.
3. Choose **Apply to buffers** to open the affected files as unsaved drafts. Studio checks each file again first. If any target changed, the whole operation stops. **⌘Z** undoes the rename in the current file. Use **⌘P** to switch buffers and **⌘S** to save each file you want to keep.

This version accepts ASCII identifiers up to 128 characters, preserving the uppercase or lowercase naming convention. It supports plain `WorkspaceEdit.changes` replacements within the project. The entire edit must fit the 16 project buffer limit, 512 replacements and 128 KiB per file. Studio rejects overlapping edits, mismatched names and modified destinations. The preview reflects the server’s results. Check for naming conflicts and run `moon check` after saving.

## Window and document lifetimes

[Studio](../apps/studio/state.mbt) creates a `WindowContext` from the window's
Signal driver. On the UI thread, `window.invoke(f)` batches application input
and returns `false` after the window closes. Background workers must hand
their results back to the UI thread before calling it.

Each [open document](../apps/studio/document.mbt) has its own `Entity[DocumentText]`
in [signal_work](../packages/nativebit/signal_work/entity.mbt). It tracks both
the text shown during IME composition and the committed text used to mark a
file as modified. Editing one file updates its marker without refreshing
the entire window. Saving and closing still check the editor's current text.

- Read with `get()` inside a binding to subscribe, or `peek()` for a one-time
  read. A closed entity returns `None` and rejects writes. Reopening the same
  path creates a fresh entity.
- Attach effects and task groups to `entity.scope()`. Closing the document
  disposes that scope immediately. Studio owns its [project scan](../apps/studio/search.mbt)
  at window level because a query can span many documents. Replacing the query
  releases the old scan. Closing the window cancels any remaining scan.
- Create editor buffers under `entity.resources()`. Call
  `entity.retain_until(view_scope)` once per mount with an independent view
  scope in the same window. After `entity.close()`, the last view to unmount
  releases the buffers. Window teardown releases all remaining resources.

See the [lifetime tests](../packages/nativebit/signal_work/entity_test.mbt)
and [Studio replay tests](../apps/studio/entities_wbtest.mbt) for runnable examples.

## Window commands

Press **⇧⌘P**, type **Show Activity** and press **Return**. Studio selects
Activity in its current group, even after you move the tab. **Esc** closes
the palette without running anything. **Search project** and **⇧⌘F** invoke
the same action. **⌘P** in the editor opens the separate buffer picker.

The [extension host](../apps/studio/extensions.mbt) registers project, editor
and console contributions for the lifetime of the window. The panels keep
their existing IDs so saved layouts still work. See the [registration guide](actions.md).

## Native macOS toolbar

The toolbar separates navigation from actions. Hover over an icon for its name.

- Next to the title, **Open buffers** lists project documents and modified scratch text. **Previous buffer** and **Next buffer** move in path order and wrap at either end.
- The editing group offers **Undo**, **Redo** and **Toggle find and replace**. With focus in the editor, press **⌘F** to focus Find. Escape closes the controls and returns focus to the document.
- **Save**, **Reload from disk** and **Close buffer** act on the visible project document. Reloading a modified file requires confirmation in the editor.
- **Refresh files** updates the project tree. **Search project** opens a separate search across files.

Finish composing text or dismiss an open dialog before using the toolbar. The file list, editor, results and terminal remain opaque. Inline controls such as the split handles and replacement buttons stay with their content.

[AppKit](https://developer.apple.com/videos/play/wwdc2025/310/) supplies the system toolbar material, SF Symbols, overflow menu and accessibility labels. Build with the macOS 26 SDK or later for Liquid Glass on macOS 26 and later. Earlier systems use their standard toolbar. Studio uses a dark window to match the editor. The toolbar sits outside the Metal content area. Offscreen `--nb-snapshot` renders the canvas alone, so Studio retains its inline controls in that mode.

To add a toolbar to another Signal app on macOS, import `z23cc/nativebit/platform/macos` as `@host` and pass `toolbar=bar` to `run_signal`. For example, an app with a `busy` signal and a `refresh` function can define the following toolbar.

```moonbit
let bar = @host.SignalToolbar::new([
  {
    label: "Refresh",
    symbol: "arrow.clockwise",
    enabled: () => !busy.get(),
    on_click: () => refresh(),
  },
])
```

Use `@host.SignalToolbar::grouped([[undo, redo], [save, reload]], navigation=[previous, next])` to put navigation beside the title and separate editing and file actions. Each name stands for a `SignalToolbarItem` like the one above. Navigation items come first, followed by the groups in order. Empty groups and system spacing take no item positions.

Use 1–32 items with nonempty labels. If a symbol is unavailable, the toolbar shows labels. By default the window follows system appearance. Pass `dark=true` for a fixed dark canvas as in [Studio](../apps/studio/main.mbt). The host reads `enabled` each turn to enable or disable the button, and checks it again when a click arrives, so `on_click` runs only while the command is available.

## Search project text

Press **⇧⌘F** or click **Search project** in the window toolbar. Finish any active input method composition first. Try `theme` in the sample project. Use ↑ and ↓ to select a result and Return to reveal its exact range. You can also click a row. Escape closes the dialog and cancels the scan. The next search starts with your previous query.

- The search matches single-line literals, including spaces, with exact case and Unicode spelling. Queries are limited to 256 UTF-16 units. Each row shows a relative path, one-based line and column, and a short preview. Columns count UTF-16 units.
- Open project buffers come first. Edit a match without saving, then search again. Studio uses the draft in place of its disk copy and preserves undo history when jumping. If the file is renamed, the open draft still takes precedence. The welcome buffer is excluded.
- After a 160 ms delay, the [background scan](files.md#project-scans) visits eligible files even in collapsed folders. Editing the query replaces the scan. Studio displays up to 200 matches. A limit notice means there may be more. Narrow the query if you reach a result limit.
- **Refresh** repeats the search. Disk results are snapshots. Before opening one, Studio rereads the file and checks its identity and contents. If the result changed, refresh and choose again. If all 16 project buffers are in use, close one first.

## Save and resolve a conflict

1. Edit `demo.mbt`. A dot marks the changed file. Switch to `view.mbt` and back. Click **Save** or press **⌘S** with focus inside the editor panel. Undo and redo remain available. Typing immediately after saving starts a separate undo group. Returning to the saved text clears the dot.
2. Make another edit. From a second terminal, change the temporary copy of `demo.mbt` on disk. Click **Save** again. Studio keeps both versions separate. **Open buffers** also reaches open drafts whose files disappeared from the tree.
3. To preserve your edits, copy them out before reloading. **Reload from disk** asks before discarding a modified buffer. **Keep editing** cancels the request. **Discard & reload** replaces the editor and its undo history only after a successful read. If a lock was busy, retry **Save** after it clears. Every retry checks the same saved version.

Studio writes project files only on an explicit save. It checks for conflicts at save time. There is no automatic merge or Save As. See [source documents](files.md#source-documents) for file restrictions.

## Switch and close buffers

Click **Open buffers** in the window toolbar or press **⌘P** in the editor. Type part of a path, use the arrows and press Return. **F6** cycles through open buffers in path order. **Close buffer** or **⌘W** closes the current project buffer. Reopening it reads the file again.

On window close or quit, choose **Save & close**, **Discard**, or **Cancel** for a modified file. **Review next** separates decisions for different files. Escape cancels the remaining close request. Earlier saves and discards still apply. Finish any active text composition before closing. Copy edits from the scratch buffer or a detached recovery copy before discarding it.

## Recover drafts

Recovery is off unless you set `NATIVEBIT_STUDIO_DRAFTS`. Use the same absolute path on each launch. Its parent must already exist outside the project. Reserve that path and its `.lock` sidecar for this project, separate from the layout file. Use private local storage. **Draft text is unencrypted.**

Studio schedules a checkpoint about 300 ms after the first edit in a batch. If Studio stops unexpectedly, relaunch the same command with the same environment. The latest completed checkpoint restores modified files and scratch text. Recent edits may be missing. Text still in IME composition, undo history and terminal state are excluded. Saving, discarding and reloading update the checkpoint immediately.

If the disk version changed, was replaced or disappeared, Studio opens the draft as a detached copy. Save is disabled. Copy the text elsewhere before using **Reload from disk**. If recovery data is unreadable, belongs to a different project or is locked by another instance, Studio shows a warning and leaves it alone. If clearing a checkpoint fails during exit, retry after restoring access or explicitly quit with the old file. Old drafts can reappear in that case.

The limit is 1 MiB of UTF-8 per draft and 12 MiB for the serialized snapshot. A warning means recovery may be out of date. Project file saves still have a separate 128 KiB limit. The smoke test and initial snapshot mode skip recovery.

## Verify

After building the macOS host, run the following in the checkout.

```sh
moon test --target native --deny-warn packages/nativebit/platform/macos/files apps/studio
python3 -B scripts/test_studio.py -v
NATIVEBIT_METAL_DAMAGE=1 MTL_DEBUG_LAYER=1 python3 -B scripts/test_studio.py -v
```

The native tests drive the Signal scene with replayed keys, clicks and accessibility actions, and exercise saving, conflict handling and recovery on disposable files. The Python smoke test creates separate files, opens a real window through `run_signal`, edits, switches and undoes documents through the Studio itself and checks terminal output from a fixed command. It covers a fresh start, restore, malformed layout preservation, and byte-for-byte preservation of the two project files. It does not automate physical keyboard, IME, VoiceOver or drag input. The separate [dock tests](dock.md) exercise captured input.

For a static initial frame, use `moon run --target native apps/studio -- --nb-snapshot "$state_dir/studio.png"`. Choose a fresh output path. The initial snapshot precedes asynchronous directory listings and terminal output.
