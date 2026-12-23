# 绘图与图表

在 `moon.pkg` 中按需导入 `z23cc/nativebit/graphics`、`z23cc/nativebit/charts`。这两个包都使用 [Signal 画布](images.md) 和 [矢量绘制](vector.md)。桌面宿主会安装像素端口。自己组装宿主时需要给驱动安装 `SurfaceHost`，并走扩展帧流程。

## 一张随数据变化的图

假设 `ui`、`sc`、`parent` 分别是 `@widgets.Ui`、`@signal.Scope` 和父节点。

```moonbit
let counts = sc.signal([12.0, 25.0, 19.0, 34.0])
let day = ["周一", "周二", "周三", "周四"]
let selected : @signal.Signal[Int32?] = sc.signal(None)
@charts.chart(
  ui, sc, parent,
  () => {
    let data = counts.get()
    let value : @charts.Value = i => data.get(i)
    @charts.plot(
      data.length(),
      [@charts.grid(), @charts.mark(Line, value, curve=Natural)],
      format_x=x => day[x.to_int()],
      format_y=y => y.to_int().to_string(),
      tooltip=i => day[i] + "，" + data[i].to_int().to_string() + " 次",
    )
  },
  alt="本周访问量，周四最高",
  height=180,
  on_hover=i => selected.set(i),
) |> ignore
```

应用在闭包中读数据和选项。悬停值只供提示、外部读数等使用。如果在生成图形的闭包里读取 `selected`，应用自己也就把选中行设成了重绘条件。高频更新时，先在闭包中取出同一版数据，取值函数只做索引。它可能被多种图形共用。

想直接用预设时，闭包可以返回 `@charts.line_chart(n, value).describe(tooltip)`。其他预设有 `area_chart`、`bar_chart`、`scatter_chart`、`candlestick_chart`、`heatmap`、`pie_chart`、`radar_chart`、`sankey` 和 `treemap`。它们都返回 `Plot`。`sparkline(ui, sc, parent, () => (n, value), alt~)` 直接挂载无交互的迷你折线。

## 坐标与边界

- 行号从 0 开始。负行数按 0 处理。宽高非正、非有限或扣除轴留白后没有空间，图形和命中区域都为空。`None`、NaN 和无穷值跳过，保留原行号。线和面积连接前后有效点。
- 横轴默认 `point()`，首尾在两端，单行居中。纵轴默认 `linear()`，低值在下。显式 `domain=(a,b)` 取两者的最小、最大值，方向由 `reverse=true` 控制。自动范围取各图形端点的并集，包括面积和条形的基线。没有有效数据或显式范围无效时用 0 到 1。上下限相等时取中点，只标一个值。
- 自动线性轴按可用长度选择刻度，间隔为 1、2、5 乘以 10 的整数次幂，范围向外取整到完整刻度。例如 170 点高的轴会把 0 到 96 扩展为 0 到 100，每 20 标一次。非恒定的小图至少保留两个刻度，显式范围保持原值。用 `secondary=true` 把系列放在右轴，配合 `y2`、`format_y2`。两条数值纵轴均自动取范围时，默认向外扩展到同样多的整步。两侧都包含零且方向相同时对齐零线。要独立计算，用 `align_ticks=false`。
- `band(categories=names, inner=0.2, outer=0.1, max_width=48)` 按名称顺序布置分区。取值函数传类别下标。省略类别时每行一个区。内外间距用步长的比例，宽度上限用点。横条用 `x=@charts.linear(), y=@charts.band()`，从上到下排。
- `format_x`、`format_y`、`format_y2` 接收刻度值。省略时只显示显式类别名。`label` 给数据点加文字。标签使用普通文本节点，空间不足时跳过冲突位置并裁剪超长文本。建议短写单位，把全文放进提示。每张图最多显示 100 个标签。
- 在预设上用 `p.describe(i => details[i], label=i => names[i])` 分开指定完整提示和短名称。矩形树图在叶子内根据底色选黑字或白字，桑基图在节点旁标名，雷达图在辐条末端外标名。这三类名称按 11 点字号保守估算宽度，放不下或与已有标签重叠时省略，完整提示和辅助功能值仍可用。

## 组合图形

