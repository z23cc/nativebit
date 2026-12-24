# 渐变与图案背景

[文档目录](README.md) · [组件目录示例](../apps/catalog/page_backgrounds.mbt) · [公开接口](../packages/nativebit/engine/pkg.generated.mbti) · [协议格式](../platform/web/WEB_ABI.md)

任何方块都可以在底色上再画一层渐变或斜线，[文字和边框](#文字和边框)也可以，由 Metal、D3D11 和 Canvas 2D 直接绘制，不占用位图。把它写进 `PaintStyle.fill`：

```moonbit
ui.surface(sc, parent, paint=p => {
  ..@engine.PaintStyle::default(),
  bg: p.accent,
  radius: @nb.Corners::all(10.0),
  fill: ui.gradient(
    Linear(135.0, [
      { offset: 0.0, color: p.accent },
      { offset: 1.0, color: p.success },
    ]),
  ),
}) |> ignore
```

- 这一层盖在 `bg` 之上，在边框、文字和子节点之下，按圆角裁切，并和 `bg` 一起乘以 `opacity`。它不影响布局和点击。
- 窗口要有 `WorkbenchExt` 才会绘制，`ui.gradient` 和 `ui.stripes` 会自动装上。网页要用 `SignalWebEntry::with_surfaces` 作入口，用 `SignalWebEntry::new` 时只显示 `bg`，也不报错。
- 旧宿主也只显示 `bg`，所以 `bg` 要取一个接近渐变的颜色。
- 颜色写在 `paint` 闭包里，切换主题时随之更新。改动任何一个色标都会重画。
- 正在显示画布、图片或外部表面的节点不画这一层。

## 渐变

`@nb.Gradient` 的几何规则与 CSS 相同，颜色也按预乘 sRGB 插值。角度以度为单位，顺时针增大。

| 写法 | 含义 |
|---|---|
| `Linear(angle, stops)` | `0` 朝上，`90` 朝右。长度刚好让首尾颜色落在角上 |
| `Radial(center_x~, center_y~, circle~, stops)` | 从中心到最远角的椭圆，`circle=true` 时为圆 |
| `Conic(center_x~, center_y~, from~, stops)` | 绕中心一周，从 `from` 开始，`0` 在正上方 |

- 中心是方块宽高的比例，可以超出 0 到 1。
- 色标有 2 到 8 个，数量不符时 `ui.gradient` 返回空填充。`offset` 可以小于 0 或大于 1，比前一个小时按前一个处理。两个色标取同一位置就是硬边。
- 首尾色标以外保持端点颜色。锥形渐变要无缝衔接，首尾用同一颜色。锥形渐变正中心的那个像素没有确定的角度，各平台可能取不同颜色。
- `@vector.Paint::gradient(gradient, rect)` 把同一个值画进画布。色标超过 8 个、位图图案和指定焦点的径向渐变仍用[矢量画布](vector.md)。

## 斜线

`ui.stripes(width_pt, gap_pt, color)` 画向右上倾斜 45 度的线。宽度和间隔沿垂直于线的方向测量，间隔处露出 `bg`。

## 文字和边框

`.on_text()` 把填充画在文字上，`.on_border()` 画在 `border_width` 留出的边框里：

```moonbit
let title = ui.text(sc, parent, () => "NativeBit", size=34.0, color=p => p.accent)
title.bind_paint(() => {
  let p = ui.palette.get()
  let ends = [{ offset: 0.0, color: p.accent }, { offset: 1.0, color: p.success }]
  Some({
    ..@engine.PaintStyle::default(),
    fill: ui.gradient(Linear(90.0, ends)).on_text(),
  })
})
```

- 填充盖在文字颜色或 `border_color` 上，透明处露出原来的颜色。宿主不支持时只显示那个颜色，也不报错。
- 渐变按整个节点的方块铺开，不按字母铺开，所以折行后各行连成一片，滚动和缩放时也跟着节点走。文字节点比字宽时只看得到渐变的一段，让节点贴合文字即可，例如放进横向的行里。
- 文字里自带 `color` 的片段保留自己的颜色，不受填充影响。彩色表情也保留原色，并且不随色标的透明度变淡。
- 下划线、删除线、片段底色、选区和光标都不变。下划线用文字原来的颜色。
- 省略号算文字的一部分，同样有渐变。
- `.on_text()` 只对文字节点有效，写在方块上什么也不画。`Ui::rich_text` 返回的是外层方块，要渐变就用 `Ui::text` 加 `bind_text_runs`。
- 一个节点只有一个填充。背景和边框都要渐变时，把两个方块套在一起。

## 移动光带

下面的方法对背景、文字和边框都一样。一个数就能移动渐变，不触发布局，也不重建节点。`1` 表示线性渐变的全长、径向渐变的半径、锥形渐变的一周，或斜线的一个线宽加间隔。

```moonbit
let motion = ui.driver.surface_ext()
motion.bind_fill_phase(node, () => progress.get()) |> ignore
motion.loop_fill_phase(node, from=0.0, to=1.0, period_ms=1800UL) |> ignore
```

- `bind_fill_phase` 跟随信号，可由定时器、指针或滚动驱动。减少动态效果时由应用决定读什么值。
- `loop_fill_phase` 按窗口时钟循环，周期相同的光带步调一致。只有画面里真的看得到时才逐帧重画，移出视口、被自己的边框盖满、叠上 `bg` 后只有一种颜色或窗口被遮挡时，窗口休眠。减少动态效果时停在 `from`。
- 两者只接受本窗口里还在的节点，否则返回 `false`，什么也不改。
- 把 `from` 设在方块之外，光带静止时就看不见。`Ui::skeleton(…, motion~)` 就是这样做的。不传 `motion` 时骨架保持静止。

## 柔和的图

渐变只沿一个方向变化。要让几种颜色互相融开，或者画一片云雾，用 `ui.soft_picture`：

```moonbit
ui.soft_picture(sc, parent, p => Mesh([
  { x: 0.1, y: 0.1, color: p.accent },
  { x: 0.9, y: 0.0, color: p.info },
  { x: 0.6, y: 0.6, color: p.bg_surface },
]), loop_ms=20000UL) |> ignore

ui.soft_picture(sc, parent, p => Noise([p.bg_surface, p.accent], scale=2.0, seed=4U)) |> ignore
```

- `Mesh` 的每种颜色在自己的点上最浓，`(0, 0)` 是左上角，`(1, 1)` 是右下角。`Noise` 按顺序在颜色之间过渡，`scale` 是长边上大约有几团，`seed` 换一片云。
- 图只有 64×64 像素，由 MoonBit 算好再拉伸，同样的参数在各宿主、每次运行都得到同一张图。换主题时重画。
- 默认静止。传入 `loop_ms` 后缓慢漂动，到时间回到起点。减少动态效果时和快照里都是起点那一张。画面上看不到它时不重画，例如移出视口、被圆角裁掉、隐藏或窗口休眠。只有一种颜色时也不动。
- 每秒最多重画 30 次。网页上每次还要把它上面的内容一起重画，所以一个窗口放一两张，大小够用即可。浏览器画一帧较慢时自动降低次数。
- 桌面端每次重画整个窗口，图的大小不影响开销。Metal 上 2880×1800 像素的窗口约占 0.6 毫秒 GPU 时间，D3D11 还没有测过。
- 窗口不支持表面时显示这些颜色的平均色。有半透明颜色时没有平均色，直接透出后面的内容。

## 颗粒和位图图案

颜色变化很慢的深色渐变会出现一条条色带。`ui.tiled` 把一小块位图从左上角起重复铺满方块，配上 `@widgets.grain` 的细颗粒就能盖住色带：

```moonbit
let film = @widgets.grain()
ui.tiled(sc, box, _ => film) |> ignore
```

- 位图的一个像素对应屏幕的一个像素，不缩放，所以清晰，高分屏上也更细。换成自己的 `PixelBuffer` 就是任意位图图案。
- `amount` 是颗粒最深处的不透明度，0.03 到 0.1 之间比较自然。桌面在线性空间混合，所以同样的 `amount` 在深色底上约为网页的两倍强：相邻像素差的标准差在 macOS 上是 5.2，浏览器里是 2.5。深色主题请在桌面上看过再定。
- 宿主不支持重复表面时不显示图案，也不上传。
- 自己放表面时用 `SurfaceFit::Tile` 得到同样的重复方式。这是新增的枚举值，穷尽匹配 `SurfaceFit` 的代码要加一个分支。

## 背景模糊

菜单、对话框这类浮在内容上的面板，可以把身后的画面模糊后当作底色：

```moonbit
ui.driver.surface_ext() |> ignore
ui.surface(sc, parent, paint=p => {
  ..@engine.PaintStyle::default(),
  bg: p.bg_surface,
  radius: @nb.Corners::all(14.0),
  backdrop_blur_pt: 12.0,
  backdrop_tint: p.bg_surface.with_opacity(0.6),
}) |> ignore
```

- 第一行给窗口装上 `WorkbenchExt`，窗口里已经有渐变、线条或图片时可以省去。网页要用 `SignalWebEntry::with_surfaces` 作入口。
- `backdrop_blur_pt` 是模糊的标准差，和 CSS `blur()` 的数字同义。`backdrop_tint` 盖在模糊结果上，两者一起乘以 `opacity`。边框、阴影、圆角和子节点照常画。
- `bg` 要取一个接近的不透明颜色。以下情况只显示 `bg`，也不报错：宿主不支持，系统要求减少透明度，窗口缺少上面说的扩展或入口，窗口的底色不是不透明的，超出限额，以及显存或内存不够。
- 一个方块要么有填充、图片或表面，要么有模糊。两样都写时前者照常画，模糊不生效。
- 一个窗口一帧最多模糊 4 个面板，读取的面积合计不超过窗口的两倍，按绘制顺序先到先得。标准差最大 128 像素。
- 面板下面或周围三个标准差以内有[宿主视图](host-views.md)时也只显示 `bg`，因为那里在窗口画面中是一个透明的孔，模糊读不到视图的内容。macOS、Windows 和网页都是这样，离得再远一些就照常模糊。
- 只模糊本窗口里画在它前面的内容，看不到窗口后面的桌面。

窗口里画在面板之前的内容没有变化时，沿用上一次的结果，所以面板自己的文字、颜色或透明度变化不用重新模糊。画在它之前的任何内容变了都会重新模糊，离面板很远的也算。画面静止时窗口照常休眠。`ui.driver.blur_cost()` 返回上一帧新画了几个、沿用了几个、有几个因限额、宿主视图或窗口底色没有画。

下表是 600×400 点的面板在 2 倍屏上重新模糊一次的开销，机器是 M5 Max。Metal 一列是整帧的 GPU 时间，不带模糊时为 0.14 毫秒，浏览器两列是 JavaScript 时间：

| 标准差 | Metal | Chromium | WebKit |
|---|---|---|---|
| 5 点 | 0.20 毫秒 | 6 到 7 毫秒 | 4 到 5 毫秒 |
| 12 点 | 0.20 毫秒 | 约 3 毫秒 | 2 到 3 毫秒 |
| 20 点 | 0.20 毫秒 | 约 2 毫秒 | 约 2 毫秒 |
| 60 点 | 0.23 毫秒 | 3 到 4 毫秒 | 约 3 毫秒 |

- 浏览器里标准差越小往往越贵，因为缩小得少，要算的像素就多。身后一直在动的面板建议用 12 点左右，组件目录第 306 页的示例默认就是 12 点。
- 沿用上一次的结果时，浏览器约花 0.4 毫秒。
- 浏览器给每个面板最多算 16 万个格子，面板更大时格子也更大。标准差太小、放大格子会糊过头的面板显示 `bg`，例如 2 倍屏上 600×400 点的面板，标准差小于 1 点时就是这样。
- D3D11 还没有测过。没有显卡、由 WARP 在 CPU 上绘制时不启用模糊。
- 浏览器里画过跨域图片的画布不能读回，压在这种图片上的面板显示 `bg`。

macOS 的“减少透明度”、Windows 的“透明效果”和 Chromium 报告的同类偏好都会读取，改动后重画一帧。WebKit 还不认识对应的媒体查询 `prefers-reduced-transparency`，所以在 Safari 里总是模糊。

模糊在 sRGB 数值上取平均，与 CSS 相同，浏览器的画布也只能这样算。浅色面板后面的深色文字因此保持原来的分量，不会像在线性空间里那样变淡。

## 精度

几何由引擎算好，三个宿主只按同一组公式求每个像素的颜色。结果不透明时，每通道与参考值的差以 2 为限，WebKit 的锥形渐变偶有单个像素到 3，正好压在硬边上的像素可能取两侧之间的颜色。半透明的填充叠在页面上时，桌面在线性空间混合，网页在 sRGB 空间混合，这一差别与纯色方块相同。

桌面按每个像素的渐变颜色调整笔画粗细，所以渐变文字的边缘和同色的纯色文字一致。网页上渐变文字和普通的纯色文字一致，但是带彩色片段、表情或特别宽的一行，浅色的纯色文字会被浏览器画得略粗，改成渐变后没有这层加粗。

背景模糊先把读取的区域缩小成边长 1 到 16 像素的格子，每格是它盖住的那些像素的平均值，最后一行和一列可以不满一格。区域以外没有像素可读，由最外面的一格重复下去，所以窗口边上一条很细的深色线会和同一格里的像素一起平均后再向外延伸。与按同一定义逐像素求和的高斯模糊相比，桌面每通道相差不超过 3，浏览器不超过 4，边缘和中间一样。

浏览器为了不超过 16 万个格子而放大格子时，误差会变大。用边长 16 像素的随机色块测试，标准差不小于格子边长时，硬边附近每通道最多差 17，标准差只有格子的一半时最多差 79。

没有填充和模糊的节点不增加数据，绘制路径也不变。每个填充在扩展数据里占 48 字节，每个色标 8 字节，渐变文字的每一行各占一份。每个模糊占 48 字节。

## 方块阴影

在 `PaintStyle.shadows` 写一列阴影。目录第 306 页第一块渐变叠了内沿高光、内侧暗部和外投影。

```moonbit
let paint = @engine.PaintStyle::{
  ..@engine.PaintStyle::default(),
  bg: p.bg_surface,
  shadows: [
    @engine.Shadow::new(p.border, inset=true, spread_pt=1.0),
    @engine.Shadow::new(@nb.Color::rgba(0, 0, 0, 70), blur_pt=5.0,
      offset_y_pt=4.0, spread_pt=-2.0),
  ],
}
```

取前四层。外阴影只在轮廓外，内阴影在背景或图片上、边框以内，文字和子节点在上。内外各自排，先写的盖住后写的。正扩张让外投影变大、内阴影变厚，负值相反。偏移向右、向下为正。`blur_pt` 是标准差，负值按零算。Web 的模糊由浏览器计算，圆角附近与桌面稍有不同。

旧的颜色、模糊和两项偏移字段改为 `shadows`，一层也写成列表。`PaintPatch::shadows` 整列替换，空列表取消阴影。动画通道调第一层。单层普通外阴影沿用基础帧；多层、扩张和内阴影需要 `WorkbenchExt` 与支持 `host_cap_shadow` 的宿主，Web 用 `SignalWebEntry::with_surfaces`。仅支持基础帧时只取第一层，忽略扩张，第一层是内阴影时不画。

## 边缘渐隐与组透明度

用 `ui.driver.surface_ext().bind_group(node, () => @engine.Group::new(opacity=0.8, bottom_pt=24))`
将节点及其子树裁到节点的矩形，画完后整体以八成不透明度合成。底部 24 点渐隐到透明。
四边可分别传 `left_pt`、`top_pt`、`right_pt`、`bottom_pt`，每边最多半个边长，角上相乘。
绑定到 `Ui::image` 返回的节点，或绑定到 `ScrollArea.viewport` 并用 `scroll.at_edge()` 关闭已到头的一边。
示例见目录第 304、106 页。透明度不改变命中和读屏。恢复 `Group::new()` 就移除效果。

Web 入口从 `./js/box_effects.mjs` 导入 `boxEffects`，传给 `startApp` 的选项。
同一帧最多 64 组，可嵌套两层。含模糊和投影留白的面积合计最多两个视口，图层和中间纹理共用 128 MiB 的预算。超限时可从检查器的 `skipped_effects` 查看回退次数。
桌面端在同一渲染目标上跨帧复用纹理，尺寸或格式变化时重建，目标关闭时释放。
数量、面积、显存或嵌套深度超限的组、旋转中的组、含宿主视图的组以及宿主不支持的组均按普通节点绘制，
不做渐隐，组不透明度按 100% 处理，保留节点自身的不透明度。组内背景模糊退回底色。
读取渲染包时，穷举 `SidecarEntry` 需要处理新增的 `Group`。

## 滤镜与混合

在目录第 306 页可对比相同渐变上的圆形。用
`ui.driver.surface_ext().bind_group(card, () => @engine.Group::new(filters=[Hue(110), Blur(3)], blend=Multiply))`
先旋转色相，再模糊，最后与下方已经绘制的内容正片叠底。内层只与所在组已画的内容混合。
一组最多八项，按数组顺序执行。相邻的颜色变换共用一次着色，图片只做颜色变换时直接使用图片绘制通道。
颜色变换与模糊使用编码后的 sRGB，混合使用未预乘的 sRGB。网页上若未启用 `boxEffects` 则按原样绘制。
浏览器的混合使用 Canvas 2D，柔光在可用时用 WebGL 2 校正 WebKit 与标准的偏差。WebGL 2 不可用时保留原图和浏览器的混合效果。

- `Brightness`、`Contrast`、`Saturate` 为 0 至 8 倍，默认 1 倍。
- `Opacity`、`Grayscale`、`Invert`、`Sepia` 的比例为 0 至 1。`Hue` 的单位是度，可为负。
- `Blur` 和 `DropShadow` 的模糊标准差以点传入，换算后不超过 100 个物理像素。投影使用 `Shadow` 的颜色、偏移和模糊值。
- `BlendMode` 支持 W3C 的 16 种混合模式，默认 `Normal`。

参数无效或组超限时，内容仍然绘制，跳过滤镜并使用普通混合。
`InspectorSnapshot.skipped_effects` 记录已提交帧跳过的效果组、混合和遮罩数，手写快照需补上这个三元组。

## 四边边框

`Ui::bordered` 接收 `(Palette) -> Border`。传 `p => Border::all(2, p.accent)` 得到等宽同色的普通方块，
帧包与 `Ui::surface` 相同。也可分别指定 `(宽度, 颜色)`，未指定的边宽为零。
宽度用点，负值和非有限值按零处理。构建时固定宽度、样式和是否四边相同，换肤时只更新颜色。

```moonbit nocheck
let edges = (p : @widgets.Palette) => @widgets.Border::new(top=(4, p.accent), left=(8, p.border_error))
let outer = ui.bordered(sc, parent, edges, content=body => {
  ui.text(sc, body, () => "NativeBit", size=14, color=p => p.text_primary) |> ignore
})
ui.bind_focus_ring(outer)
```

使用虚线、圆点或四边不同时，相邻颜色沿外角到内角的直线分界。内容排在四条边以内并裁到内框。
内圆角从外圆角扣掉较宽的相邻边。返回的外框负责焦点环、阴影和命中。
外框用一张按设备尺寸缓存的画布绘制边框，离开视口即释放。底色用 `paint` 的 `bg`，
画布占用外框的表面，渐变等其他内容请放到 `content` 的节点上。

用 `Border::all(3, blue).dashed(10, 5)` 画虚线，两个参数是线段和间隙的长度（点）。
`.dotted(5)` 画圆点，参数是间隙，圆点直径取所在边的宽度，间距按最宽边计算。
图案从左上角的上切点沿中线顺时针排一周，按整数个周期微调间距，过圆角或换边时不断开重排。
长度或间隙不是正有限数时退回实线。

## 连续圆角

在绘制样式中照常设置圆角半径，再调用
`ui.driver.bind_corner_smoothing(tile, () => 0.6)`。
虚线和点线边框仍沿圆弧绘制。Web 启动时传入 `boxEffects`。
省略 Web 模块时仍校验记录，按普通圆角画。目录的 Backgrounds 页并排展示两个尺寸的三档效果。

平滑度取 0 到 1。0 沿用圆弧，不增加帧记录。1 采用四次曲线。
为保持对角线交点，转角区随平滑度增大，0.6 时约为半径的 1.53 倍，
上限是短边的一半。边框、阴影、图片和开启的圆角裁剪共用这条轮廓。
命中测试跟随圆角裁剪。检查器的圆角数组现在每组 9 个浮点数，
依次是位置、宽高、左上起顺时针的四个半径和平滑度。

## 路径裁剪

用 `@graphics.clip_path(path, width=148, height=84, rule=EvenOdd)` 生成遮罩。
坐标原点在左上角，给定的宽高分别映射到容器的宽高。默认按非零环绕规则填充，未闭合的轮廓自动闭合。
把它传给 `@engine.Group::new(mask=mask)`，即可在滤镜之后裁剪整个子树。命中使用上次提交成功的路径。
目录第 306 页用心形裁剪同一组渐变和圆形。

每条路径展开后最多 512 个顶点，横纵坐标除以相应边长后绝对值不超过 16，组的每边不超过 8192 个物理像素。
路径无效、超出组预算、旋转中或包含宿主视图时，整组隐藏且不响应命中。网页未启用 `boxEffects` 时也隐藏该组。
