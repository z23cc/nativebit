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
| `family` | `Ui` 是宿主的界面字体，`Mono` 是等宽字体，`App(id)` 是[应用字体](#应用字体) | `Ui` |
| `align` | `Start`、`Center`、`End`，`Start` 固定为左侧 | `Start` |
| `letter_spacing` | 每个字符簇后的额外间距，单位为逻辑点 | `0` |
| `line_height` | 字号的倍数。`0` 使用字体自身的行高 | `0` |
| `max_lines` | 最多显示的视觉行数。负值按 0，超过 65,535 按 65,535。`0` 表示不限制 | `0` |
| `ellipsis` | 在最后一个可见行的末尾显示 `…` | `false` |

- `line_height` 按该行实际出现的最大字号计算，文字在行高内垂直居中。
- 设置 `wrap=false` 时，`ellipsis` 会截短宽度超出文本框的行。
- 换行的文字，行尾空白不算宽度，也不参与对齐，光标停在文本框边缘以内。`wrap=false` 时行尾空白计入宽度，输入框可以滚动到空白后的光标。不换行空格始终计入宽度。
- 可编辑的文本忽略 `max_lines` 和 `ellipsis`，否则光标可能停在看不见的位置。
- 被隐藏的文字不参与点击和光标定位。无障碍树仍提供完整文本。

单行文件名或路径可用 `ui.ellipsized_text(sc, parent, path, Middle, size=14, color=p => p.text_primary)`。布局给出行宽，`Start` 保留末尾，`End` 保留开头，`Middle` 两端都保留，奇数个字素时末尾多一个。三端和测试排版器都按完整字素试排，实际能容纳的数量取决于字体度量。如果连省略号也放不下就显示空串。无障碍名称仍为原文，文本查询对应屏幕上的短串，`is_text_truncated` 只报告排版器另外裁去的文字。需要多行时仍用段落的 `ellipsis`。

直接使用引擎节点时，用 `TextStyle::with_format` 修改已有样式，没有传入的选项保持不变。

### 缩小字号

对无内边距的纯文本节点调用 `ui.driver.fit_text(label, size=24, min_scale=0.6)`。宽度由父布局给出。单行设 `wrap=false`，多行设 `wrap=true` 并给出高度。不要同时限制行数或启用省略号。每次从原字号试排，最多二分 12 次，布局只采用最终字号。下限仍放不下时按下限显示，容器决定是否裁剪。缩放下限应在 (0, 1] 内，无效值不缩放。

### 段落换行

设 `wrap=true`，向 `ui.text` 传 `format=ui.driver.paragraph_format(Justify)`，可将每段除末行外有词间空格的行撑满。标题用 `Balance`，在不增加行数的前提下缩短最长行。可传 `format=@engine.TextFormat::new(weight=Bold)` 设定基本字形。

新增的 `Pretty` 计算整段各行剩余宽度占比的平方和，末行也计入，每多一行再加一分，选择总分最低的断法。`PrettyJustify` 另计词间伸展代价，并在非末行分配多余宽度。两者支持汉字间断行，避开常用的行首闭标点、行尾开标点，按字素断行。单次请求超过 2,000 个 UTF-16 单元时直接由宿主折行。直接使用引擎的应用需用 `virtual_text_port()` 包装排版器以映射汉字间插入的换行符，驱动已代办。穷举匹配 `ParagraphFlow` 的代码需补上这两项。

三端共用同一个断行算法，按各自字体的宽度计算。支持以单个半角空格分词、以换行符分段的纯文本。不同段落的书写方向相反时，保留原分段并由宿主折行。带样式区间、行数限制、省略号、空行、连续空格、超宽单词或没有断行机会的文本沿用宿主折行。原文、选区、光标和复制使用相同的 UTF-16 偏移。

### 静态分栏

`ui.text_columns(sc, parent, key, text, columns=2, gap=16, size=15, color=p => p.text_primary)` 返回和 `ui.selectable` 一样的节点与选区。按栏宽排一遍整段文字，只在实际行间分栏，等高行的余数从第一栏起分配，行高不同时按剩余高度就近分配。按栏从上往下点选、复制或用读屏浏览。原文换行保留，软折行和分栏不会插入换行。

在安装了 `WorkbenchExt` 的窗口中，宽度或字体版本变化会重排，选区随原文移动。最多 16 栏，放不下时自动减少。普通单栏窗口没有安装扩展时照常显示整段。用于等字号的静态短文，格式请勿设置行数上限。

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

`TextRun::new(0, 5).with_underline(Wavy, thickness=1.5, color=p.text_error)` 设置下划线，`with_strikethrough` 设置删除线。两者可独立选 `Solid`、`Dotted`、`Dashed`、`Wavy` 或 `Double`。粗细按逻辑点计，未传、非正或非有限时用字号决定。单段最多绘制 4096 个非连续线段。

设置区间时会复制数组，之后修改原数组不影响段落。

### 行内方框

控件层用 `Ui::styled_text` 的 `runs` 提供区间。下面这个按钮与文字一起换行，仍能接收键盘焦点，隐藏后不能点击。

```moonbit
let text = ui.styled_text(sc, parent, () => "按 \u{FFFC} 确认",
  runs=() => [@engine.TextRun::inline_box(2, 80, 24, 12)],
  size=16, color=p => p.text_primary)
let holder = ui.inline_control(sc, text, () => 2)
ui.button(sc, holder, 11UL, () => "确定", confirm) |> ignore
```

`TextRun::inline_box(at, width, ascent, descent)` 在一行文字里留出位置，给图片、提及或公式这样的节点用。文字在 `at` 处放一个 `U+FFFC`，`ascent` 和 `descent` 从基线算起，单位是点：

```moonbit
let text = @signal.NodeHandle::text(sc, scene, 0UL, "见图 \u{FFFC}。")
paragraph.append(text) |> ignore
text.bind_text_runs(() => [@engine.TextRun::inline_box(3, 40.0, 24.0, 6.0)])
let holder = driver.inline_box_place(sc, text, () => 3)
text.append(holder) |> ignore
holder.append(picture) |> ignore
```

`inline_box_place` 返回的节点放进文字节点，不占位置。它随方框移动，与文字一起滚动和裁剪，位置改变时自动刷新。自己摆放节点时，用 `Scene::inline_box_rect` 查询位置。文字或区间改变后，到下一次布局之前没有位置。

- 方框是一个字符：光标停在两侧，选中时选中整个方框，双击也只选中它。换行规则与一个字母相同，后面的逗号和句号跟着它。
- 行高不够时，只有这一行变高。上下各自最多 1,023 点，超出按 1,023 计算。比文本框宽的方框单独占一行并超出边界。
- 方框被 `max_lines` 或 `…` 隐藏时，里面的节点不绘制，不接收输入，不出现在无障碍树中，画布也不占表面。
- 复制和无障碍树里它是 `U+FFFC`，替代文字由使用方提供。
- 方框没有背景、下划线和删除线。变高的行里，光标和选区与整行一样高。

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

## 选择与复制

默认情况下，`Ui::text` 和 `Ui::rich_text` 不能选择。把它们放进 `Ui::selectable` 返回的容器，用户就能跨多个段落选择并复制。

```moonbit
let area = ui.selectable(sc, parent, 40UL, label="Release notes")
ui.text(sc, area.node, () => title.get(), size=20.0, color=p => p.text_primary) |> ignore
ui.rich_text(sc, area.node, () => body.get(), size=15.0, color=p => p.text_primary) |> ignore
```

| 操作 | 结果 |
|---|---|
| 拖动 | 按字符选择。拖过滚动区域的边缘时自动滚动 |
| 双击、三击 | 选中单词、整个自然段，继续拖动时按单词或自然段扩展。自然段到文字里的换行符为止，自动折行不算 |
| Shift+单击 | 从原来的起点选到这里 |
| `⌘A`、`⌘C`（Windows 和 Linux 为 `Ctrl`） | 全选、复制 |
| Shift+左右键 | 终点移动一个字符。带音标的字母、组合表情和国旗各算一个。加 Alt 按单词移动，主修饰键是 Ctrl 时加 Ctrl 也一样 |
| Shift+上下键 | 终点移到屏幕上的上一行或下一行，保持横向位置。并排的单元格和分栏互不跳转 |
| Escape | 清除选区。焦点在弹层内的区域时，先清除选区，再按一次才关闭弹层 |
| 右键 | 打开“复制”和“全选”菜单，需要分层根节点。`menu=false` 关闭菜单 |

键盘操作要求焦点在区域内，单击文字或按 Tab 都可以移入焦点。

单击链接仍会打开它，从链接上开始拖动则是选择，松开时不会打开链接。按钮、输入框等控件里的文字不参与选择，在控件上右键也不会打开区域的菜单，按键同样归控件自己。列表标记之类的装饰文字用 `driver.skip_selection(node)` 排除。触摸屏上拖动是滚动，目前没有长按选择。

区域放进[缩放视口](images.md)后操作不变。键盘移动终点时，视口会平移到终点。

### 选区何时结束

一个窗口只有一个选区，开始新的选区会清除旧的。选区的两端记录文字的 `key` 和 UTF-16 偏移，不记录节点，所以行滚出屏幕后选区仍然有效。

- 文字在末尾增长时，选区保持不变。两端之间的文字可以随意改变。
- 端点之前的文字被改写，或者端点所在的文字被移除时，选区结束。
- 文本框获得焦点，或者按下区域外的空白处时，选区结束。按下区域外的按钮不影响选区，所以工具栏上的“复制”按钮可以使用它。

选区在改变文字或焦点的同一轮更新中结束，不等下一帧。把文字改回去，选区也不会恢复。

`area.region` 提供 `selection`、`has_selection`、`selected_text`、`select`、`select_all`、`copy` 和 `clear`。前两个可以在响应式函数里读取。文本框有焦点时，`select` 返回 `false`。

`region.dragging()` 可在响应式函数中读取，指针结束拖选时变为 false。布局后读取 `region.bounds()` 得到可见选区在窗口中的包围矩形（逻辑点），无可见选区返回 `None`。滚动时用 `on_layout` 重新读取。

### 复制的内容

每段文字占一行，用换行符连接。复制结果取自完整的文字：两端之间被 `…` 或 `max_lines` 隐藏的部分也会复制，`…` 本身不会。选到被截断的行尾，等于选到这一行隐藏部分的末尾。

复制通过宿主的剪贴板命令完成，`on_copy` 收到 `Done`、`Denied` 或 `Unavailable`。

### 图片上的文字层

用 `PositionedBox::new(text, rect, before=" ", angle=0)` 记录扫描件或 PDF 中的一段文字及其页内点坐标。角度是绕左上角顺时针旋转的弧度。`stops` 可传从行进方向起点量到各字素边界的点数，含 0 和宽度。缺省或无效时等分。希伯来文等从右侧起算，混排框只看首个强方向字符，精确双向定位需按方向拆框。

按阅读顺序将数组交给 `PositionedPage::new`，再用 `ui.positioned_text(sc, parent, key, page)` 覆盖在同一父框里的图片上。缩放和旋转施加于父框。空串、非有限或负坐标和非正尺寸的框会跳过。每框开头的 `before` 决定复制时的分隔符，首框省略，含 LF 则另起一行。行键是首个有效框在原数组中的下标加一。页面建好后复用，换页时重建作用域。

文字层只绘制选区和匹配框。用返回的 `region` 选择和复制，双击选词，三击选行。用 `finder.find(query)` 和 `finder.step()` 查找并定位，匹配可以跨同一行的多个框。`on_reveal` 收到匹配行的页内边界。无障碍树按顺序合并整行，最多 64 组，每组使用所含文字框的外接矩形。目录 Labels 页用模拟车票演示，不做文字识别。

### 虚拟列表与自定义排版

虚拟列表只为可见的行创建节点，差异视图和日志也是如此。这类控件直接调用 `SceneDriver::text_region`，用 [TextItems](../packages/nativebit/signal/text_select.mbt) 列出全部文字的顺序、`key`、内容和连接符，再报告当前有哪些节点。全选和复制读取 `TextItems`，不需要创建节点。`TextItems` 的函数应读取保存文字的信号，这样端点所在的文字改变时，选区才能在同一轮更新中结束。

`text_region` 保留节点原有的禁用状态和其他标志，但会占用节点的按键处理（`on_keys`）和拖动处理（`on_drag`），每个节点各只有一个，后注册的替换先注册的。节点自己需要这两者时，应把文字放进单独的容器，在容器上建立区域。

一个节点只有一个区域，再次调用会替换前一个。节点属于其他窗口或已经释放时，返回的区域不起任何作用。

### 无障碍

| 宿主 | 朗读文字 | 选区 |
|---|---|---|
| macOS VoiceOver | 每段文字是独立的静态文本 | 不提供 |
| Windows UIA | 同上 | 不提供 |
| Web ARIA 镜像 | 同上 | 不提供 |

NBAX v7 只为文本框传递选区，所以辅助技术能读到完整文字，但读不到只读文字的选区。全选和复制的快捷键不受影响。

## 智能标点

对普通输入框调用 `ui.enable_smart_punctuation(buffer)`，直引号会按前文和地区转换，连续输入两个或三个连字符、三个点也会替换。字母、数字、闭括号或闭引号后的双空格变为句点和空格。组字和粘贴不触发替换，撤销先退回替换。它与快捷短语共用一个替换回调，请勿用于密码或代码输入框。

富文本编辑器可传 `smart_quotes=locale.smart_quotes()` 给 `RichEditor::new`。代码块、行内代码和段首分隔线保留原样。自定义编辑器可直接调用 `@graphemes.smart_punctuate(before, typed, quotes)`，返回值中的回退长度按 UTF-16 单元计。

## macOS 文本替换

在界面线程调用 `@mac.text_replacements(field)` 为一个普通 `TextBuffer` 开启系统快捷短语。词尾输入空格或常用标点时按原样查找刚输入的词，只有输入过滤器能完整接受替换结果时才展开。快捷短语和分隔符作为一步撤销。不会写入系统词典，也不处理组字、粘贴或 `set_text`。密码框不支持此功能。

可传 `lookup=word => words.get(word)` 代替系统查询，其他平台直接使用 `field.set_replacements(Some(lookup))`。回调只做查询，不改写输入框。`field.set_replacements(None)` 关闭替换。

## 字体顺序和缺字

`@engine.FontFace::families(["Menlo", "Consolas", "DejaVu Sans Mono"])` 返回可选的字体描述。用下面的 `register_font` 注册一个描述，成功后把返回的 `family` 传给段落或片段。按顺序尝试安装的字体，最后交给系统。列表不能为空，名称不含逗号、控制符或保留前缀 `nb-app-`，名称和分隔符合计最多 255 个 UTF-16 单元。不同顺序占用不同的注册槽。用 `ui.driver.set_default_font(family)` 替换本应用共享字体表的界面字体，传 `Ui` 恢复；等宽字体不变。输入法组字期间、没有字体宿主或未注册时返回 false。

对文本节点调用 `ext.on_missing_glyphs(node, text => …)`。桌面在帧被接受后检查实际字形，下一帧布局前交付缺字的整段原文。相同文字仍缺字不重复请求；字体补齐后重新计数。订阅随节点作用域释放。Web Canvas 不暴露字形编号，返回 `Err(Unavailable)`。

桌面用 `@desktop_fonts.installed_families(bus, sc, done)` 在后台读取字体目录，收到系统字体变更通知后重读，到作用域或服务关闭为止。参数为桌面服务队列、作用域和回调。Web 在点击事件中调用 `@web_signal.installed_families(ext, sc, done)`，需接入 `connectFonts`，浏览器可能询问权限，每次只读一次。回调收到 `Ok([(注册名, 显示名), …])` 或 `Err(Unsupported | Denied | Unavailable)`。没有本地化名称时显示注册名。

## 应用字体

macOS 和 Windows 的窗口、macOS 快照以及启用字体的网页可以在挂载时或以后注册字体。每次提交同一字体族的全部字重，加载完成前和失败时保留 `Ui`。例如在[目录第 314 页](../apps/catalog/page_fonts.mbt)中，文字片段读取 `family.get()`。

```moonbit
let family = sc.signal(@engine.FontFamily::Ui)
ui.driver.register_font([
  @engine.FontFace::new(regular),
  @engine.FontFace::new(bold, weight=700),
], done=result => {
  if !sc.is_disposed() && result is Ok(f) { family.set(f) }
})
```

传单个 `FontFace::installed("Helvetica")` 可使用已安装的字体。用 `italic=true` 标记斜体，`weight=100, max_weight=900` 声明可变字体支持的字重范围。相同斜体设置下的范围不能重叠。优先选择相同斜体设置，其次选最近字重，距离相同时选较轻的。注册值可传给段落或片段，画布和 SVG 用同一宿主的 `family.get().outline_name()`。穷举匹配 `FontFamily` 的代码要加上 `App(_)`。

先用 `face.with_settings(features=[("liga", 0U), ("tnum", 1U)], axes=[("wdth", 85), ("GRAD", 50)])` 建立变体，再注册该变体。把返回的字体族传给段落的 `TextStyle::with_family` 或片段的 `RichRun::new`。不同设置有各自的缓存和注册额度，适合复用，不适合逐帧注册。标签是四个可打印的 ASCII 字符，区分大小写，同一组内不能重复。两组合计超过 64 项、标签无效或轴值非有限数时返回 `None`。超出范围的轴值由排版器按字体范围限制，显式 `wght` 优先于自动字重。字体不支持的标签不生效。字距非零时宿主可以关闭连字。

Web 通过私有 `FontFace` 的 `featureSettings` 和 `variationSettings` 描述符设置，没有通用可变轴描述符的 WebKit 只转交 `wdth`、`wght`、`slnt`，忽略 `GRAD`、`opsz` 等其余轴。Canvas 不能给任意系统字体字符串附加这两组设置，须先注册字体。

按需加载时，每页共用一个 `FontSlices`。在绑定前声明互不重叠的闭区间。首次遇到字素的首字符时才请求对应文件，重复出现只请求一次。等待、失败或没有匹配时沿用段落字体。失败后不自动重试。只有实际传给 `runs` 的文字才触发加载，长列表可按可见行调用。

```moonbit
let slices = @signal.FontSlices::new(ui.driver, sc)
slices.add('A', 'Z', done => done(Some(local_bytes()))) |> ignore
slices.add('一', '鿿', @http.font_source(send, sc, url)) |> ignore
ui.styled_text(sc, parent, title, runs=() => slices.runs(title()),
  size=16, color=p => p.text_primary) |> ignore
```

`send` 由 [HTTP 端口](phase7.md) 绑定。自定义加载器在界面线程回调一次，失败传 `None`。作用域销毁后丢弃迟到的结果。

接受 TTF、OTF、WOFF 和 WOFF2。按压缩前后较大的长度计算，单个文件最多 32 MiB，每个应用最多 255 个字面、64 MiB。浏览器按声明的字重范围加载压缩字体，无法预先检查压缩的 fvar 表。文件由应用提供，随包分发时附上字体许可。损坏、格式不支持、描述错误、超过上限、宿主或已安装字体不可用分别返回 `InvalidFont`、`UnsupportedFormat`、`InvalidFace`、`FontLimit`、`Unavailable`。同一应用的窗口共享字体，在输入法组字结束后的帧边界一次发布就绪的字体族。重复请求复用原值。字体只在当前应用有效，关闭应用时释放。确定性回放用界面字体的度量。

Windows 在工作线程上用 DirectWrite 检查文件，通过 `AppContext::poll_dispatch` 接收结果。内存字体需要 Windows 10 1703，可变字重需要 1709 或更新版本。

Web 入口给 `SignalWebEntry::with_surfaces` 或 `SignalWebExtEntry::with_surfaces` 传 `fonts=@web_signal.web_fonts`。页面在 `setup` 中返回下面的适配器，使用 SVG 时再把同一个 `context` 传给 `connectOutlines(context)`，合并两者的 `imports` 和 `dispose`。

```js
import { connectFonts } from "./js/fonts.mjs";
const setup = context => connectFonts(context);
```

浏览器逐帧传输字体，用 Worker 验证文件。内容安全策略需要允许 `worker-src blob:` 和 `font-src blob:`。本机字体按完整名称请求；浏览器拒绝读取或找不到时返回 `Unavailable`。

## 宿主差异

| 宿主 | 界面字体与等宽字体 | 需要注意 |
|---|---|---|
| macOS | 系统字体，Menlo | 等宽字体的 `Medium` 显示为常规字重，`Semibold` 显示为粗体 |
| Windows | Segoe UI，Consolas | 字体没有的字重取最接近的一档 |
| Web | 页面字体，`monospace` | 字重和斜体取决于浏览器找到的字体，缺少时由浏览器合成 |

苹方等中文字体没有斜体，`italic` 对中文可能没有效果。

段落方向由第一个字母决定。macOS 和 Web 逐段判断。DirectWrite 对整个文本只有一个方向，所以 Windows 取全文的第一个字母，只有被截断的行按自己所在的段落判断。

Web 的自动折行只取 Chromium 在网页里允许的位置，中文标点不会落到行首。词典能认出的中文词保持完整，Chromium 会在词中间折行。

Web 只在 `\n` 处强制换行。单独的回车符 `U+000D`，以及 `U+0085`、`U+2028`、`U+2029` 在 macOS 和 Windows 上会结束一行，在 Web 上不会。

Canvas 不提供字形的视觉顺序，所以 Web 宿主自行按方向拆分文本。下面两种情况的光标和矩形是近似值：

- 段落含有 Unicode 双向控制字符，例如 `U+202B` 或 `U+2067`
- 阿拉伯数字 `٠` 到 `٩` 与 `0` 到 `9` 紧挨着出现，中间没有字母

编码细节见 [Web ABI](../platform/web/WEB_ABI.md#21-synchronous-textlayoutport-canvas2d)。

## 体积

没有用到这些选项的应用不会链接带样式的排版代码。只有 `TextFormat::new`、`TextStyle::with_format`、`TextStyle::with_runs` 和 `Scene::set_text_runs` 会引入它。自己编写测试或预览程序时，如果界面全是普通文本，可以用 `DeterministicMetricsShaper::plain()` 代替 `new()`。

自定义宿主只需实现 `TextLayoutPort` 的 `shape_styled` 和 `line_spans`。两者都有默认实现：前者退回普通段落，后者用光标位置得出一个矩形。

## 文字阴影

`driver.bind_text_shadows(title, () => [shade], runs=() => [(run, [glow])])`
给文字节点绑定整段和局部阴影。Signal 会为窗口启用扩展渲染。直接使用引擎时调用
`scene.set_text_shadows(id, [shade], runs=[(run, [glow])])` 并用 `encode_ext` 编码。

`TextRun` 只取 UTF-16 半开区间，按起点排序，不能重叠。按字形簇起点选择阴影。
局部列表替换整段列表，传空列表可去掉这一段的阴影。每处取前四层，第一层在最上。
`Shadow` 的偏移和模糊标准差以点为单位，缩放后每轴偏移最多 16,384 像素，标准差最多
100 像素。忽略扩张和内阴影。阴影受祖先裁剪，不改变布局、读屏文本和点击范围。

每帧最多 4,096 条效果记录，文字蒙版降采样后合计最多 4,194,304 像素，每边最多 8,192
像素。超出预算的阴影略过，正文保留。网页入口给 `startApp` 传入从
`./js/box_effects.mjs` 导入的 `boxEffects`，不传时只显示正文。示例见目录的 Fonts 页。
