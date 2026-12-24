# 节点图

[文档目录](README.md) · [组件目录示例](../apps/catalog/page_nodes.mbt) · [公开接口](../packages/nativebit/nodegraph/pkg.generated.mbti) · [线条](strokes.md)

节点图由节点和连接它们的线组成。`nodegraph` 包负责保存数据、检查规则和显示。目前可以浏览图，也可以用代码编辑，还没有用鼠标和键盘编辑的功能。不导入这个包的应用不会增大。

```moonbit
let doc = sc.signal(
  @nodegraph.Document::new(
    [
      @nodegraph.Node::new(1UL, "Photo", 0, 0, 170, 96, ports=[
        @nodegraph.Port::output(1UL, "Image", 48),
      ]),
      @nodegraph.Node::new(2UL, "Blur", 260, 0, 170, 96, ports=[
        @nodegraph.Port::input(1UL, "Image", 48),
      ]),
    ],
    [@nodegraph.Edge::new(1UL, (1UL, 1UL), (2UL, 1UL))],
  ),
)
let view = @widgets.ZoomPan::new(sc, loose=true)
let graph = @nodegraph.node_graph(
  ui, sc, parent, 10UL, () => doc.get(), view,
  layout=@engine.LayoutStyle::default().with_w(Pt(800)).with_h(Pt(460)),
)
```

## 数据

- `Document` 不可修改，编辑得到新的文档，未变的部分共用，所以保留旧文档用于撤销很省。`Document::new` 会检查数据，有问题就抛出 `Problem`。
- 键由应用提供。节点之间、线之间、同一节点的端口之间不能重复。
- 全部功能共用一个顺序：先是组，外层在前，再是其他节点，按键从小到大。后面的画在上面，连接线画在组和节点之间，线的标签也在节点下面。命中、朗读和节点位置都用这个顺序。
- 交给文档的数组会被复制，之后不能从外面修改文档。
- 节点的位置和大小以点为单位，写在文档里，不从内容测量，因为视口外的节点没有控件，而它们的线仍然要画。内容变高时，应用要发出 `Resize`。
- `group=true` 的节点可以包含其他节点，移动和删除时一起处理。`locked=true` 的节点不能移动、改变大小或删除，仍然可以连线。这条规则只由 `plan` 检查，`Edit::new` 由应用自己决定，撤销也不受它限制。
- `Port` 的 `at` 是端口沿节点一边的位置。默认输入在左边，只接一条线，输出在右边，数量不限。只有 `kind` 相同的端口才能相连。

## 编辑

```moonbit
fn apply(doc : @signal.Signal[@nodegraph.Document], action : @nodegraph.Action) -> String? {
  try {
    let edit = doc.peek().plan(action)
    doc.set(doc.peek().apply(edit))
    None
  } catch {
    e => Some("无法完成：\{@debug.to_string(e)}")
  }
}
```

- `plan` 只计算，不改变文档，不允许的操作抛出 `Problem` 说明原因。操作有 `Move`、`Resize`、`Connect`、`Reconnect`、`Remove` 和 `Reparent`。添加节点用 `Edit::new`。
- `apply` 要么全部完成，要么抛出错误，文档保持原样。计划之后，如果计划读过的内容变了，例如节点被移动、要删除的节点多了一条线、组里多了节点，就抛出 `Stale`。目标组只是移动过不算。
- 用 `Edit::new` 改变一个节点或一条线时，前后的键必须相同，否则抛出 `Renamed`。
- `edit.inverse()` 得到相反的编辑，用于撤销。
- 默认不允许同样两个端口之间有两条线、连到自己的线和环。`Document::new` 的 `duplicates`、`loops` 和 `cycles` 可以放开。应用自己的规则写在 `connects` 里，返回拒绝的原因。它在计划连线时调用，执行编辑时按当时的文档再调用一次。已有的数据和 `inverse()` 得到的编辑不检查，所以这些规则不会挡住撤销和重做。

## 显示

- 拖动或滚轮移动画布，Ctrl 或主修饰键加滚轮缩放，按键与[缩放视图](images.md)相同。`view` 用 `loose=true`，边上的节点才能移到中间。
- `view.show(node.rect())` 让一个节点进入视口，`view.fit()` 显示全部。
- 默认显示节点名和左右两边的端口名。传入 `build` 可以放自己的控件，它收到节点的响应式读取。只有视口内和附近的节点有控件，移出后会删除，所以要保留的状态放在外面。
- 缩小到 25% 以下时，全部节点画成色块，没有控件。40% 以下不画箭头、虚线、端口和标签。
- 同时有控件的节点不超过 1000 个。许多节点重叠在一起时，最上面的 1000 个保留控件，下面的画成色块。这是画面静止时的数量，平移途中可能短暂超出。
- 线有 `Curve`、`Step` 和 `Straight` 三种走法。需要别的走法时，把 `route` 传给 `Document::new`，返回首尾相接的 `Stroke`。它只决定路径，线宽和颜色取自 `Edge`。同样两个端口之间有多条线时，自带的三种走法会让它们错开，自己的走法要自己处理。
- `grid` 是背景格线的间距，0 表示不画。
- `graph.hit_window(x, y)` 返回窗口中一点上的节点或线，以屏幕上已经显示的那一帧为准。`reach` 是线外还算命中的距离，按屏幕上的点计，默认 6。命中的就是画出来的部分，包括箭头，不包括端口圆点下面的一段。
- 节点挡住它下面的一切，被盖住的控件按不到。在节点上拖动仍然移动画布。
- 画布在静止的指针下移动后，应用要自己再问一次指针下是什么，[示例页](../apps/catalog/page_nodes.mbt)用一个 0 毫秒的定时器。
- 读屏软件读到一个列表，每个节点报告名称、输入和输出的数量，以及它在全部节点中的位置。只包括有控件的节点。文字由 `words` 提供，默认是英文。
- 浏览器应用需要 `SignalWebEntry::with_surfaces`，并调用 `input.captureZoom()`，否则 Ctrl 加滚轮缩放的是整个网页。

## 性能

在 M5 Max 上用发布构建测得，窗口 1440 × 900 点，5000 个节点，10000 条线，其中 200 条连到同一个节点。时间只包括 CPU 上的布局和编码，不包括真实字体的排版和 GPU。测量时机器上还有其他任务，表中是 15 次里最快的一次。

| 操作 | 100% | 30% | 10% |
|---|---|---|---|
| 有控件的节点 | 49 | 460 | 0 |
| 平移 1 点 | 0.2 ms | 1.5 ms | 0.2 ms |
| 平移 200 点，新节点进入 | 0.7 ms | 5.3 ms | 4.3 ms |
| 移动一个节点后的一帧 | 0.5 ms | 2.6 ms | 4.6 ms |

建立这个文档约 23 ms。移动一个节点的计划和编辑约 0.1 ms，移动有 200 条线的节点约 0.4 ms，移动全部节点约 16 ms。查询一点上的节点约 7 µs，线约 24 µs，不会遍历整个文档。

视图每移动约 100 点才重新查询要画的内容，其间只改变变换。所以平移时，附近的节点已经准备好。
