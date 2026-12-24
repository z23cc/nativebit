# Code editor

The `z23cc/nativebit/widgets` package provides a controlled multiline editor for NativeBit apps. It uses the regular text-input runtime for selection, clipboard, caret movement, and IME composition. The gutter follows the first visual row of each source line, including blank lines. Long lines wrap inside the editor.

## Embed an editor

Create one `CodeEditor` per document and mount it under a stable key. Pass a long-lived scope for the document state. See [Studio](../apps/studio/) for a complete example.

```moonbit
let editor = @widgets.CodeEditor::new(driver, scope, source, language=MoonBit)
let assist = @widgets.EditorAssist::new(scope, editor)
assist.diagnose() |> ignore
ui.code_editor(scope, parent, document_key, editor, width=width, height=height, assist~)
```

传入 `max_height=() => 480` 时，`height`（或 `size()` 的高度）是下限。编辑器按换行后的正文、行间视图和工具栏总高伸缩，达到上限后滚动正文以显示光标。省略上限、上限非有限或不大于下限时保持固定高度。

Save `editor.text()` after composition ends. Call `editor.checkpoint()` only after a successful write. The checkpoint separates later typing from the saved edit.

`PlainText` is the default. `MoonBit` adds lexical colors for keywords, comments, quoted and line strings, and number tokens. NativeBit hosts with code shaping render the monospace font and colors. The lexer reuses tokens from unchanged lines, including the suffix after a line insertion. The comparison and conversion back to absolute offsets still traverse the document. `editor.last_relexed_lines()` reports how many lines the last pass lexed. The editor is intended for ordinary source files and uses a built-in dark palette.

## Edit and search

Use the Find and Replace fields or call `editor.set_query` and `editor.set_replacement`. By default search uses case-sensitive, literal, non-overlapping matches. Changing the query refreshes highlights. Previous and Next select a match, scroll it into view, and wrap at the document ends. Replace replaces the selection when it is a match, or the next match from the caret, then selects the following match. Replace all handles all current matches as one undo entry within the runtime's history budget.

Within the document, Tab indents and Ctrl+Tab moves focus out. On macOS, use Cmd+Z and Cmd+Shift+Z for undo and redo and Cmd+G and Cmd+Shift+G for next and previous match. Ctrl is supported for the same editor commands on other hosts. Supply a `find_open` callback to control visibility of the search controls. Keep the document key stable and avoid hiding a field while `editor.is_composing()` is true. History uses the runtime's edit coalescing and retains up to 200 entries and one million UTF-16 code units of changed text.

## Studio editing tools

Use a layered root for the two dialogs. Omit `assist` to keep the original compact editor. The tools operate on UTF-16 offsets in the committed source.

| Action | Shortcut | Result |
| --- | --- | --- |
| Select next | Cmd/Ctrl+D | Select the current word, then add the next occurrence. Escape leaves just the primary selection. |
| Fold | Cmd/Ctrl+Shift+O | Collapse the nearest enclosing brace block in a read-only source navigator. Left collapses, Right expands, Return selects the original line, Escape cancels. |
| Complete | Ctrl+Space | Choose a MoonBit keyword or document identifier with the arrows. Return applies it and Escape cancels. The button also works when the OS uses this chord for input sources. |
| Issues | F8 or Shift+F8 | Check delimiters and visit the next or previous issue. Hover over the underlined glyph to read the message. |

`editor.selections()` returns the primary range first. Use `set_selections` or `add_selection` to set ranges and `replace_selections` to edit them as one undo step. Composition previews stay on the primary caret. The committed edit is mirrored once. Tab indents each selected line once. Copy and Cut put the selected text on the clipboard in source order, separated by newlines. Moving the primary caret independently clears secondary ranges. Rendering is bounded to the first 1,024 visible annotations per field.

`FoldMap::new(source)` keeps a separate projection with zero-based lines. `toggle` takes a source line. Use `source_line` to map a visible row back, `visible_line` for the reverse, and `reveal` to open the ancestors of a hidden line. A fold never changes saved text or search offsets.

### Provider integration

