# 文本样式

段落可以设置字重、斜体、等宽字体、对齐、行高、最大行数和省略号，也可以给其中一段文字单独设置样式。macOS、Windows 和 Web 使用同一套接口。[示例页面](../examples/text_styles_mac/main.mbt)包含全部样式，在 macOS 上这样运行：

```sh
./scripts/build_macos_host.sh
moon run --target native --release examples/text_styles_mac
```

## 段落格式

`Ui::text` 的 `format` 参数接收一个 [TextFormat](../packages/nativebit/engine/text_style.mbt)，对整段文字生效。

```moonbit
ui.text(
  sc, parent, () => title.get(),
  size=15.0,
  color=p => p.text_primary,
  format=@engine.TextFormat::new(weight=Semibold, max_lines=2, ellipsis=true),
) |> ignore
```

| 选项 | 取值 | 默认值 |
|---|---|---|
| `weight` | `Regular`、`Medium`、`Semibold`、`Bold` | `Regular` |
| `italic` | `Bool` | `false` |
| `family` | `Ui` 是宿主的界面字体，`Mono` 是等宽字体 | `Ui` |
| `align` | `Start`、`Center`、`End`，`Start` 固定为左侧 | `Start` |
| `letter_spacing` | 每个字符簇后的额外间距，单位为逻辑点 | `0` |
| `line_height` | 字号的倍数。`0` 使用字体自身的行高 | `0` |
| `max_lines` | 最多显示的视觉行数。`0` 表示不限制 | `0` |
| `ellipsis` | 在最后一个可见行的末尾显示 `…` | `false` |

- `line_height` 按该行实际出现的最大字号计算，文字在行高内垂直居中。
- 设置 `wrap=false` 时，`ellipsis` 会截短宽度超出文本框的行。
- 可编辑的文本忽略 `max_lines` 和 `ellipsis`，否则光标可能停在看不见的位置。
- 被隐藏的文字不参与点击和光标定位。无障碍树仍提供完整文本。

直接使用引擎节点时，用 `TextStyle::with_format` 修改已有样式，没有传入的选项保持不变。

### 字间距

`TextFormat::new(letter_spacing=1.5)` 设置整段文字。`RichRun::new("标题", letter_spacing=2)` 和 `TextRun::new(0, 2, letter_spacing=2)` 可以覆盖段落值，传入零恢复自然间距。片段的 `scale` 同时缩放字号和间距。

间距加在每个字符簇的阅读方向末尾，从右向左书写时在左边。行尾和省略号也保留间距。组合附标和连在一起的表情内部不加间距。非零间距关闭普通连字。换行、截断、光标、点击、选区、下划线和背景都使用加过间距的宽度。修改间距会重新排版。

阿拉伯文、叙利亚文、西非书面文字（N’Ko）、曼达文、蒙古文和阿德拉姆文等需要连写。引擎为这些文字保留自然间距，三个宿主都不拆开连写的字母。相邻的拉丁文字仍使用指定间距。

Web 对有间距的片段按字符簇绘制。无窗口测试用的模拟排版器只估算宽度，支持常见附标、旗帜、肤色和零宽连接符表情，不模拟完整的双向排版。

### 截断规则

三个宿主按同一套规则截断：

- 保留能与 `…` 一起放进文本框的最长开头，末尾的空格会去掉。截断位置只落在字符簇边界，不会切开表情或组合字符。
- `…` 使用它前面那个字符的字体和字号，并按这个字号检查宽度。
- `…` 位于阅读方向的末尾，从右向左的段落里它在最左边。
- 放不下一个字符加 `…` 时不画 `…`，只保留能放下的文字，至少一个字符簇。
- 宽度为 `0` 表示最窄的文本框，换行的文本每行只有一个字符簇。
- 末尾单独一个换行符后面没有文字，不算被隐藏。