`plot(n, marks)` 按数组顺序叠放图形。每个 `mark(kind, value)` 可以指定 `x`、`color` 等取值函数。`grid()` 跟随主数值轴。下表的角度均为弧度。

| 图形 | 用法 |
| --- | --- |
| Line、Area | `curve` 选 Linear、Natural 或 Step。面积的 `base` 默认是零，传逐行函数可画区间。 |
| Bar、Rule | 起点是 `base`，终点是 `value`。条形默认并排，同一轴上同名 `stack` 从零分别累加正负值。`radius` 控制圆角。蜡烛图用高低线叠开收盘区间。 |
| Dot、Cell | 点半径按行给出，非正值跳过。格子取两个分类轴，热图另传归一化强度，超出 0 到 1 的部分取端点。 |
| Pie(hole)、Arc(start,end,hole) | 从正上方顺时针。内孔用半径比例。饼图只分配正值，圆弧用一行承载，最多一圈。 |
| RadialGrid(levels)、RadialLine(maximum) | 各行等分一圈，从正上方开始。半径按数值除以正上限，限制在 0 到 1。 |
| Sankey(links) | 每行一个节点。边为 `{source,target,value}`。忽略无效下标、自环和非正或非有限的流量。有环时不画。按最长路径分列，节点高度取入流和出流的较大者。只有节点响应悬停。 |
| Treemap(parent) | 父行由函数返回。无父行或下标越界时放顶层。每层交替横纵切分，面积只由正权重叶子决定。循环引用的分支不参与布局。 |

`categorical(i, dark~)` 提供八种循环色，`sequential(t, dark~)` 用明度变化表示强度。默认配色按主题表面色选择。受控图例用 `legend`，在 `visible` 中读信号，在 `toggle` 中更新它，生成图形时按同一信号决定是否加入系列。色块和文字组成同一个开关，点击任意一处或聚焦后按回车均可切换，隐藏系列时两者一起变淡。省略 `toggle` 得到同样布局的静态图例，不响应悬停或键盘。

## 交互与辅助功能

指针命中和绘制共用 `Plot::frame` 生成的坐标。折线与柱形按横向距离选行，横条按纵向距离，散点和热图按中心距离，环形按角度和半径。十字线、选中点、矩形高亮和提示都用独立节点。提示限制在图内，文本过长时裁剪。指针换行才调用 `on_hover`，离开时传 `None`。Tab 聚焦后用方向键移动，Home 和 End 选首末行，Escape 清除。`enabled` 控制是否接受输入。`interactive=false` 可去掉交互。只有传入 `motion` 才淡入，开启减少动态效果时直接显示。

给 `alt` 一句图表的主题和结论。NBAX v6 中图表是一个有名称的 Image，当前值用 `tooltip` 或 `describe` 的原文，子节点隐藏。需要逐项查阅时，在图表旁加“查看数据”按钮，展开同一数据源生成的列表或表格，每行同时给出类别、数值和单位。这样键盘、触屏和读屏用户都能查到完整数据。

## 绘图与测量

- `@graphics.drawing(ui, sc, parent, (canvas,w,h) => { ... }, alt~, layout~)` 用点作坐标。画布直接借用节点的像素数组，只在回调期间有效。数据、尺寸或设备倍率改变时重画。给节点明确高度。
- `@graphics.svg(ui, sc, parent, () => icon, alt~, layout~)` 接受已解析的 SVG。默认用主题正文色解释 currentColor，也可传 `color`。图标随节点缩放，解析只需做一次。
- `@graphics.gradient_box(ui, sc, parent, (w,h) => paint, layout~)` 返回能添加子节点的背景框。画笔可用 Linear、Radial、Conic 或 Pattern，坐标同样用点。
- 折线和面积在数据密集时保留每个连续像素列的首尾和极值，命中仍使用原始有效行。运行 `moon test --release --target native tests/microbench/charts_test.mbt` 测量 800 × 300 点、2 倍倍率下的清屏、布局、栅格化和单次命中。测量不包含宿主上传或显示时间。

[目录示例](../apps/catalog/page_charts.mbt) 可通过 `NATIVEBIT_CATALOG_PAGE=charts` 或 `302` 打开。
