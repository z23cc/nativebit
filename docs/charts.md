# 绘图与图表

在 `moon.pkg` 中按需导入 `z23cc/nativebit/graphics`、`z23cc/nativebit/charts`。这两个包都使用 [Signal 画布](images.md) 和 [矢量绘制](vector.md)。桌面宿主会安装像素端口。自己组装宿主时需要给驱动安装 `SurfaceHost`，并走扩展帧流程。

## 一张随数据变化的图

假设 `ui`、`sc`、`parent` 分别是 `@widgets.Ui`、`@signal.Scope` 和父节点。

```moonbit
let counts = sc.signal([1200000.0, 2500000.0, 1900000.0, 3400000.0])
let day = ["周一", "周二", "周三", "周四"]
let selected : @signal.Signal[@charts.Selection?] = sc.signal(None)
@charts.chart(
  ui, sc, parent,
  () => {
    let data = counts.get()
    let value : @charts.Value = i => data.get(i)
    @charts.plot(
      data.length(),
      [@charts.grid(), @charts.line(value, curve=Natural)],
      format_x=x => day[x.to_int()],
      format_y=y => y.to_int().to_string(),
      tooltip=hit => day[hit.row] + "，" + data[hit.row].to_int().to_string() + " 次",
    )
  },
  alt="本周访问量，周四最高",
  height=180,
  on_hover=hit => selected.set(hit),
) |> ignore
```

应用在闭包中读数据和选项。悬停值只供提示、外部读数等使用。如果在生成图形的闭包里读取 `selected`，应用自己也就把选中行设成了重绘条件。高频更新时，先在闭包中取出同一版数据，取值函数只做索引。它可能被多种图形共用。

想直接用预设时，闭包可以返回 `@charts.line_chart(n, value).describe(tooltip)`。其他预设有 `area_chart`、`bar_chart`、`scatter_chart`、`candlestick_chart`、`heatmap`、`pie_chart`、`radar_chart`、`sankey` 和 `treemap`。它们都返回 `Plot`。`sparkline(ui, sc, parent, () => (n, value), alt~)` 直接挂载无交互的迷你折线。

## 坐标与边界

- 行号从 0 开始。负行数按 0 处理。宽高非正、非有限或扣除轴留白后没有空间，图形和命中区域都为空。`None`、NaN 和无穷值跳过，保留原行号。线和面积连接前后有效点。
- 横轴默认 `point()`，首尾在两端，单行居中。有柱形时自动把点轴换成分区轴。纵轴默认 `linear()`，低值在下。显式 `domain=(a,b)` 取两者的最小、最大值，方向由 `reverse=true` 控制。自动范围取各图形端点的并集，包括面积和条形的基线。没有有效数据或显式范围无效时用 0 到 1。上下限相等时取中点，只标一个值。
- 自动线性轴按可用长度选择刻度并按步长消除浮点尾数，间隔为 1、2、5 乘以 10 的整数次幂，范围向外取整到完整刻度。例如 170 点高的轴会把 0 到 96 扩展为 0 到 100，每 20 标一次。非恒定的小图至少保留两个刻度，显式范围保持原值。用 `secondary=true` 把系列放在右轴，配合 `y2`、`format_y2`。两条数值纵轴均自动取范围时，默认向外扩展到同样多的整步。两侧都包含零且方向相同时对齐零线。要独立计算，用 `align_ticks=false`。
- `band(categories=names, inner=0.2, outer=0.1, max_width=48)` 按名称顺序布置分区。取值函数传类别下标。省略类别时每行一个区。内外间距用步长的比例，宽度上限用点。横条用 `x=@charts.linear(), y=@charts.band()`，从上到下排。
- `format_x`、`format_y`、`format_y2` 接收刻度值。省略时只显示显式类别名。`label` 给数据点加文字。标签使用普通文本节点，由宿主排版器测宽。纵轴每侧最多用图宽的 40% 放文字，另加 4 点间距。过长的分类名用省略号，含数字的标签放不下就整个省略，避免截断数值。折线端点和柱顶会尝试上下两侧和图内边缘，饼图在扇区内标名。遇到重叠时跳过。建议短写单位，把全文放进提示。每张图最多显示 100 个标签。
- 在预设上用 `p.describe(hit => details[hit.row], label=i => names[i])` 分开指定完整提示和短名称。矩形树图在叶子内根据底色选黑字或白字，桑基图在节点旁标名，雷达图在辐条末端外标名。纯计算的 `frame` 可传入 `measure` 测宽，未传时按 11 点字号保守估算。放不下或与已有标签重叠时省略，完整提示和辅助功能值仍可用。

## 组合图形

