# 富文本编辑器

`Ui::rich_editor` 显示并编辑一篇富文本文档：标题、段落、列表、任务、引用、代码、图片和分割线。文档、命令和文件格式来自 [`richdoc` 包](rich-document.md)，`RichEditor` 把它们接到界面。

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

编辑器高度固定，自己滚动，只创建屏幕附近的块。一个 `RichEditor` 同时只能有一个界面。`apps/catalog` 的“Rich editor”页有完整文档、空文档和一万个块的长文档三个示例。

| 参数 | 用途 |
|---|---|
| `label` | 给辅助技术的名称 |
| `placeholder` | 文档为空时显示 |
| `padding` | 滚动区域内部的留白，默认 16 |
| `read_only` | 返回 `true` 时只读 |
| `image` | 按文档里的图片返回 `ImageSource`。文档里的每个 `url` 只问一次，返回 `None` 时显示替代文本 |
| `highlight` | 给代码块着色，返回按顺序排列的文字区间 |
| `keys` | 替换默认快捷键，默认值是 `rich_keys(driver.primary_mod())` |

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

粘贴的内容超出[大小限制](rich-document.md#大小限制)时，整次粘贴不生效，`editor.rejected()` 加一，应用可以据此提示用户。

`editor.on_edits(f)` 在每次本地改动后把改动交给 `f`，用来发给协作者，包括命令、撤销和尚未确认的组字。收到协作者的改动后调用 `editor.apply_remote(edits)`。每个协作者要用不同的 `site` 创建编辑器，顺序要求见[撤销与协作](rich-document.md#撤销与协作)。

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
| Tab，Shift + Tab | 在列表里增加、减少一级。Tab 在代码里输入制表符，在别处移动焦点 |
| Enter，Shift + Enter | 新的一段，段内换行 |

光标左右移动时先走到图片和分割线上，选中整块。这时按退格或 Delete 会删除它。

## 只读

`read_only` 返回 `true` 时可以选择和复制，不能输入、粘贴、撤销或勾选任务。`editor.can` 和 `editor.run` 也会拒绝，只有 `SelectAll` 例外。协作者的改动仍会显示，辅助技术得知内容只读。

切换到只读时，输入法正在组的字原样留在文档里，不再按 Markdown 转换。

## 无障碍

编辑器是一个多行文本框，也是一个 Tab 停留点。系统输入法和辅助技术读到的是光标所在的块，不是整篇文档，光标移到另一个块时内容随之更换。

## 已知限制

- 复制和粘贴只有纯文本，粘贴时每行是一个段落。
- 链接只显示，不能点击打开。
- 触摸屏没有长按选择和选区手柄。
- 代码块整体创建，几千行的代码应使用[代码编辑器](editor.md)。
- 提及所在的行并入代码块后，提及变成普通文字。输入法此时送来的针对它的修改找不到原位置。
- 输入法的更正如果从图片块开始，会当作在光标处输入，原来的文字不会被替换。
