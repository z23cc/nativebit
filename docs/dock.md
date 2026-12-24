# Dock 与 SplitView

## 接入

纯布局用 `z23cc/nativebit/dock/layout`。Signal 应用可直接导入 `z23cc/nativebit/dock/signal` 并命名为 `@dock`，它也导出布局类型。显式构造时写 `@dock.DockNode::Tabs`、`@dock.SplitAxis::Horizontal` 等限定名。只要两个可调区域时，用 `split_view` 返回的 `start`、`end` 挂内容。

在分层根下调用 `dock_view(ui, sc, parent, key, state, bounds, tab_label, content, ...)`。传入保存 `DockState::new(layout)` 的信号和以逻辑点表示的区域。菜单和抽屉需要分层根。每个窗口调用一次 `@graphics.install_svg(ui.driver)`，让 `Ui::image` 绘制标签栏的 SVG 图标。示例见 [Navigation](../apps/catalog/page_navigation.mbt) 和 [Studio](../apps/studio/view.mbt)。

**同一面板 ID 在布局里保留多久，首次显示时创建的内容作用域就保留多久。** `content(scope, parent, id)` 用该作用域挂载内容或调用 `PanelRegistry::mount`。切换标签、跨组移动、收起、放大和切换宽窄都保留输入、滚动位置和焦点目标。隐藏时子树脱离场景，不绘制、不接收输入，也不出现在读屏树。关闭面板或销毁 Dock 释放内容。注册表注销会释放该次注册的内容，再注册时重建。

## 操作

- 拖到内容区靠近任一边的外三分之一时预览分割，角落按相对距离最近的边决定。中间并入组，标签栏插入对应间隙。标签溢出可横滚，选中项自动滚入视野。右键、Shift+F10 或栏尾的「⋯」打开同一个菜单。用方向键和回车排序、分割、移到其他组或边栏、放大与还原、开合边栏或关闭。焦点跟随移动的标签，关闭后转到接替的标签或空组。
- `drop_tab` 接受 `At(group, index)`、`Join(group)`、`Beside(group, axis, before)` 或 `ToEdge(edge)`。与 `move_tab` 一样，索引按移除源标签后的顺序计算。`before=true` 表示左或上。移动或 `close` 后清理腾空的分组和分隔条。中心最后一组保留空落点。边栏移出最后一项时消失。
- `edge(Left | Right | Bottom)` 读取独立子树。`set_edge` 可更新开合和尺寸，收起保留原尺寸和树。拖动内侧分隔条时最小 96 点，低于 48 点收起。扣除分隔条后，左右合计最多占宽度的 60%，等比缩小。底栏最多占高度的 60%。窗口缩小时只改变显示尺寸，恢复后沿用保存值。分隔条支持拖动、方向键微调、Home 和 End 跳到两端，向读屏暴露可调的 Slider。
- `zoom(Some(group))` 放大整组，换标签仍保持放大，`zoom(None)` 还原。用 `with_layout(layout)` 替换布局，放大组被移除或清空时自动还原。`locked` 阻止拖动、移动和关闭面板，仍可选标签、调尺寸和开合边栏。
- `policy(id)` 返回 `PanelPolicy`，默认可放大、可见、不可关闭。允许关闭时，× 和中键都先询问 `on_close(id)`，返回 false 保留面板。整组或整条边栏因 `hidden` 隐藏时不占空间，恢复后沿用原位置和尺寸。中心始终保留一个落点。`actions(scope, bar, id)` 在标签栏尾部为当前项创建操作。
- 宽度小于 `narrow_at` 时中心共用一条标签栏，边栏通过 `Ui::sheet` 一次打开一个。可传 `sheet` 信号指定或观察当前抽屉。宽屏的开合状态不变。`content_bounds` 按宽屏布局和组放大计算，使用隐藏策略或抽屉时请观察实际容器尺寸。
- `preview_drop` 只显示拖动预览。传 `on_tear_out(id, x, y)` 后，窗口外松开时报告屏幕逻辑坐标，应用在该点自行建窗。坐标由宿主随 `WindowMoved` 给出（macOS、Windows；Web 无），单位与被拖出的窗口相同（其显示器的逻辑点），应用不再自行换算；应用仍可传 `screen_origin` 覆盖宿主值。宿主未报告原点时不报告。

## 保存和恢复

`state.layout().to_json()` 写 v2。例如

```json
{"version":2,"root":{"kind":"tabs","id":"main","tabs":["doc"],"active":"doc"},"left":{"size":220,"open":true,"root":{"kind":"tabs","id":"tools","tabs":["files"],"active":"files"}},"right":null,"bottom":null}
```

树沿用 v1。分支含 `kind="split"`、`id`、`axis`（`horizontal` 或 `vertical`）、`ratio`、`first`、`second`。空组的 `active` 为 null。三个边栏字段都要写，缺省边栏值为 null。缩放、锁定和拖动预览不持久化。

`DockLayout::from_json` 也接受仅有 `version: 1` 和 `root` 的旧布局。每棵树含根最多 32 层，节点 ID 和面板 ID 分别全局唯一，比例在 0.1 到 0.9 之间，尺寸在 96 到 1,000,000 点之间。错误返回 `DockError`。应用读写文件，恢复时可用 `reconcile_panels` 对齐已注册面板，再创建 `DockState`。

## 验证

```sh
moon check packages/nativebit/dock/layout packages/nativebit/dock/signal --deny-warn --target all
moon test packages/nativebit/dock/layout packages/nativebit/dock/signal --deny-warn --target all
```
