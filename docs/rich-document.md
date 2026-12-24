# 富文本文档模型

`z23cc/nativebit/richdoc` 提供富文本编辑器的文档、命令、撤销记录和文件格式。它是纯逻辑包，不依赖引擎、Signal 和宿主，四个后端行为相同，也可以在服务端或测试里单独使用。界面控件是 [`Ui::rich_editor`](rich-editor.md)，接口以 [pkg.generated.mbti](../packages/nativebit/richdoc/pkg.generated.mbti) 为准。

```moonbit
using @richdoc {type Document, type Editor}

let editor = Editor::new(Document::new([]))
editor.insert("周报", at_ms=now) |> ignore
editor.run(SetKind(Heading(H1)), at_ms=now) |> ignore
editor.run(Enter, at_ms=now) |> ignore
editor.insert("进展顺利", at_ms=now) |> ignore

let saved = @richdoc.write_json(editor.document())
let opened = Editor::new(@richdoc.read_json(saved))
```

`at_ms` 是调用方的时钟，单位为毫秒，只用来判断两次输入是否属于同一个撤销步骤。

## 文档

文档是一列块，每个块有一个 `UInt64` 编号。编辑其他块时编号不变，视图可以用它对应界面行。

| 块 | 内容 |
|---|---|
| `Paragraph`、`Heading` | 带样式的文字，标题有 `H1` 到 `H6` |
| `Code` | 语言和纯文本 |
| `Divider`、`Picture` | 分割线和单独成行的图片 |
| `Custom` | 应用自己的块。`kind` 是种类，`data` 由应用解释，`text` 在只有文字的地方代替它 |

列表和引用不是块，而是块的 `levels`，从外到内最多 32 层。编号相同的 `Item` 或 `Quote` 是同一个列表项或引用，所以一个列表项可以包含多个块。用 `editor.outline(from, to)` 查询每行的序号，以及列表标记是否画在这一行。

文字可以加粗、斜体、下划线、删除线、行内代码、链接、文字颜色和高亮。颜色分两种：`Tone` 是主题里的颜色名，会随主题变化，`Rgb` 是固定颜色。文字里还可以放图片和提及（`Mention`），它们在文档里各占一个位置。绘制时用 `editor.shown(id)` 取得显示文字，再用 `from_source` 和 `to_source` 换算光标位置。

链接只能是 `http`、`https`、`mailto` 或相对地址，`Link::new` 对其他地址返回 `None`。输入、粘贴、读取文件和写出 HTML 都用这条规则。应用可以在启动时用 `allow_scheme("myapp")` 增加自己的协议，对整个进程有效。`javascript`、`vbscript`、`data` 和 `blob` 始终不允许。图片只能是 `http`、`https` 或相对地址，`Picture::new` 会清空其他地址，保留说明文字。图片的宽和高是 1 到 100000，超出范围时视为没有指定。

选区和光标总在完整的字符之间。传入的位置落在表情或组合字符内部时，会移到字符边界。

## 命令与更新

`editor.run(command, at_ms~)` 对当前选区执行一个命令。`editor.can(command)` 判断命令现在是否有效，可用来禁用工具栏按钮，`editor.style()` 返回工具栏应显示的样式。没有可做的事时 `run` 返回 `None`，文档保持不变。`editor.lock(true)` 之后，本地的修改都会被拒绝，选择、复制和协作者的改动不受影响。

有变化时返回 `Update`，视图按以下顺序更新：

1. 依次应用 `splices`，每项是起始行、删除行数和插入行数，与 `VarListEdit::Splice` 一致。
2. 重建新插入的行和 `changed` 里的行。
3. 更新 `context` 范围内各行的列表标记和序号。

`edits` 是发给协作者的改动，`selection` 是新的选区。

输入网址或邮箱后按空格或回车，它变成链接。`Link::of_address(text)` 判断一段文字是否正好是一个地址。

