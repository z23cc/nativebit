# 线条

[文档目录](README.md) · [组件目录示例](../apps/catalog/strokes_section.mbt) · [公开接口](../packages/nativebit/engine/pkg.generated.mbti) · [协议格式](../platform/web/WEB_ABI.md)

`Ui::strokes` 在一个方块里画直线和曲线，适合图表、草图和连线。线条由 Metal、D3D11 和 Canvas 2D 直接绘制，不占用位图，放大后仍然清晰。

```moonbit
let lines = ui.strokes(
  sc, body,
  () => {
    let p = ui.palette.get()
    [
      @engine.Stroke::line(0.0, 40.0, 60.0, 40.0, width=2.0, color=p.accent),
      @engine.Stroke::curve(
        60.0, 40.0, 100.0, 40.0, 100.0, 90.0, 140.0, 90.0,
        width=2.0, color=p.accent,
      ).dashed(6.0, 4.0),
    ]
  },
  alt="从来源到构建",
  layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(120)),
)
```

- 坐标以点为单位，从方块左上角算起。线条盖在方块自己的底色上，在它的文字和子节点之下。要压在线条上面的控件，放进这个方块里。
- 线条可以画到方块外面，裁切会切掉它们。线条没有自己的尺寸，方块大小由 `layout` 决定。
- 闭包是响应式读取，结果相同就不重画。改变线条只重画，不重新布局。
- 平移和缩放（`Ui::zoom_pan`、`bind_transform`）只改几个数字，不重新计算曲线，线宽和虚线随之缩放。

## 一条线

| 写法 | 结果 |
|---|---|
| `Stroke::line(x0, y0, x1, y1, width=, color=)` | 直线 |
| `Stroke::curve(...)` | 三次贝塞尔曲线，中间两点是控制点 |
| `.tapered(end_width)` | 宽度均匀变到 `end_width`，到 0 就是箭头。不带虚线 |
| `.round_ends()` | 两端是半圆，只用于等宽的实线。两条这样的线相接就是圆角 |
| `.dashed(dash, gap, phase=)` | 虚线，长度沿曲线按点计算，弯处也均匀。长度取变换之前的，画布横向拉长时，横向的虚线段也一起变长 |
| `dash_route(route, dash, gap, phase=)` | 几段首尾相接的线，虚线从一段接到下一段 |

- 等宽的线缩得再小也不细于一个设备像素。
- 端点默认是平头。列表里相邻两条等宽的线首尾相接，且方向不变时，接缝看不出来。拐角处用 `.round_ends()`，或者放一小段曲线。
- 平头的线长度为零时什么都不画，圆头的画成一个圆点。
- 半透明的线叠在别的线或自己上面时更深。
- 需要填充区域或 SVG 时，用[矢量画布](vector.md)。

## 指针在哪条线上

方块自己不接收点击，按下会交给外层的处理函数，由它来问：

```moonbit
driver.on_drag(chart, e => {
  if e.phase is Down && lines.hit_window(e.window_x, e.window_y) is Some(i) {
    select(i)
  }
})
```

- `hit_window` 用窗口坐标，`hit` 用方块自己的坐标，也就是 `driver.watch_pointer(lines.node())` 给出的。两者返回线在列表中的序号，重叠时取最上面的一条。
- 命中以屏幕上已经显示的那一帧为准：刚改、还没画出来的列表不算，被方块自己或外层裁掉的部分不算，不画的线也不算。
- 距离量到画出来的那几段线，线宽、平头圆头和两轴不同的缩放都算在内。`reach` 是线条外还算命中的距离，按屏幕上的点计，默认 4，与缩放无关。虚线的空隙也算命中。
- 不用控件时，`Scene::stroke_at` 对场景里的一个节点做同样的判断。`@engine.hit_strokes` 只看一组线本身，不管变换和裁切。

## 宿主不支持时

线条不会消失。水平或垂直的实线画成一个方块。其他的线画成一排圆点，点的直径等于线宽，间隔半个线宽，看上去仍是一条线，虚线的空隙照样留出。一个节点最多画 4096 个点，超过后点距加大，线看上去是点线。

旧宿主是这种情况，网页用 `SignalWebEntry::new` 作入口时也是。用 `SignalWebEntry::with_surfaces` 才能得到真正的线条。

## 精度和数据量

- 曲线按屏幕上的长度分段，每条最多 128 段。控制点二阶差分与线宽之和在 5461 个设备像素以内时，误差不超过 0.25 像素。
- 一帧最多画 262144 条线，按绘制顺序取，超出的不画，场景审计里会有一条警告写明少画了多少条。
- 每条线占 64 字节。列表改变时重新打包这个节点的全部线条，所以把经常移动的线和静止的线分在两个 `strokes` 里更省。
- 坐标、线宽等数字必须有限，且绝对值不超过十亿。不满足的线和全透明的线不画。