Studio checks delimiters locally on mount and on demand. [Optional moon-lsp support](studio.md#moonbit-language-service) adds compiler diagnostics and project completions. Edits hide results for the old source.

Pass `provider=req => ...` to `EditorAssist::new` to handle the Complete button and Ctrl+Space. Return true to accept the request or false for immediate local suggestions. Use `assist.complete_local(req)` for delayed fallback so an expired request stays closed. A reactive `provider_status` supplies a short message when there are no issues.

1. Call `assist.request_completion()` with a single collapsed caret. Pass the source and prefix from the returned request to the provider. On the UI thread, call `assist.publish_completions(request, candidates)` with that same request object. Selection changes, edits and newer requests invalidate pending results.
2. Call `assist.request_diagnostics()` and return `assist.publish_diagnostics(request, issues)` for the same source. Each issue has a nonempty half-open range, severity and message. One invalid range rejects the batch. Moving the caret preserves the results.
3. Check the Boolean publication result. A disposed scope or stale request cannot update the editor. To close an outstanding completion explicitly, call `assist.cancel_completion()`.

## Literal search

Use `@widgets.search_text(text, query, limit)` to obtain non-overlapping matches in document order. Empty or multiline queries and nonpositive limits return no hits. Matching is case-sensitive. LF, CR and CRLF each advance one line.

Each `SearchHit` carries a zero-based UTF-16 `start`, one-based `line` and `column`, and a preview of up to 80 UTF-16 units. The zero-based `preview_offset` identifies this occurrence when the preview has several matches. Clip the highlight end to the preview length.

Call `editor.reveal_range(hit.start, query)` after checking document identity. Check the Boolean result before treating the range as selected.

## 代码着色

导入 `z23cc/nativebit/grammars`，用 `let h = ui.syntax(@grammars.rust)` 选语言。挂载前调用 `h.install(editor)`，文本视图传 `highlight=h.markdown()`，差异视图传 `highlight=h.diff(sc, source)`。两处差异输入使用同一个响应式 `source`。折叠行保留上下文，补丁跳过的行会截断上下文。远跳先显示原文，按帧补色。

直接引用只链接所选语言及其依赖。用 `@grammars.find("src/main.rs")` 按名称、扩展名或路径查询，或用 `@grammars.auto` 按围栏和差异路径选择，都会链接整组。未知名称显示原文。目录 Rich editor 页可按字母顺序切换 55 种语言。

编辑 Markdown 源码时，单独引用 `@grammars.markdown` 只标出标题、行内代码、注释和围栏，围栏内保留原文。要按围栏标签着色，用 `@grammars.auto.scanner(path="README.md")`。未识别的标签保留原文。

这是词法着色。正则字面量、复杂插值和上下文关键字可能误判。超过 8192 个 UTF-16 单元的行不着色。嵌套超过 16 层或终止串超过 64 单元时，余文保持原色，编辑修正后恢复。直接用 `scanner.line` 时从状态 0 开始，换扫描器必须一起丢弃行状态。

## 自定义语言

挂载前调用 `editor.set_syntax(lex, comment=";", pairs="[]", indent=...)`，见目录 Rich editor 页的 INI 示例。起始状态为 0，回调返回行内 UTF-16 有序色段及下一行状态。行文本和输入状态都相同时复用结果。超过 8192 单元的行不着色，状态透传。回调同步运行，应用需自行限制耗时。Ctrl 或 Cmd 加 / 切换行注释，加 Shift 和反斜线跳到配对括号。键入左括号自动补右括号，换行时插入 indent 返回的空白。

## 查找选项

查找栏或 `editor.find_options(ignore_case=true, whole_word=true, regex=true)` 设置选项。全词按标识符及数字判断。正则使用 MoonBit 核心库语法，数字用 `[0-9]`，替换支持 `$0` 到 `$9`。忽略零宽匹配。普通查找按 UTF-16 单元线性扫描，不限长度。忽略大小写时对整个基本多文种平面按 Unicode 16 折叠大小写。若结果超过一个 UTF-16 单元，改用单单元小写，否则保持原样。这样可保留原始偏移。不做规范化、语言特定转换或多单元展开（如 ß 与 ss），补充平面按原文匹配。只有正则模式限制为 128 单元模式、65536 单元文档，正则至多一个左花括号。核心库不支持中断，按每次匹配前剩余输入长度预扣 200 万单元预算，超限整批取消，查找栏及 `find_error()` 提示 Search limit。

## 标记和语言服务

`assist.set_marks` 设置随编辑移动的诊断；删除整个范围也会删除标记。一次性 `publish_diagnostics` 仍在文本变化后失效。波浪线和行号旁的色点提示问题，F8 跳转。悬停 400 毫秒或按 F1 时，`hover` 收到 UTF-16 偏移和回复函数；在 UI 线程回复半开区间和视图构建器，或不回复。诊断在卡片上方，过期回复丢弃。F12 或 Ctrl/Cmd 单击调用 `definition`，Ctrl/Cmd 加句点打开 `actions` 返回的菜单，`on_action` 接收操作编号。

## 行间视图

`let remove = assist.block(line, height, build)` 在从 0 开始的源码行下方放入固定高度的交互视图，随文本滚动。调用 `remove()` 移除，变更高度时移除再添加。删除整行会移除视图；撤销只恢复文本，应用可再次调用 `block`。编辑器命令、批量替换和撤销沿用原操作范围。应用直接设置文本时，标记和视图共用一次差异计算，相邻重复行优先按最左侧可对齐的整行处理。

## 应用提供折叠范围

`assist.set_folds([(0, 3)])` 保留第 0 行标题，折叠第 1 到第 3 行（含）。范围随编辑移动，传空数组清除。无效行号忽略，同一标题优先使用应用范围。折叠导航器和 `assist.fold_map()` 都合并这些范围与自动识别的花括号范围。折叠只改变只读导航器，原文及其行间视图保持不变。

## 行内建议与提示

在挂载前调用 `assist.inline_help(hints~, suggest~)`。`hints()` 返回 UTF-16 位置和单行文字组成的数组。`suggest` 接收 `InlineRequest`，带有已提交的源码、光标位置、修订号和一次性的 `reply`。在编辑器所在的事件循环中调用 `(request.reply)(text)`。移动光标、改动文档或开始输入法组字后，过期回复会被拒绝。

同一位置的光标在提示之后、建议之前。Tab 接受整条建议，一次撤销即可恢复。Alt + → 接受下一个词，Esc 关闭建议。输入法组字时隐藏两者。提示和建议的首行参与换行，后续建议行显示在源码行下方。它们不占用文档位置，选择、复制、查找、保存和辅助功能的文本范围都按源码计算。

## 代码片段

在 `publish_completions` 的 `accept` 回调中调用 `assist.insert_completion(text, snippet=true)`。可传 `range` 和 `additional`，所有范围均按修改前的 UTF-16 源码计算，不能重叠或同起点。附加编辑为纯文本，与主编辑一次撤销。

支持 `$1`、`${1:name}`、`${2|red,blue|}`（取第一项）和 `$0`。同号占位符一起修改。Tab 和 Shift + Tab 按编号前进和后退，末尾停在 `$0` 或片段末端。Esc、离开占位符或焦点移出编辑器时结束。嵌套项和变量只展开默认文本，不执行转换。

## 列选择

传入 `assist` 后，按住 Alt（macOS 为 Option）拖动，或按 Shift + Alt + 方向键扩展矩形。每行生成一个选区，主选区跟随活动端；输入会同时替换各行，撤销恢复全部选区。列按源码中的字素簇计算，制表符前进到下一个四列边界，行内提示不占列。短行只选到行尾，不补空格。

`assist.select_columns((row, col), (row2, col2), folds=map)` 按折叠快照的可见行选择，行列从零计，隐藏行保持不变。普通编辑区显示完整源码，省略 `folds` 时按源码行选择。

## 辅助线与改动条

挂载前调用 `assist.guides(blanks~, indent_guides~, tab_stops~, rulers~, changes~)`，各项回调均可按需响应式切换：

- `blanks` 返回 `Hidden`（默认）、`Selection` 或 `All`，用场景线条为空格画居中圆点、为制表符画右向箭头，组字时隐藏，每场至多绘制 1,024 处，不进入文本、选区、剪贴板或无障碍读屏。
- `indent_guides` 按 `tab_stops`（默认 4，限制在 1–16）绘制缩进参考线，跨越空行，加粗并提亮光标所在块的包围线，兼容制表符、软换行、行间视图与折叠导航器。
- `rulers` 按列号（1–10000）绘制纵向列标尺，宽字符按两列等宽字距对齐，跟随字号、DPI 与 `zoom_pan` 缩放，并在行间视图处断开。
- `changes` 接受 `NoChanges`、`BaseText(base)`（调用 `@diff.compare`，长文本在键入后延后 140 毫秒更新）或应用提供的 `LineRanges(ranges)`。行号左侧与右侧滚动边概览条用满足明暗主题对比度的颜色和不同形状区分新增（实线）、修改（虚线）与删除（横杠），概览条同时显示查找命中与诊断标记，点击行号旁或概览条、以及在概览条按上下键或 Home/End 均可跳到对应改动行。