宿主在 `ShapedLine.cut` 里报告每行的状态：`Whole` 是完整的行，`Hidden` 隐藏了文字但没有 `…`，`Dotted` 以 `…` 结尾。`is_text_truncated` 对后两种返回 `true`，所以只设置 `max_lines` 时也能查到截断。

## 混排与链接

`Ui::rich_text` 把多个 [RichRun](../packages/nativebit/widgets/rich_text.mbt) 排成一个段落。`runs` 是响应式函数，读取的信号变化后段落会更新。带 `on_press` 的片段是行内链接，默认使用主题强调色和下划线。

```moonbit
using @widgets {type RichRun}

ui.rich_text(
  sc, parent,
  () => [
    RichRun::new("共 "),
    RichRun::new(count.get().to_string(), weight=Bold),
    RichRun::new(" 处改动，"),
    RichRun::new("查看详情", on_press=() => open_details()),
    RichRun::new("。"),
  ],
  size=15.0,
  color=p => p.text_primary,
) |> ignore
```

每个片段可以设置 `color`、`background`、`weight`、`italic`、`family`、`letter_spacing`、`scale`、`underline` 和 `strikethrough`。`scale` 是段落字号的倍数，同一行的不同字号共用一条基线。没有设置的属性取自段落的 `format` 和 `color`。

- 链接可以用 Tab 聚焦，按空格或回车触发。跨行的链接只占一个 Tab 位置，焦点框画在它的第一段上。
- 使用分层根节点（`mount_layered_root`）时，指针移到链接上会显示手形光标。
- 无障碍树在段落之外单独列出每个链接，角色为链接。只支持 NBAX v5 的宿主读到按钮。
- 被 `max_lines` 完全隐藏的链接不接收焦点，也不出现在无障碍树中。
- `enabled` 返回 `false` 时，链接变成禁用文字的颜色，不接收点击和焦点。`Ui::rich_text` 返回的节点或它外层的节点设置了 `ctrl_disabled` 时，里面的链接同样不接收输入。

段落更新后，链接按身份对应，松开指针时只会执行按下的那个链接。没有 `key` 的链接用范围和文字区分，任何一项改变都算新链接，焦点和未完成的按压随旧链接一起取消。文字或位置会变化的链接应当传入 `key`：

```moonbit
RichRun::new("已选 \{count.get()} 项", key=1UL, on_press=() => open_selection())
```

同一段落里的 `key` 应当互不相同。重复的 `key` 按出现顺序对应。

## 样式区间

引擎层用 [TextRun](../packages/nativebit/engine/text_style.mbt) 表示样式区间。`start` 和 `end` 是 UTF-16 偏移，不含 `end`。用 `Scene::set_text_runs` 或 `NodeHandle::bind_text_runs` 设置，代码编辑器、终端和语法高亮也走这条路径。代码段落就是 `family=Mono` 加上只有颜色的区间，用 `TextStyle::with_family(Mono)` 和 `TextRun::colored(start, end, color)` 构造。结果与 `with_format`、`TextRun::new` 相同，但只用这两个函数的应用不会打包对齐、行高和背景线条的代码。

区间需要按位置排序且互不重叠。重叠、超出文本末尾或切开一个代理对的区间会被跳过。

| 修改的属性 | 代价 |
|---|---|
| `background`、`underline`、`strikethrough` | 只重绘 |
| `color` | 沿用已有的行和字形，宿主换发一个形状 ID |
| `weight`、`italic`、`family`、`letter_spacing`、`scale` | 重新排版该段落 |

背景、下划线和删除线由引擎绘制并对齐到像素，三个宿主的位置规则相同。换行处的空格不画背景和线条。没有设置颜色的区间，线条跟随段落颜色。颜色设为透明时，文字和线条都不显示。

设置区间时会复制数组，之后修改原数组不影响段落。

### 从 `TextSpan` 迁移

