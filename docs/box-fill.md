# 渐变与图案背景

[文档目录](README.md) · [组件目录示例](../apps/catalog/page_backgrounds.mbt) · [公开接口](../packages/nativebit/engine/pkg.generated.mbti) · [协议格式](../platform/web/WEB_ABI.md)

任何方块都可以在底色上再画一层渐变或斜线，由 Metal、D3D11 和 Canvas 2D 直接绘制，不占用位图。把它写进 `PaintStyle.fill`：

```moonbit
ui.driver.surface_ext() |> ignore
ui.surface(sc, parent, paint=p => {
  ..@engine.PaintStyle::default(),
  bg: p.accent,
  radius: @nb.Corners::all(10.0),
  fill: @engine.BoxFill::gradient(
    Linear(135.0, [
      { offset: 0.0, color: p.accent },
      { offset: 1.0, color: p.success },
    ]),
  ),
}) |> ignore
```

- 这一层盖在 `bg` 之上，在边框、文字和子节点之下，按圆角裁切，并和 `bg` 一起乘以 `opacity`。它不影响布局和点击。
- **只写 `fill` 还不够**，窗口要有 `WorkbenchExt` 才会绘制，否则只显示 `bg`，也不报错。应用自己没有安装时，调用一次 `ui.driver.surface_ext()`，用过画布、图片或图标的窗口已经有了。网页要用 `SignalWebEntry::with_surfaces` 作入口，`SignalWebEntry::new` 不带扩展。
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
- 色标有 2 到 8 个，数量不符时 `BoxFill::gradient` 返回空填充。`offset` 可以小于 0 或大于 1，比前一个小时按前一个处理。两个色标取同一位置就是硬边。
- 首尾色标以外保持端点颜色。锥形渐变要无缝衔接，首尾用同一颜色。锥形渐变正中心的那个像素没有确定的角度，各平台可能取不同颜色。
- `@vector.Paint::gradient(gradient, rect)` 把同一个值画进画布。色标超过 8 个、位图图案和指定焦点的径向渐变仍用[矢量画布](vector.md)。

## 斜线

`BoxFill::stripes(width_pt, gap_pt, color)` 画向右上倾斜 45 度的线。宽度和间隔沿垂直于线的方向测量，间隔处露出 `bg`。

## 移动光带

一个数就能移动渐变，不触发布局，也不重建节点。`1` 表示线性渐变的全长、径向渐变的半径、锥形渐变的一周，或斜线的一个线宽加间隔。

```moonbit
let motion = ui.driver.surface_ext()
motion.bind_fill_phase(node, () => progress.get())
motion.loop_fill_phase(node, from=0.0, to=1.0, period_ms=1800UL) |> ignore
```

- `bind_fill_phase` 跟随信号，可由定时器、指针或滚动驱动。减少动态效果时由应用决定读什么值。
- `loop_fill_phase` 按窗口时钟循环，周期相同的光带步调一致。只有画面里真的看得到时才逐帧重画，移出视口、完全透明或窗口被遮挡时窗口休眠。减少动态效果时停在 `from`。
- 把 `from` 设在方块之外，光带静止时就看不见。`Ui::skeleton(…, motion~)` 就是这样做的。不传 `motion` 时骨架保持静止。

## 精度

几何由引擎算好，三个宿主只按同一组公式求每个像素的颜色。结果不透明时，每通道与参考值的差以 2 为限，WebKit 的锥形渐变偶有单个像素到 3。半透明的填充叠在页面上时，桌面在线性空间混合，网页在 sRGB 空间混合，这一差别与纯色方块相同。

没有填充的方块不增加数据，绘制路径也不变。每个填充在扩展数据里占 48 字节，每个色标 8 字节。