输入文字时，下列 Markdown 写法会立即转换。撤销一次可以恢复成原来的字符。

| 位置 | 写法 |
|---|---|
| 段首，输入空格后生效 | `#` 到 `######`、`-`、`*`、`+`、`1.`、`[ ]`、`[x]`、`>`、`***` |
| 单独一段 | `---` 生成分割线，```` ``` ```` 或 ```` ```语言 ```` 后按空格或回车生成代码块 |
| 文字中 | `**粗体**`、`*斜体*`、`~~删除线~~`、`==高亮==`、`` `代码` ``、`[文字](地址)`、`![说明](地址)` |

### 输入法

输入法组字时调用 `compose(text, caret=(start, end), at_ms~)`，确认时调用 `commit(text, at_ms~)`，放弃时调用 `cancel()`。整次组字是一个撤销步骤，`cancel` 会恢复被替换的文字，不影响之前的撤销和重做记录。`composition()` 返回下划线的范围。

协作者在组字文字里输入，或删掉其中一部分时，组字随即结束，现有文字留在文档里，算作一次输入。这时 `apply_remote` 返回的 `Update` 里 `composition_ended` 为 `true`，视图要通知系统输入法丢弃正在组字的内容。协作者在别处的改动只会让组字位置随之移动。

### 撤销与协作

连续输入合并为一步，停顿超过 500 毫秒后开始新的一步，最多保留 200 步。

收到协作者的改动后调用 `apply_remote(edits)`。这些改动不进入本地撤销记录，撤销和重做只收回自己的操作：

- 协作者写的文字会留下，协作者删掉的文字不会恢复。
- 双方改了同一段文字的样式或同一个块的类型时，保留协作者的版本。
- 双方把同一个块移到不同位置时，以协作者的位置为准，本地那一步作废。

每个改动都带有它要删除的内容。只要有一项与当前文档不符，`apply_remote` 就返回 `None`，整批改动都不生效。只插入内容的改动没有可核对的内容，位置过时也无法发现，所以**改动的先后顺序由应用或服务端保证**，所有编辑器要按同一顺序应用。

共享同一文档的每个编辑器都要向 `Editor::new` 传入不同的 `site`，避免新块编号重复。一个 `site` 可以分配约 43 亿个编号，用完后需要新编号的命令不再生效。

## 读写格式

| 格式 | 写出 | 读入 | 保留的内容 |
|---|---|---|---|
| JSON | `write_json` | `read_json` | 全部，包括编号。用它保存文档 |
| 改动的 JSON | `write_edits` | `read_edits` | 全部，用来发给协作者 |
| HTML | `write_html` | `read_html` | 除编号外的全部，适合剪贴板 |
| Markdown | `write_markdown` | `read_markdown` | 见下文 |
| 纯文本 | `write_text` | `read_text` | 文字、列表标记和引用标记。读入时每行是一个段落 |

写出 HTML、Markdown 和纯文本时传入片段：`editor.copy()` 是选中的内容，选中整个块时带上它的标题级别、列表和引用，`document.to_slice()` 是整个文档。粘贴时用读取结果的 `to_slice()`：

```moonbit
let read = @richdoc.read_html(html, allow=claim => {
  match claim {
    Mention(who) => who.kind == "user" && is_known(who.id)
    Custom(block) => block.kind == "chart"
  }
})
editor.run(Paste(read.to_slice()), at_ms=now) |> ignore
if read.cut {
  // 告诉用户内容太长，只粘贴了开头。
}
```

来自其他应用的第一段文字，以及单独一个文字块，会接在光标所在的段落里。粘贴多个块时，光标后面的文字接在最后一个块的末尾。最后是表格行、代码块、图片或分隔线时，这些文字留在单独的块里。在编辑器里选中的都是完整的块时也是这样。从本编辑器复制的内容经过 HTML 后，粘贴结果与直接粘贴 `editor.copy()` 相同。

