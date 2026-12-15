# Code editor

The `z23cc/nativebit/editor` package provides a controlled multiline editor for NativeBit apps. It uses the regular text-input runtime for selection, clipboard, caret movement, and IME composition. The gutter follows the first visual row of each source line, including blank lines. Long lines wrap inside the editor.

## Embed an editor

Add `"z23cc/nativebit/editor"` to your app's `moon.pkg` imports. Give each open document its own editor state and a stable, distinct view key.

```moonbit
let editor = @editor.State::new(source, language=MoonBit)
```

Store this value in the parent model. Wrap editor messages in an app message such as `Editor(@editor.Msg)` and pass each one to `@editor.update(editor, msg)` in the parent reducer. Use `editor.text()` when saving to retrieve committed source, including while the user is composing text with an IME.

[Studio](studio.md) waits until `editor.is_composing()` is false before saving or reloading. After a successful write, store `editor.checkpoint()` as the new editor state. It separates later typing from the last saved edit, so Undo can return to the saved text. It preserves the selection and both history stacks. Keep the previous state when a save fails.

```moonbit
@editor.view(
  editor,
  document_key,
  msg => Editor(msg),
  width_pt=width,
  height_pt=height,
)
```

`PlainText` is the default. `MoonBit` adds lexical colors for keywords, comments, quoted and line strings, and number tokens. NativeBit hosts with code shaping render the monospace font and colors. The lexer processes the complete source when text changes. The editor is intended for ordinary source files and uses a built-in dark palette.

## Edit and search

Use the Find and Replace fields or dispatch `SetQuery` and `SetReplacement`. Search uses case-sensitive, literal, non-overlapping matches. Changing the query refreshes highlights. Previous and Next select a match, scroll it into view, and wrap at the document ends. Replace replaces the selection when it is a match, or the next match from the caret, then selects the following match. Replace all handles all current matches as one undo entry within the runtime's history budget.

Within the document, Tab indents and Ctrl+Tab moves focus out. On macOS, use Cmd+Z and Cmd+Shift+Z for undo and redo and Cmd+G and Cmd+Shift+G for next and previous match. Ctrl is supported for the same editor commands on other hosts. By default, `@editor.view` includes inline Undo, Redo and search controls. If the host supplies Undo and Redo, pass `find_open=false` to show just the document and `find_open=true` to reveal the search controls and focus Find. Keep the document key stable and avoid hiding a field while `editor.is_composing()` is true. History uses the runtime's edit coalescing and retains up to 200 entries and one million UTF-16 code units of changed text.

## macOS example

From a source checkout on macOS with the Xcode command-line tools installed, build the host and run the example.

```sh
bash scripts/build_macos_host.sh
moon run --target native examples/editor_demo
```

The example opens an editable MoonBit inventory fixture. Use the window toolbar or Cmd+F to open Find and Replace. Press Escape to return to the document. Search for `quantity` to try the navigation and replacement controls. To check that the sample can open a window, dispatch an editor message, and close cleanly, run `moon run --target native examples/editor_demo -- --smoke`.

## Literal search

Use `@editor.search_text(text, query, limit)` to obtain non-overlapping matches in document order. Empty or multiline queries and nonpositive limits return no hits. Matching is case-sensitive. LF, CR and CRLF each advance one line.

Each `SearchHit` carries a zero-based UTF-16 `start`, one-based `line` and `column`, and a preview of up to 80 UTF-16 units. The zero-based `preview_offset` identifies this occurrence when the preview has several matches. Clip the highlight end to the preview length.

Call `state.reveal_match(hit.start, query)` after checking document identity. It returns a new state with the range selected and revealed, preserving Find and undo history. Active composition and stale or invalid ranges return `None`.
