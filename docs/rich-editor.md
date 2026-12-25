# 富文本编辑器

`Ui::rich_editor` 显示并编辑一篇富文本文档：标题、段落、列表、任务、引用、折叠块、表格、代码、图片和分割线。文档、命令和文件格式来自 [`richdoc` 包](rich-document.md)，`RichEditor` 把它们接到界面。

在挂载 `rich_editor` 之前，调用 `ui.spellcheck_rich(sc, editor, port)` 启用[拼写检查](parity.md#拼写检查)，Web 端可传入 `@spelling.dictionary()` 使用应用提供的词典。只检查已挂载的可编辑正文和标题，跳过代码块。选择建议后可撤销。

```moonbit
let editor = @widgets.RichEditor::new(
  ui.driver,
  sc,
  @richdoc.read_markdown(notes).document,
)
ui.rich_editor(
  sc,
  parent,
  60UL,
  editor,
  height=() => 480.0,
  label="Notes",
  placeholder="Write something",
)
|> ignore
```

窗口必须装有 `SurfaceHost`。桌面宿主默认提供。Web 入口要用 `SignalWebEntry::with_surfaces`，否则编辑器是空的，也不报错，接入方法见[图片与画布](images.md#各平台的宿主)。

编辑器自己滚动，只创建屏幕附近的块。高度由 `height` 决定；传入 `max_height` 后，高度随文档从 `height` 增加到 `max_height`，内容减少时再缩回，表格、图片和展开的折叠块都按实际高度计算。`rich_lines(n)` 给出容纳 n 行正文的高度，例如 `height=() => rich_lines(4), max_height=() => rich_lines(12)`，改过 `padding` 时也要传给它。

一个 `RichEditor` 同时只能有一个界面。`apps/catalog` 的“Rich editor”页有完整文档、表格、折叠块、带查找和字数的便笺、空文档和一万个块的长文档六个示例。

| 参数 | 用途 |
|---|---|
| `label` | 给辅助技术的名称 |
| `placeholder` | 文档为空时显示 |
| `padding` | 滚动区域内部的留白，默认 16 |
| `read_only` | 返回 `true` 时只读 |
| `image` | 按文档里的图片返回 `ImageSource`。文档里的每个 `url` 只问一次，返回 `None` 时显示替代文本 |
| `highlight` | 给代码块着色，返回按顺序排列的文字区间 |
| `keys` | 替换默认快捷键，默认值是 `rich_keys(driver.primary_mod())` |
| `on_link` | 用户要打开链接时调用，见[链接](#链接) |

## 命令与工具栏

`run`、`undo` 和 `redo` 修改文档，`select` 移动选区。`can`、`can_undo`、`can_redo`、`style`、`selection` 和 `document` 是响应式读取，可以直接绑定工具栏：

```moonbit
ui.button(
  sc,
  toolbar,
  61UL,
  () => "Bold",
  () => editor.run(Toggle(Bold)) |> ignore,
  enabled=() => editor.can(Toggle(Bold)),
)
|> ignore
```

全部命令见 `@richdoc.Command`。输入 `# `、`- ` 或 `**粗体**` 等 [Markdown 写法](rich-document.md#命令与更新)会立即转换，向 `RichEditor::new` 传入 `input_rules=false` 可关闭。

## 选中文字时的工具条

`Ui::rich_bubble` 在选中的文字上方显示粗体、斜体、下划线、删除线、行内代码和链接按钮。在 `rich_editor` 之后调用：

```moonbit
ui.rich_bubble(sc, 64UL, editor) |> ignore
```

松开鼠标后才显示。选中的是代码块里的文字或图片，以及只读时，都不显示。焦点留在编辑器里。按 Escape 隐藏，选区改变后再显示。

单击链接按钮，或按主键 + K，会打开填写地址的面板。没有选中文字而光标在链接里时，主键 + K 修改这个链接。`example.com` 会补上 `https://`，不允许的地址会提示错误。清空地址再确认，或单击 Remove，会去掉链接。`keys` 里已有主键 + K 时，以 `keys` 为准。

用 [Ui::with_words](language.md) 翻译浮层、按钮和地址错误提示。旧的 `word` 参数已移除。

## 输入时弹出列表

`Ui::rich_menu` 在用户输入指定字符时弹出列表，例如输入 `/` 选择块，输入 `@` 选择人。先调用 `rich_editor`，再为每个字符调用一次 `rich_menu`：

```moonbit
ui.rich_menu(sc, 62UL, editor, '/', "Blocks", query => {
  @widgets.match_entries(@widgets.rich_entries(ui~), query)
})
|> ignore
ui.rich_menu(sc, 63UL, editor, '@', "People", query => {
  people_like(query).map(person => {
    key: person.id,
    label: person.name,
    pick: Run(InsertAtom(Mention({
      kind: "person",
      id: person.id.to_string(),
      label: person.name,
    }))),
  })
})
|> ignore
```

`rich_entries()` 是一组常用的块，可以增删，也可以换成自己的列表。`match_entries` 按用户在字符后面输入的文字筛选和排序。人名等数据要从服务器读取时，在回调里读一个信号，数据到达后列表随之更新，当前选中的一项不变。回调返回空数组时不显示列表。

选中一项后，触发字符和后面的文字被删除，然后执行 `pick`：

- `Run(command)` 执行一条命令，和删除文字合为一步撤销。命令在当前位置不能执行时，只删除文字。
- `Call(f)` 用于编辑器不知道的操作，例如打开对话框。

触发字符在段落开头，或在空格、括号、提及、中文和日文字符后面时有效，所以 `and/or` 和邮箱地址不会弹出列表。代码和链接里不弹出列表。输入法正在组的字不会弹出列表，确认前也不参与筛选，这时也不能选中列表项。

焦点始终留在编辑器里。上、下和 Page Up、Page Down 移动选中项，Enter、Tab 或单击选中。按 Escape、单击别处、移走光标，或别人改动了触发字符后面的文字，都会关闭列表，已输入的文字保留。触发字符滚出视野时列表不显示，滚回来后再显示。

## 表格

`rich_entries()` 里的 Table 插入一个三行三列、带标题行的表格。增删行列、标题行和对齐用 [`Command::Table`](rich-document.md#表格)，由应用放进自己的工具栏或菜单：

```moonbit
ui.button(
  sc,
  toolbar,
  65UL,
  () => "Add row",
  () => editor.run(Table(AddRow(after=true))) |> ignore,
  enabled=() => editor.can(Table(AddRow(after=true))),
)
|> ignore
```

在单元格之间拖动，或按 Shift 加方向键，选中一个矩形。复制、剪切、删除和样式都作用于这些单元格。拖出表格时选中整个表格。

拖动单元格后面的竖线改变列宽，松开时写入文档，算一步撤销。列最窄 48，没有宽度的列平分剩下的位置，每列至少 120。放不下的表格在自己的框里左右滚动。

光标在单元格里时，`rich_menu` 只列出能执行的项，列表和引用作用于整个表格。

## 折叠块

`rich_entries()` 里的 Details 执行 `ToggleDetails`，把选中的块放进一个折叠块，第一个块是摘要。选区已经在折叠块里时，拆开最里面的一个。

单击摘要前的箭头，或按主键 + Enter，展开或收起。展开与否属于界面，不写进文档，不进入撤销记录，也不发给协作者。挂载时可编辑的编辑器全部展开，只读的全部收起，之后切换只读不影响已有的状态。只读时也能展开和收起。

选区的两端总是可见：收起时，里面的光标移到摘要末尾；撤销或命令把光标带进收起的块时，它会展开。跨过收起的块选择时，里面的内容也被选中，复制和删除都包括它们。

## 查找与替换

`RichFind` 在文档里查找和替换，`Ui::rich_find` 是它的查找栏，与代码编辑器的相同：

```moonbit
let find = @widgets.RichFind::new(editor, sc)
ui.rich_find(sc, parent, 62UL, find)
ui.rich_editor(sc, parent, 60UL, editor, height=() => 480.0) |> ignore
```

在编辑器里按主键 + F，或调用 `find.open()`，打开查找栏。在查找框里按 Enter 到下一处，焦点留在查找栏。在查找栏或编辑器里按 Escape 关闭，焦点回到编辑器，当前的匹配保持选中。所有匹配在查找栏打开时高亮，不改动文档。

- 匹配可以跨过样式的边界，但不跨块和单元格，也不包含提及等行内元素或半个字符。正则表达式里的 `^`、`$` 和 `\b` 指块或单元格的边界，不指行内元素的两侧；用了它们时，`.*` 这类能越过行内元素的写法可能漏掉元素旁边的文字。
- 当前的匹配就是文档的选区。它在收起的折叠块里时，折叠块才会展开。
- “替换”先选中一处匹配，再按一次才替换它，并选中下一处。“全部替换”是一个撤销步骤，不展开折叠块。换上的文字使用匹配首字符的样式和链接，文字不变的匹配保持原样。正则表达式的替换文字里可以用 `$1` 到 `$9`。
- 协作者修改文档时，匹配随之更新。输入法组字时不跳转也不替换，只读时不替换。
- 正则表达式有长度和计算量限制，超出时 `find_error()` 为 `Search limit`，没有匹配，换一个查找内容后重新计算。

不需要查找栏时，用 `query_buffer()`、`find_options`、`find_next()`、`replace_all()` 和 `match_count()` 自己做界面。

## 字数

`editor.characters()` 和 `editor.words()` 是响应式读取，可以直接显示在编辑器旁边：

```moonbit
ui.text(sc, parent, () => "\{editor.characters()} characters") |> ignore
```

- 字符按读者看到的计算，一个家庭表情算一个。`characters(utf16=true)` 返回字符串长度，可与服务端的长度限制比较。块内换行和提及等行内元素各算一个字符，块与块、单元格与单元格之间不算。
- 含有字母或数字的一段连续文字算一个词，`don't` 和 `3.14` 各算一个。中文和日文每个字算一个词，与光标按词移动的步子一致。
- 输入法尚未确认的文字也计算在内。

第一次读取时统计整个文档，之后只重新统计改动过的段落或单元格。

`editor.limit(Some(280))` 设置字符数上限，`limit(None)` 取消：

- 输入、命令和全部替换会超过上限时，整个操作不生效。减少字数的操作总是可以。
- 粘贴和拖入的内容截到放得下为止：前面的块完整保留，最后一段文字在完整字符处截断。表格和图片等要么完整放入，要么从它开始都不放入。粘贴到多个单元格的表格不截断，放不下就不粘贴。
- 输入法选字时可以超过上限，确认后去掉末尾多出的字。
- 撤销、重做、协作者的改动和载入的内容不受限制，之后只能减少字数，直到回到上限以内。

超过上限时没有通知。需要提示时，应用自己比较 `editor.characters()` 和上限。

## 保存与协作

`editor.document()` 是响应式读取，任何改动都会通知读它的 effect，包括协作者的改动。`editor.is_composing()` 为 `true` 时文档里有输入法尚未确认的文字，最好等确认后再保存：

```moonbit
sc.effect(() => {
  if !editor.is_composing() {
    save(@richdoc.write_json(editor.document()))
  }
})
```

effect 在每次输入后都会运行，长文档要由应用延迟写盘。

`TextEdited(key)` 与其他文本框相同，只在键盘、输入法和粘贴改动文档后发出。工具栏调用 `run` 和勾选任务不会发出它。输入法组的字在确认时发出一次，不论是用户确认，还是点击、命令或协作者的改动结束了组字。

`editor.on_edits(f)` 在每次本地改动后把改动交给 `f`，用来发给协作者，包括命令、撤销和尚未确认的组字。收到协作者的改动后调用 `editor.apply_remote(edits)`。每个协作者要用不同的 `site` 创建编辑器，顺序要求见[撤销与协作](rich-document.md#撤销与协作)。

## 复制与粘贴

在 `ui.text_input` 或 `ui.rich_editor` 返回的节点上调用 `ui.driver.on_paste_data(field, take)`。按主键 + V 时，桌面依次优先粘贴文件、文字、图片，Web 仅在同时有纯文本和 HTML 时优先粘贴文字，否则优先取 PNG。粘贴图片或文件时，`take` 收到一次 `@signal.ClipData`，由应用决定是否插入。未注册时不读图片或路径。密码框、只读编辑器和组字期间不接收附件。

- `Png(Bytes)` 是一张 PNG。macOS 也把 TIFF、Windows 也把 CF_DIBV5 转成 PNG。只检查 PNG 签名，应用仍需验证内容。
- `Files(Array[String])` 是桌面文件路径列表，不读取文件内容。
- Web 取第一张 PNG。粘贴其他文件时，新增分支 `WebFiles(Array[PasteFile])` 给出 `name`、`mime`、字节数 `size` 和 `key`。在 JS 里用 `startApp` 返回对象的 `takePasteFile(key)` 一次性取得 `File`，再按需读取。最多保留 4096 个未取文件，关闭时清空。

用 `ui.driver.copy_data(Png(bytes), text=address, done)` 复制 PNG，也可用 `Files(paths)` 复制绝对路径。`text` 可省略。`done` 收到 `Done`、`Invalid`、`TooLarge`、`Unsupported` 或 `Denied`。桌面先准备所有格式再替换剪贴板，准备失败保留原内容。系统清空后再报错时无法保证恢复。写入的 PNG 或 UTF-16 路径与附带文字合计不超过 `@signal.MAX_CLIP_BYTES`（64 MiB）。粘贴时图片或 UTF-8 路径列表也有相同上限。

调用 `editor.on_copy_picture(png, done)` 后，单独复制一张图片时向 `png(picture)` 要原图字节，返回 `None` 则照常复制文字和 HTML。Web 需在用户手势中复制，文件写入返回 `Unsupported`。自建入口参照 `templates/counter/web` 的图片和文件导出、`enable_data_copy` 及 `pastePng` 选项。

复制时剪贴板里同时有纯文本和 HTML。在编辑器之间粘贴，块、样式、列表、任务状态和代码语言都不变，只选中一个完整的块时也一样。单独一个块粘贴到已有文字的段落里时，只接入它的文字。只收文字的应用得到的内容与以前相同。

从网页、Google Docs、Notion 和 VS Code 粘贴时，读取规则见 [HTML](rich-document.md#html)。以下情况只粘贴文字，每行是一个段落：

- 用户按了主键 + Shift + V。
- 光标在代码块或行内代码里。空的代码块例外：粘贴以代码块开头的多个块时，它被这些块替换。
- HTML 里没有能用的内容，或超出[大小限制](rich-document.md#大小限制)。

文字也超出限制时，整次粘贴不生效，`editor.rejected()` 加一，应用可以据此提示用户。

粘贴的提及和自定义块默认变成文字，从本编辑器复制的也一样，因为任何网页都能写出相同的 HTML。要保留它们，向 `RichEditor::new` 传入 [`allow`](rich-document.md#读写格式)，核对后返回 `true`。

自己写的 Web 入口要导出 `nb_wb_push_clip` 和 `nb_wb_takes_html`，写法见 `templates/counter/web/main.mbt.in`。缺少其中一个时只能粘贴文字。

## 链接

输入 `https://`、`www.` 开头的地址或邮箱，按空格或回车后变成链接，撤销一次恢复成文字。粘贴一个地址时，选中的文字变成指向它的链接。没有选中文字时，插入以地址为文字的链接。如果复制的内容自带格式，或链接指向别的地址，就照原样粘贴。

编辑器从不自己打开链接。用户按住主键单击链接，或光标在链接里时按 Alt + Enter，编辑器调用 `on_link`，由应用决定怎么做。只读时直接单击即可，指针变成手形。

```moonbit
ui.rich_editor(
  sc,
  parent,
  60UL,
  editor,
  height=() => 480.0,
  on_link=link => ask_to_open(link.url),
)
|> ignore
```

链接的文字可以与地址不同，打开前最好让用户看到 `link.url`。允许的地址见[文档](rich-document.md#文档)。

## 键盘

“主键”在 macOS 上是 Command，在其他平台上是 Ctrl。移动、选择和删除使用各平台自己的按键。`keys` 里的按键优先于平台的含义，编辑器处理过的按键也不再交给浏览器。

| 按键 | 作用 |
|---|---|
| 主键 + Z，主键 + Shift + Z | 撤销，重做。主键是 Ctrl 时，Ctrl + Y 也是重做 |
| 主键 + B、I、U、E | 粗体、斜体、下划线、行内代码 |
| 主键 + Shift + S | 删除线 |
| 主键 + Alt + 0、1、2、3 | 段落、一到三级标题 |
| 主键 + Shift + 7、8、9 | 有序列表、无序列表、任务列表 |
| Alt + Shift + 上、下 | 移动所选的块 |
| Tab，Shift + Tab | 在表格里移到下一个、上一个单元格，在最后一格按 Tab 会加一行。在列表里增加、减少一级。Tab 在代码里输入制表符，在别处移动焦点 |
| Enter，Shift + Enter | 新的一段，段内换行。在单元格里都是换行 |
| 主键 + Shift + V | 粘贴时不带格式 |
| Alt + Enter | 打开光标所在的链接，需要 `on_link` |
| 主键 + Enter | 展开或收起光标所在的折叠块 |
| 主键 + K | 添加或修改链接，需要 `rich_bubble` |
| 主键 + F | 打开查找栏，需要 `rich_find` |

光标左右移动时先走到图片和分割线上，选中整块。这时按退格或 Delete 会删除它。

方向键在单元格之间移动，到了表格边缘就离开表格。那一侧没有别的块时选中整个表格，这时按 Enter 在它后面加一段。

## 只读

`read_only` 返回 `true` 时可以选择和复制，不能输入、粘贴、撤销或勾选任务。`editor.can` 和 `editor.run` 也会拒绝，只有 `SelectAll` 例外。协作者的改动仍会显示，辅助技术得知内容只读。

切换到只读时，输入法正在组的字原样留在文档里，不再按 Markdown 转换。

## 无障碍

编辑器是一个多行文本框，也是一个 Tab 停留点。系统输入法和辅助技术读到的是光标所在的块，不是整篇文档，光标移到另一个块时内容随之更换。表格里读到的是光标所在的单元格。

表格有表格、行、列标题和单元格的角色，以及单元格的行号和列号。只有屏幕附近的行在里面。

折叠块的箭头是一个带展开状态的按钮，名称是摘要的文字，摘要没有文字时是“Details”，用 [Ui::with_words](language.md) 翻译。

`rich_menu` 的列表属于编辑器的文本框。焦点不离开文本框，在 macOS 和 Windows 上，辅助技术得到列表的名称、选中项和选中项的变化。Web 上还做不到，见[已知限制](#已知限制)。

## 已知限制

- Word 桌面版的列表粘贴后是带编号的段落，不是列表。
- 在 Safari 里按主键 + Shift + V 时，浏览器可能先请用户确认，拒绝后不会粘贴。
- 在 Web 上输入时，浏览器的焦点在画布上，不在供辅助技术使用的文本框上，所以屏幕阅读器读不到 `rich_menu` 列表的选中项。焦点在那个文本框里时，输入 `/` 或 `@` 不会弹出列表。
- 触摸屏没有长按选择和选区手柄。
- 代码块整体创建，几千行的代码应使用[代码编辑器](editor.md)。
- 同一段文字里有几千处匹配时，“全部替换”很慢：光标在这段文字里时，2,000 处约 0.3 秒，10,000 处约 10 秒。匹配分散在多个块里时没有这个问题。
- 不能合并单元格，也不能拖动行列改变顺序。列宽没有按键，应用可以用 `SetWidth` 自己提供。
- 提及所在的行并入代码块后，提及变成普通文字。输入法此时送来的针对它的修改找不到原位置。
- 输入法的更正如果从图片块开始，会当作在光标处输入，原来的文字不会被替换。
