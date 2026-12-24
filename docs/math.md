# 数学公式

`z23cc/nativebit/math` 把 TeX 公式排成数学排版，画在画布上。它自带一套数学字体，不依赖系统字体和浏览器，三个宿主的结果相同。

给[文本视图](text-view.md)传入 `math` 即可显示 Markdown 里的公式：

```moonbit
ui.text_view(
  sc,
  parent,
  50UL,
  () => Growing(answer.get()),
  math=@math.markdown(),
)
|> ignore
```

标准库也有一个别名为 `@math` 的包。两个都要用时，在 `moon.pkg` 里另取别名，例如 `"z23cc/nativebit/math" @tex`。

`apps/catalog` 的“Text view”页有示例。

## 写法

| 写法 | 结果 |
|---|---|
| `$$…$$`、`\[…\]` | 公式单独成行并居中，可以跨行书写，也可以写在段落中间 |
| `$…$`、`\(…\)` | 行内公式，与所在行的文字对齐基线 |

- `$` 与公式之间不能有空格，前面不能是字母或数字，后面不能是数字，所以“$5 到 $10”仍是普通文字。`\$` 总是普通的美元符号。
- 跨行公式的 `$$` 和 `\[` 写在行首，公式里以 `-`、`=`、`>` 或 `#` 开头的行才不会变成列表、标题或引用。公式里不能有空行。
- `\[` 不在行首时，后面要有空格，否则是转义的方括号。
- 代码里的 `$` 不受影响。公式里的 `_`、`*` 和 `\` 不按 Markdown 解释。
- 标题、表格单元格和链接里的公式都留在行内，写成 `$$…$$` 也一样，只是按独立公式的样式排版。

行内公式不拆开，换行规则与一个字母相同，后面的逗号和句号跟着它。比所在行高的公式只把这一行撑高。比视图宽的显示源码，视图变宽后再换回公式。表格的列至少和里面的公式一样宽。链接里的公式使用链接的颜色，没有下划线。

流式文本里，公式在结束标记到达之前显示源码，到达后换成公式，只变化一次。以 `$` 结束的公式要再等一个字符，因为后面若是数字就不算公式。

## 支持的 TeX

| 类别 | 命令 |
|---|---|
| 分数与根号 | `\frac` `\dfrac` `\tfrac` `\cfrac` `\binom` `\sqrt[n]{x}` |
| 上下标与极限 | `^` `_` `'` `\limits` `\nolimits` `\overset` `\underset` `\stackrel` `\substack` |
| 大运算符 | `\sum` `\prod` `\int` `\iint` `\oint` `\bigcup` 等，`\lim` `\max` `\sin` 等函数名，`\operatorname` |
| 括号 | `\left` `\middle` `\right`，`\big` 到 `\Bigg` |
| 矩阵与对齐 | `matrix` `pmatrix` `bmatrix` `Bmatrix` `vmatrix` `Vmatrix` `smallmatrix` `array` `cases` `dcases` `rcases` `aligned` `align` `alignedat` `split` `gathered` `gather` `equation` |
| 重音与线 | `\hat` `\widehat` `\bar` `\vec` `\dot` `\tilde` 等，`\overline` `\underline` `\overbrace` `\underbrace` `\boxed` `\not` |
| 字体 | `\mathrm` `\mathit` `\mathbf` `\boldsymbol` `\bm` `\mathbb` `\mathcal` `\mathscr` `\mathfrak` |
| 文字 | `\text` `\textbf` `\textit` `\mbox`，里面可以再写 `$…$` |
| 间距与字号 | `\,` `\:` `\;` `\!` `\quad` `\qquad` `\hspace`，`\displaystyle` `\textstyle` |

希腊字母、关系、箭头、集合与逻辑符号的完整列表见 [parse.mbt](../packages/nativebit/math/parse.mbt)。

不支持 `\mathsf`、`\mathtt`、颜色、`\tag`、`\phantom`、带文字的长箭头和 `\newcommand`。`\boldsymbol` 的字母是直立的粗体。

字体里没有的字符，例如 `\text{转化率}` 里的中文，由宿主用界面字体绘制，尺寸和正文相同。

### 无法显示的公式

公式要么完整显示，要么整个显示源码，不会缺一部分。含有不支持的命令、括号不配对，或者超过以下上限时显示源码：

| 上限 | 数值 |
|---|---|
| 长度 | 4,000 个字符 |
| 嵌套 | 约 40 层括号 |
| 矩阵与对齐的单元格 | 1,000 个 |
| 字形与线条 | 6,000 个，伸长的括号由多个字形拼成 |
| 排版后的大小 | 宽和高各 150 em，面积 3,000 em² |
| 显示时的大小 | 宽和高各 1,600 pt，面积 800,000 pt² |

中文等由宿主绘制的文字，判断是否超过上限时按每个字符 1.4 em 计算。行内公式在视图里放不放得下，由实际宽度决定。

## 选择、复制与无障碍

- 公式在选区里是一个字符，要么全选，要么不选。视图变宽或变窄，公式与源码互换时，选区不变。
- 复制得到带标记的 TeX 原文，例如 `$$x^2$$`。
- 辅助技术把单独成行的公式读作图片，名称是 TeX 原文，不含两侧的标记。行内公式的 TeX 是所在段落、单元格或链接名称的一部分。
- 单独成行的公式比视图宽时横向滚动，操作方式与宽表格相同。

## 单独使用

`@math.formula` 在任意位置放一个公式。TeX 无法显示时，它显示源码。

```moonbit
@math.formula(ui, sc, parent, "e^{i\\pi} + 1 = 0", size=20.0) |> ignore
```

需要自己绘制时，`@math.typeset` 返回排好的 `Formula`，`Formula::path` 给出[矢量路径](vector.md)。公式里的中文等文字不在路径里，它们的内容和位置在 `Formula::words`，宽度由 `measure` 参数提供。`Formula::left` 和 `Formula::right` 是笔画超出两侧的距离，画布要留出这部分。

每个公式占一块画布，颜色随主题变化。画布滚出屏幕后交还表面，长文档里不会累积。

系统内存不足、宿主拒绝创建表面时，公式的位置是空白，不会退回源码。复制和辅助技术不受影响。

## 体积

没有引用 `math` 包的应用不链接它，也不链接字体。字体数据是 107 KB，压缩后约 70 KB。

## 字体与许可

字形取自 [STIX Two Math](https://github.com/stipub/stixfonts) v2.13 b171，只保留支持的字符，改名为 NativeBit Math，按 [SIL Open Font License 1.1](../packages/nativebit/math/LICENSE-OFL) 分发。分发应用时附上这份许可。

`scripts/generate_math_font.py` 从固定版本的字体生成 [pack.mbt](../packages/nativebit/math/pack.mbt)，需要 fontTools：

```sh
python3 scripts/generate_math_font.py
```

它下载并核对这个版本的字体，`--source 目录` 改用已经下载的文件。加上 `--check` 时只检查文件是否仍是生成器写出的内容，不联网，也不需要 fontTools。CI 运行这项检查。
