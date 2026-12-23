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
| `line_height` | 字号的倍数。`0` 使用字体自身的行高 | `0` |
| `max_lines` | 最多显示的视觉行数。`0` 表示不限制 | `0` |
| `ellipsis` | 在最后一个可见行的末尾显示 `…` | `false` |

- `line_height` 按该行最大的字号计算，文字在行高内垂直居中。
- 设置 `wrap=false` 时，`ellipsis` 会截短宽度超出文本框的行。
- 省略号只落在字符簇边界，不会切开表情或组合字符，前面的空格会去掉。
- 可编辑的文本忽略 `max_lines` 和 `ellipsis`，否则光标可能停在看不见的位置。
- 被隐藏的文字不参与点击和光标定位。无障碍树仍提供完整文本。

直接使用引擎节点时，用 `TextStyle::with_format` 修改已有样式，没有传入的选项保持不变。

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

每个片段可以设置 `color`、`background`、`weight`、`italic`、`family`、`scale`、`underline` 和 `strikethrough`。`scale` 是段落字号的倍数，同一行的不同字号共用一条基线。没有设置的属性取自段落的 `format` 和 `color`。

- 链接可以用 Tab 聚焦，按空格或回车触发。跨行的链接只占一个 Tab 位置，焦点框画在它的第一段上。
- 使用分层根节点（`mount_layered_root`）时，指针移到链接上会显示手形光标。
- 无障碍树在段落之外为每个链接提供一个按钮。NBAX v5 没有链接角色。
- 被 `max_lines` 完全隐藏的链接不接收焦点，也不出现在无障碍树中。

## 样式区间

引擎层用 [TextRun](../packages/nativebit/engine/text_style.mbt) 表示样式区间。`start` 和 `end` 是 UTF-16 偏移，不含 `end`。用 `Scene::set_text_runs` 或 `NodeHandle::bind_text_runs` 设置，代码编辑器、终端和语法高亮也走这条路径。代码段落就是 `family=Mono` 加上只有颜色的区间。

区间需要按位置排序且互不重叠。重叠、超出文本末尾或切开一个代理对的区间会被跳过。

| 修改的属性 | 代价 |
|---|---|
| `background`、`underline`、`strikethrough` | 只重绘 |
| `color` | 沿用已有的行和字形，宿主换发一个形状 ID |
| `weight`、`italic`、`family`、`scale` | 重新排版该段落 |

背景、下划线和删除线由引擎绘制并对齐到像素，三个宿主的位置规则相同。换行处的空格不画背景和线条。

## 查询文本位置

坐标使用视口内的逻辑点，已计入滚动偏移，不含图层动画和弹簧动画。

| 问题 | 接口 |
|---|---|
| 某个点对应哪个文本位置 | `SceneDriver::text_position_at(node, x, y)` |
| 某个位置所在的单词 | `NodeHandle::text_word_at(pos)` |
| 某个位置所在的视觉行 | `NodeHandle::text_line_at(pos)` |
| 一段文字占据哪些矩形 | `SceneDriver::text_range_rects(node, start, end)` |
| 是否有文字被隐藏 | `NodeHandle::is_text_truncated()` |

一段文字跨行时，每行至少返回一个矩形。中英文与阿拉伯文、希伯来文混排时，同一行可能有多个矩形，按从左到右排列。

结果来自最近一次布局。文本改变后、下一次布局前，位置和范围返回 `None`，矩形返回空数组。需要在布局后更新依赖这些结果的节点时，用 `SceneDriver::on_layout` 注册回调，`Ui::rich_text` 就是这样放置链接的。

## 宿主差异

| 宿主 | 界面字体与等宽字体 | 需要注意 |
|---|---|---|
| macOS | 系统字体，Menlo | 等宽字体的 `Medium` 显示为常规字重，`Semibold` 显示为粗体 |
| Windows | Segoe UI，Consolas | 字体没有的字重取最接近的一档 |
| Web | 页面字体，`monospace` | 字重和斜体取决于浏览器找到的字体，缺少时由浏览器合成 |

苹方等中文字体没有斜体，`italic` 对中文可能没有效果。

Canvas 不提供字形的视觉顺序，所以 Web 宿主自行按方向拆分带样式的段落。下面两种情况的光标和矩形是近似值：

- 段落含有 Unicode 双向控制字符，例如 `U+202B` 或 `U+2067`
- 同一行混有两种书写方向，而段落是普通文本，或者只用到对齐、行高、背景、下划线和删除线

编码细节见 [Web ABI](../platform/web/WEB_ABI.md#21-synchronous-textlayoutport-canvas2d)。

## 体积

没有用到这些选项的应用不会链接带样式的排版代码。只有 `TextFormat::new`、`TextStyle::with_format`、`TextStyle::with_runs` 和 `Scene::set_text_runs` 会引入它。自己编写测试或预览程序时，如果界面全是普通文本，可以用 `DeterministicMetricsShaper::plain()` 代替 `new()`。

自定义宿主只需实现 `TextLayoutPort` 的 `shape_styled` 和 `line_spans`。两者都有默认实现：前者退回普通段落，后者用光标位置得出一个矩形。
