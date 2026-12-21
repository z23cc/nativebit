# Code editor

The `z23cc/nativebit/widgets` package provides a controlled multiline editor for NativeBit apps. It uses the regular text-input runtime for selection, clipboard, caret movement, and IME composition. The gutter follows the first visual row of each source line, including blank lines. Long lines wrap inside the editor.

## Embed an editor

Create one `CodeEditor` per document and mount it under a stable key. Pass a long-lived scope for the document state. See [Studio](../examples/studio/) for a complete example.

```moonbit
let editor = @widgets.CodeEditor::new(driver, scope, source, language=MoonBit)
ui.code_editor(scope, parent, document_key, editor, width=width, height=height)
```

Save `editor.text()` after composition ends. Call `editor.checkpoint()` only after a successful write. The checkpoint separates later typing from the saved edit.

`PlainText` is the default. `MoonBit` adds lexical colors for keywords, comments, quoted and line strings, and number tokens. NativeBit hosts with code shaping render the monospace font and colors. The lexer processes the complete source when text changes. The editor is intended for ordinary source files and uses a built-in dark palette.

## Edit and search

Use the Find and Replace fields or call `editor.set_query` and `editor.set_replacement`. Search uses case-sensitive, literal, non-overlapping matches. Changing the query refreshes highlights. Previous and Next select a match, scroll it into view, and wrap at the document ends. Replace replaces the selection when it is a match, or the next match from the caret, then selects the following match. Replace all handles all current matches as one undo entry within the runtime's history budget.

Within the document, Tab indents and Ctrl+Tab moves focus out. On macOS, use Cmd+Z and Cmd+Shift+Z for undo and redo and Cmd+G and Cmd+Shift+G for next and previous match. Ctrl is supported for the same editor commands on other hosts. Supply a `find_open` callback to control visibility of the search controls. Keep the document key stable and avoid hiding a field while `editor.is_composing()` is true. History uses the runtime's edit coalescing and retains up to 200 entries and one million UTF-16 code units of changed text.

## Literal search

Use `@widgets.search_text(text, query, limit)` to obtain non-overlapping matches in document order. Empty or multiline queries and nonpositive limits return no hits. Matching is case-sensitive. LF, CR and CRLF each advance one line.

Each `SearchHit` carries a zero-based UTF-16 `start`, one-based `line` and `column`, and a preview of up to 80 UTF-16 units. The zero-based `preview_offset` identifies this occurrence when the preview has several matches. Clip the highlight end to the preview length.

Call `editor.reveal_range(hit.start, query)` after checking document identity. Check the Boolean result before treating the range as selected.