`plot(n, marks)` 按数组顺序叠放图形。使用各自的构造函数指定取值和选项，例如 `line(value, curve=Natural)`。`grid()` 跟随主数值轴。下表的角度均为弧度。

| 图形 | 用法 |
| --- | --- |
| `line`、`area` | `curve` 选 Linear、Natural 或 Step。面积的 `base` 默认是零，传逐行函数可画区间。面积不接受 `stack`。 |
| `bar`、`rule` | 起点是 `base`，终点是 `value`。条形默认并排，同一轴上同名 `stack` 从零分别累加正负值。`radius` 控制圆角。蜡烛图用高低线叠开收盘区间，开收盘相等时画一条横线。 |
| `dot`、`cell` | 点半径按行给出，非正值跳过。格子取两个分类轴，热图另传归一化强度，超出 0 到 1 的部分取端点。 |
| `pie(value, hole~)`、`arc(start, end, hole~)` | 从正上方顺时针。内孔用半径比例。饼图只分配正值，圆弧用一行承载，最多一圈。 |
| `radial_grid(levels~)`、`radial_line(value, maximum~)` | 各行等分一圈，从正上方开始。半径按数值除以正上限，限制在 0 到 1。 |
| `sankey_mark(links)` | 每行一个节点。边为 `{source,target,value}`。忽略无效下标、自环和非正或非有限的流量。有环时不画。按最长路径分列，节点高度取入流和出流的较大者。只有节点响应悬停。 |
| `treemap_mark(value, parent~)` | 父行由函数返回。无父行或下标越界时放顶层。每层交替横纵切分，面积只由正权重叶子决定。循环引用的分支不参与布局。 |

`categorical(i, dark~)` 提供八种循环色，`sequential(t, dark~)` 用明度变化表示强度。默认配色按主题表面色选择。受控图例用 `legend`，在 `visible` 中读信号，在 `toggle` 中更新它，生成图形时用 `line(value).shown(show.get())` 控制可见性，保留系列下标和其他系列的配色。色块和文字组成同一个开关，点击任意一处或聚焦后按回车均可切换，隐藏系列时两者一起变淡。省略 `toggle` 得到同样布局的静态图例，不响应悬停或键盘。

## 交互与辅助功能

指针命中和绘制共用 `Plot::frame` 的坐标。`Frame::nearest` 和 `on_hover` 使用 `Selection?`，`tooltip` 接收 `Selection`。其中 `mark` 是图形在原数组中的下标（包含网格和隐藏系列），`row` 是原数据行号，两者都从 0 开始。折线与柱形按横向距离选列，横条按纵向距离选行，同列或同行优先选指针所在的区段或较近的线。散点按中心距离，环形按角度和半径，热图空格不选中。十字线、选中点、矩形高亮和提示以命中的系列为准。

每张图保留一组覆盖节点，标签按需增加。数据、尺寸或主题变化时，先核对选中项，再用同一版数据更新高亮和提示。指针进入、移动或离开时由指针接管选择。只有指针掌管选择时，数据变化才会按静止指针的位置重新命中，每个已接收帧最多重新命中一次，避免回调改变几何后反复切换。键盘选择在目标仍存在时保留，目标消失就清空。只有选中项真的改变才触发 `on_hover`，移除仍有选中项的图时回调一次 `None`。提示依赖的数据应在图表源闭包中读取。

Tab 聚焦后用方向键移动，Home 和 End 选首末有效行，Escape 清除。热图用左右键按屏幕顺序跨行跳过空格。`enabled` 控制能否操作，`interactive=false` 去掉交互。`layout` 可替代默认高度布局，无轴迷你图不留轴边距。

给 `alt` 一句图表的主题和结论，并写明它是图表，例如“访问量图表，周六最高”。读屏软件照原文朗读，框架不加前缀。NBAX v7 将有可选行的交互图表发布为 Slider，位置按有效行号排序归一化，支持步进和按比例定位。当前值使用应用提供的完整提示。空图和迷你图发布为 Image。需要逐项查阅时，在图表旁加“查看数据”按钮，展开同一数据源生成的列表或表格，每行同时给出类别、数值和单位。这样键盘、触屏和读屏用户都能查到完整数据。

## 图表入场

给 `chart` 传入 `motion=ui.driver.surface_ext()` 后，从首次计时回调起，整张图共用 600 毫秒的缓出进度。线和面积从左向右展开，柱从基线长出，扇形沿圆周展开，点和雷达图从中心长出，标签逐渐显现。不传 `motion` 或开启减少动态效果时，首帧就显示完整图表。自己绘制时可用 `frame.draw_at(canvas, progress)`，进度为 1 时等同于 `draw`。

