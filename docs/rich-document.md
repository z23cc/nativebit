# 富文本文档模型

`z23cc/nativebit/richdoc` 提供富文本编辑器的文档、命令、撤销记录和文件格式。它是纯逻辑包，不依赖引擎、Signal 和宿主，四个后端行为相同，也可以在服务端或测试里单独使用。界面控件尚未提供，接口以 [pkg.generated.mbti](../packages/nativebit/richdoc/pkg.generated.mbti) 为准。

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

链接只能是 `http`、`https`、`mailto` 或相对地址，`Link::new` 对其他地址返回 `None`。

## 命令与更新

`editor.run(command, at_ms~)` 对当前选区执行一个命令。`editor.can(command)` 判断命令现在是否有效，可用来禁用工具栏按钮，`editor.style()` 返回工具栏应显示的样式。没有可做的事时 `run` 返回 `None`，文档保持不变。

有变化时返回 `Update`，视图按以下顺序更新：

1. 依次应用 `splices`，每项是起始行、删除行数和插入行数，与 `VarListEdit::Splice` 一致。
2. 重建新插入的行和 `changed` 里的行。
3. 更新 `context` 范围内各行的列表标记和序号。

`edits` 是发给协作者的改动，`selection` 是新的选区。

输入文字时，下列 Markdown 写法会立即转换。撤销一次可以恢复成原来的字符。

| 位置 | 写法 |
|---|---|
| 段首，输入空格后生效 | `#` 到 `######`、`-`、`*`、`+`、`1.`、`[ ]`、`[x]`、`>`、`***` |
| 单独一段 | `---` 生成分割线，```` ``` ```` 或 ```` ```语言 ```` 后按空格或回车生成代码块 |
| 文字中 | `**粗体**`、`*斜体*`、`~~删除线~~`、`==高亮==`、`` `代码` ``、`[文字](地址)`、`![说明](地址)` |

### 输入法

输入法组字时调用 `compose(text, caret=(start, end), at_ms~)`，确认时调用 `commit(text, at_ms~)`，放弃时调用 `cancel()`。整次组字是一个撤销步骤，`cancel` 会恢复被替换的文字。`composition()` 返回下划线的范围。

### 撤销与协作

连续输入合并为一步，停顿超过 500 毫秒后开始新的一步，最多保留 200 步。

收到协作者的改动后调用 `apply_remote(edits)`。这些改动不进入本地撤销记录，本地记录会随之移位，原位置已不存在的步骤会丢弃，因此撤销只收回自己的操作。改动须针对当前文档，多个协作者之间的先后顺序由应用或服务端决定。共享同一文档的每个编辑器都要向 `Editor::new` 传入不同的 `site`，避免新块编号重复。

## 读写格式

| 格式 | 写出 | 读入 | 保留的内容 |
|---|---|---|---|
| JSON | `write_json` | `read_json` | 全部，包括编号。用它保存文档 |
| 改动的 JSON | `write_edits` | `read_edits` | 全部，用来发给协作者 |
| HTML | `write_html` | `read_html` | 除编号和[少数图片地址](#html)外的全部，适合剪贴板 |
| Markdown | `write_markdown` | `read_markdown` | 见下文 |
| 纯文本 | `write_text` | `read_text` | 文字、列表标记和引用标记。读入时每行是一个段落 |

写出 HTML、Markdown 和纯文本时传入片段：`editor.copy()` 是选中的内容，`document.to_slice()` 是整个文档。粘贴时用读取结果的 `to_slice()`：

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

来自其他应用的第一段文字会接在光标所在的段落里。从本编辑器复制的内容经过 HTML 后，粘贴结果与直接粘贴 `editor.copy()` 相同。

### 大小限制

- HTML、Markdown 和纯文本默认最多读入 200 万个 UTF-16 单元和 2 万个块，超出时保留开头，并把 `cut` 设为 `true`。可以用 `max_units` 和 `max_blocks` 修改。
- JSON 默认没有大小限制，`write_json` 和 `write_edits` 写出的内容都能读回。**读取来自陌生人的 JSON 时请自己设限**，例如 `read_json(text, max_units=2000000, max_blocks=20000)`。超出时抛出 `TooLarge`，不会只打开半个文档。
- JSON 格式不对、版本不认识或编号重复时抛出 `Invalid`，说明里有出错的位置。

### HTML

`read_html` 可以直接读取来自网页的内容：

- 脚本、样式表、框架和隐藏的元素连同内容一起丢弃。
- 网页里的相对链接和不允许的链接只留下文字。图片只接受 `http` 和 `https` 地址，其他图片换成说明文字。`write_html` 写出的相对地址可以读回，`data:` 等其他地址的图片不行。
- 同一个超长地址被大量文字引用时，超出限额的部分只留下文字，避免文档膨胀。Markdown 也是如此。
- `Custom` 块和提及默认只留下文字，因为网页可以伪造其中的内容。只对应用核对过、能安全使用的内容让 `allow` 返回 `true`。
- 表格的每一行变成一个段落，单元格之间是制表符。单元格里的多个段落会连成一行，所以用表格排版的邮件粘贴后可能只有一段。
- 灰色和黑白的文字颜色会忽略，这样粘贴的文字能适应深色主题。

读入时最多同时打开 128 层元素，更深的元素只留下内容。Word 的列表是带符号的段落，读入后仍是段落。

### Markdown

Markdown 没有下划线、颜色、高亮和图片尺寸，写出时会丢失。另外：

- 提及和自定义块写成文字，空段落消失。
- `H3` 到 `H6` 和行内代码里的换行变成空格。
- 相邻且起始序号相同的两个列表会合并。只有 `[ ]` 或 `[x]` 的列表项会读成任务。
- 代码语言只保留一个词。

读入的表格是 `kind` 为 `markdown_table` 的 `Custom` 块，不能在编辑器里修改单元格，写出时还原为同一张表格。

## 性能

在 Apple 芯片的 Mac 上用 `native` 发布构建测量，文档有 1 万个块、约 100 万字。

| 操作 | 耗时 |
|---|---|
| 按键输入、退格 | 约 1.2 微秒 |
| 在文档开头按回车 | 16 微秒 |
| 粘贴 1000 个块，撤销 | 0.2 毫秒，0.08 毫秒 |
| 全选后加斜体，或全部变成列表 | 8.5 毫秒 |
| Markdown 写出，读入 | 16 毫秒，13 毫秒 |
| HTML 写出，读入 | 6 毫秒，19 毫秒 |
| JSON 写出，读入 | 9 毫秒，14 毫秒 |