| 旧接口 | 新接口 |
|---|---|
| `TextSpan::{ start, end, color }` | `TextRun::colored(start, end, color)` |
| `Scene::set_code_spans(id, Some(spans))` | 样式加上 `with_family(Mono)`，再调用 `Scene::set_text_runs(id, Some(runs))` |
| `NodeHandle::bind_code_spans(f)` | `NodeHandle::bind_text_runs(f)`，`f` 返回数组，没有区间时返回 `[]` |
| `TextLayoutPort::shape_code(text, size, max_w, spans)` | `TextLayoutPort::shape_styled(request)`，字体和区间都在 `StyledText` 里 |
| 宿主函数 `shape_code` | 宿主函数 `shape_styled`，参数见 `StyledText::packed` |

`set_code_spans` 会自动改用等宽字体，`set_text_runs` 不会。`mount_code_field` 和 `CodeEditor` 仍然自己设置等宽字体，只需要把区间类型换成 `TextRun`。

## 查询文本位置

坐标使用视口内的逻辑点，已计入滚动偏移，不含图层动画和弹簧动画。

| 问题 | 接口 |
|---|---|
| 某个点对应哪个文本位置 | `SceneDriver::text_position_at(node, x, y)` |
| 某个位置所在的单词 | `NodeHandle::text_word_at(pos)` |
| 某个位置所在的视觉行 | `NodeHandle::text_line_at(pos)` |
| 一段文字占据哪些矩形 | `SceneDriver::text_range_rects(node, start, end)` |
| 是否有文字被隐藏 | `NodeHandle::is_text_truncated()` |

一段文字跨行时，每行至少返回一个矩形。中英文与阿拉伯文、希伯来文混排时，同一行可能有多个矩形，按从左到右排列。空范围没有矩形。选区、输入法下划线和代码标记使用同一组矩形。

结果来自最近一次布局。文本改变后、下一次布局前，位置和范围返回 `None`，矩形返回空数组。查询另一个窗口的节点时也是这样。

需要更新依赖这些结果的节点时，用 `SceneDriver::on_layout` 注册回调。每次布局后回调收到 `true`，不需要布局的帧里收到 `false`。`Ui::rich_text` 就是这样放置链接的。

## 宿主差异

| 宿主 | 界面字体与等宽字体 | 需要注意 |
|---|---|---|
| macOS | 系统字体，Menlo | 等宽字体的 `Medium` 显示为常规字重，`Semibold` 显示为粗体 |
| Windows | Segoe UI，Consolas | 字体没有的字重取最接近的一档 |
| Web | 页面字体，`monospace` | 字重和斜体取决于浏览器找到的字体，缺少时由浏览器合成 |

苹方等中文字体没有斜体，`italic` 对中文可能没有效果。

段落方向由第一个字母决定。macOS 和 Web 逐段判断。DirectWrite 对整个文本只有一个方向，所以 Windows 取全文的第一个字母，只有被截断的行按自己所在的段落判断。

Web 只在 `\n` 处换行。单独的回车符 `U+000D`，以及 `U+0085`、`U+2028`、`U+2029` 在 macOS 和 Windows 上会结束一行，在 Web 上不会。

Canvas 不提供字形的视觉顺序，所以 Web 宿主自行按方向拆分文本。下面两种情况的光标和矩形是近似值：

- 段落含有 Unicode 双向控制字符，例如 `U+202B` 或 `U+2067`
- 阿拉伯数字 `٠` 到 `٩` 与 `0` 到 `9` 紧挨着出现，中间没有字母

编码细节见 [Web ABI](../platform/web/WEB_ABI.md#21-synchronous-textlayoutport-canvas2d)。

## 体积

没有用到这些选项的应用不会链接带样式的排版代码。只有 `TextFormat::new`、`TextStyle::with_format`、`TextStyle::with_runs` 和 `Scene::set_text_runs` 会引入它。自己编写测试或预览程序时，如果界面全是普通文本，可以用 `DeterministicMetricsShaper::plain()` 代替 `new()`。

自定义宿主只需实现 `TextLayoutPort` 的 `shape_styled` 和 `line_spans`。两者都有默认实现：前者退回普通段落，后者用光标位置得出一个矩形。
