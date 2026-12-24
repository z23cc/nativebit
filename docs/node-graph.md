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
- 键由应用提供。节点之间、线之间、同一节点的端口之间不能重复。节点按键的顺序绘制和朗读，键最大的在最上面。
- 节点的位置和大小以点为单位，写在文档里，不从内容测量，因为视口外的节点没有控件，而它们的线仍然要画。内容变高时，应用要发出 `Resize`。
- `group=true` 的节点可以包含其他节点，移动和删除时一起处理。`locked=true` 的节点不能移动、改变大小或删除，仍然可以连线。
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
- `apply` 要么全部完成，要么抛出错误，文档保持原样。计划之后，如果计划读过的内容变了，例如节点被移动、要删除的节点多了一条线、组里多了节点，就抛出 `Stale`。
- `edit.inverse()` 得到相反的编辑，用于撤销。
- 默认不允许同样两个端口之间有两条线、连到自己的线和环。`Document::new` 的 `duplicates`、`loops` 和 `cycles` 可以放开。应用自己的规则写在 `connects` 里，返回拒绝的原因。它在计划连线时调用，不检查已有的数据和撤销。

## 显示

- 拖动或滚轮移动画布，Ctrl 或主修饰键加滚轮缩放，按键与[缩放视图](images.md)相同。`view` 用 `loose=true`，边上的节点才能移到中间。
- `view.show(node.rect())` 让一个节点进入视口，`view.fit()` 显示全部。
- 默认显示节点名和左右两边的端口名。传入 `build` 可以放自己的控件，它收到节点的响应式读取。只有视口内和附近的节点有控件，移出后会删除，所以要保留的状态放在外面。
- 节点在屏幕上不到 24 点高时画成一条色块，没有控件。缩小到约 40% 以下时，不画箭头、虚线、端口和标签。
- 同时有控件的节点不超过 1000 个。许多节点重叠在一起时，超出的画成色块。
- 线有 `Curve`、`Step` 和 `Straight` 三种走法。需要别的走法时，把 `route` 传给 `Document::new`，返回首尾相接的 `Stroke`。绘制、命中和标签位置都用同一个结果。
- `grid` 是背景格线的间距，0 表示不画。
- `graph.hit_window(x, y)` 返回窗口中一点上的节点或线，以屏幕上已经显示的那一帧为准。`reach` 是线外还算命中的距离，按屏幕上的点计，默认 6。
- 读屏软件读到一个列表，每个节点报告名称、输入和输出的数量，以及它在全部节点中的位置。只包括有控件的节点。文字由 `words` 提供，默认是英文。
- 浏览器应用需要 `SignalWebEntry::with_surfaces`。

## 性能

在 M5 Max 上用发布构建测得，窗口 1440 × 900 点，5000 个节点，10000 条线，其中 200 条连到同一个节点。时间只包括 CPU 上的布局和编码，不包括真实字体的排版和 GPU。

| 操作 | 100% | 30% | 10% |
|---|---|---|---|
| 有控件的节点 | 49 | 460 | 0 |
| 平移 1 点 | 0.1 ms | 1.1 ms | 0.1 ms |
| 平移 200 点，新节点进入 | 0.6 ms | 3.2 ms | 2.8 ms |
| 移动一个节点后的一帧 | 0.3 ms | 1.6 ms | 3.3 ms |

建立这个文档约 24 ms。移动一个节点的计划和编辑约 0.1 ms，移动有 200 条线的节点约 0.25 ms，移动全部节点约 17 ms。查询一点上的节点约 9 µs，线约 26 µs，不会遍历整个文档。

视图每移动约 100 点才重新查询要画的内容，其间只改变变换。所以平移时，附近的节点已经准备好。