列表外创建一次 `let played = @charts.AppearScope::new()`，再给每张图传 `appear_scope=played` 和稳定的 `appear_key`。同一作用域内已播完的图表滚出再滚回时直接显示。

## 绘图与测量

- `@graphics.drawing(ui, sc, parent, (canvas,w,h) => { ... }, alt~, layout~)` 用点作坐标。画布直接借用节点的像素数组，只在回调期间有效。数据、尺寸或设备倍率改变时重画。给节点明确高度。像素尺寸超过位图边长或面积上限时，按可容纳的最大倍率绘制，再拉伸到原框，逻辑尺寸不变。
- `@graphics.svg(ui, sc, parent, () => icon, alt~, layout~)` 接受已解析的 SVG。默认用主题正文色解释 currentColor，也可传 `color`。图标随节点缩放，解析只需做一次。
- 方块的渐变和斜线背景不用画布，直接写进 `PaintStyle.fill`，见 [渐变与图案背景](box-fill.md)。九个以上色标、重复或位图图案仍用 `drawing` 绘制。
- 只有线条时也不用画布：`Ui::strokes` 由宿主直接绘制，放大后仍然清晰，并能判断指针在哪条线上，见 [线条](strokes.md)。
- 折线和面积在数据密集时保留每个连续像素列的首尾和极值，命中仍使用原始有效行。运行 `moon test --release --target native tests/microbench/charts_test.mbt` 测量 800 × 300 点、2 倍倍率下的清屏、布局、栅格化和单次命中。测量不包含宿主上传或显示时间。

[目录示例](../apps/catalog/page_charts.mbt) 可通过 `NATIVEBIT_CATALOG_PAGE=charts` 或 `302` 打开。

## 框选、缩放与联动

多张图传入同一对参数 `domain=() => range.get(), on_domain=v => range.set(v)`，其中 `range` 是 `sc.signal(None)`，类型为 `@signal.Signal[(Double, Double)?]`。横轴使用数据坐标，分类用从零开始的序号。写入 `None` 恢复全图。回调只提出新区间，应用决定是否接受。

在全图拖选范围，放大后拖动平移，按住 Shift 拖选新区间。纵向滚轮或双指捏合以指针为中心缩放，横向滚轮平移。键盘用 + 和 − 缩放，Shift 加左右键平移，0 复位。读屏值包含当前范围和所选行。

交互时缓存数据。按横坐标升序的折线和面积图每个物理像素列保留首尾和纵向极值，提示仍用原行号。离屏连续绘图可先用 `p.indexed()`，再多次调用 `frame(w, h, domain=(lo, hi))`。数据变化后重新建索引。

## 导出当前图表

给 `chart` 传 `on_frame=f => latest = f`，其中 `latest` 是 `@charts.Frame?`。每次生成画面都会更新，容器没有尺寸时收到 `None`。也可以直接用 `plot.frame(w, h)`。导出复用画面中的路径、裁剪和文字位置，背景透明，省略交互中的提示和选框。

`frame.svg(family="system-ui")` 返回字符串，保留曲线和可编辑的文字。用 `frame.png(@graphics.text_cache(ui.driver), scale=2)` 得到两倍像素的 PNG 字节，可用 `family` 指定字体。尺寸无效、没有文字轮廓或含彩色字形时会抛出错误。

## 按数值给地图着色

`let map = @charts.regions(json, projection=EqualEarth)` 读取应用传入的 GeoJSON。传入 Polygon、MultiPolygon、Feature 或 FeatureCollection，位置按经度、纬度排列。每个环必须闭合，内环为孔洞，跨日界线的边走短弧。支持 4,096 个区域、合计 200,000 个输入位置，切分和按 2° 插值后上限为 400,000 个位置，越界抛出 `MapLimit`，结构或坐标无效抛出 `InvalidGeometry`。

`map.map_chart(i => values.get(i)).describe(s => names[s.row])` 按要素顺序取值，缺失值为灰色。指针查看区域，方向键逐区移动。投影只算一次，绘制时按物理像素简化。可选 `Mercator`（纬度限制为 ±85.05113°）、[Equal Earth](https://github.com/d3/d3-geo/blob/main/src/projection/equalEarth.js) 和 [Albers](https://github.com/d3/d3-geo/blob/main/src/projection/conicEqualArea.js)。Feature 的 geometry 为 null 时保留行号，不绘制该行。超出经纬度边界不超过 0.000001° 时取边界值。

`Albers` 从数据选取覆盖全部经度的最短弧的中点作为中央经线，标准纬线取纬度范围的 1/6 和 5/6 处。可用新增的 `AlbersAt(center=-96, south=29.5, north=45.5)` 固定参数，适合美国本土。穷举匹配 `Projection` 时需处理这个分支。