### 大小限制

- HTML、Markdown 和纯文本默认最多读入 200 万个 UTF-16 单元和 2 万个块，超出时保留开头，并把 `cut` 设为 `true`。可以用 `max_units` 和 `max_blocks` 修改。
- HTML 的一个块里最多有 4000 处样式变化，超出时在那里截断，也把 `cut` 设为 `true`。
- JSON 默认没有大小限制，`write_json` 和 `write_edits` 写出的内容都能读回。**读取来自陌生人的 JSON 时请自己设限**，例如 `read_json(text, max_units=2000000, max_blocks=20000)`。超出时抛出 `TooLarge`，不会只打开半个文档。
- JSON 格式不对、版本不认识或编号重复时抛出 `Invalid`，说明里有出错的位置。

### HTML

`read_html` 可以直接读取来自网页的内容：

- 脚本、样式表和框架连同内容一起丢弃。带 `hidden` 属性，或行内样式是 `display: none`、`visibility: hidden` 的元素也是如此。样式表里的隐藏规则不会识别。
- 网页里的相对链接和不允许的链接只留下文字。图片只接受 `http` 和 `https` 地址，其他图片换成说明文字。`write_html` 写出的相对地址可以读回。
- 同一个超长地址被大量文字引用时，超出限额的部分只留下文字，避免文档膨胀。Markdown 也是如此。
- `Custom` 块和提及默认只留下文字，因为网页可以伪造其中的内容。只对应用核对过、能安全使用的内容让 `allow` 返回 `true`。
- 表格的每一行变成一个段落，单元格之间是制表符。单元格里的多个段落会连成一行，所以用表格排版的邮件粘贴后可能只有一段。
- VS Code 复制的代码读成一个代码块，没有语言。
- 灰色和黑白的文字颜色会忽略，这样粘贴的文字能适应深色主题。

读入时最多同时打开 128 层元素，更深的元素只留下内容。Word 的列表是带符号的段落，读入后仍是段落。

### Markdown

Markdown 没有下划线、颜色、高亮和图片尺寸，写出时会丢失。另外：

- 提及和自定义块写成文字，空段落消失。
- `H3` 到 `H6` 和行内代码里的换行变成空格，段落末尾的换行消失。
- 段落里只有一张图片时，读回后是单独成行的图片。
- 样式在单词中间变化，而 Markdown 无法表达时，这个单词只保留贯穿整个单词的样式。文字不会改变。
- 相邻且起始序号相同的两个列表会合并。只有 `[ ]` 或 `[x]` 的列表项会读成任务。
- 代码语言只保留一个词。

读入的表格是 `kind` 为 `"markdown-table"`（常量 `@richdoc.markdown_table`）的 `Custom` 块，不能在编辑器里修改单元格，写出时还原为同一张表格。

## 性能

在 Apple 芯片的 Mac 上用 `native` 发布构建测量，文档有 1 万个块、约 100 万字，每个块里有粗体和链接。

| 操作 | 耗时 |
|---|---|
| 按键输入、退格 | 约 1.5 微秒 |
| 在文档开头按回车 | 第一次 0.08 毫秒，连续时每次 17 微秒 |
| 粘贴 1000 个块，撤销 | 0.2 毫秒，0.13 毫秒 |
| 全选后加斜体，或全部变成列表 | 11 毫秒 |
| Markdown 写出，读入 | 40 毫秒，16 毫秒 |
| HTML 写出，读入 | 9 毫秒，18 毫秒 |
| JSON 写出，读入 | 11 毫秒，18 毫秒 |

协作者的每次改动都要经过本地撤销记录里的每一步，耗时与这些步骤改动的块数之和成正比。例如 8000 个块全选改样式后，协作者每次按键约需 5 到 9 毫秒；连续这样改 10 次后约需 90 毫秒，50 次后约需 0.5 秒。
