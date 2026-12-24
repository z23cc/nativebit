# 虚拟列表

`Ui::list` 适合固定行高，`mount_var_list` 适合需要编辑记录和锚点恢复的变高列表。需要吸顶、共用滚动条或横排时用 `Ui::lazy_list`。在组件目录的 Data 页可以试用。

- 竖排时 `item_pt` 是行高。设置 `measured=true` 后它是估计值，行高由内容决定。`headers` 返回从零开始、升序且不重复的标题行号。标题仍是原来的行，下一个标题会把它推出视口。
- 聊天记录用独立竖排的 `Ui::lazy_list(..., anchor_mode=BottomAnchor)`，第 0 行在底部，行号向上递增。内容不足一屏时靠下，条数或视口高度变化时保持距底部的距离。上下键和翻页键按屏幕方向移动，Home 到第 0 行。横排和共用页面仍按通常顺序，底部模式不用吸顶标题。已有的 `mount_var_list` 的 `BottomAnchor` 保持原数据顺序，跟随末行。
- 同一页可在 `scroll_area` 的 `viewport` 内依次放页头、几个列表和页脚。每个列表传 `page=area.scroll`，只由页面滚动，列表上方变高时会保留眼前的位置。无需独立视口时不用传 `viewport_h`。
- 横排用 `vertical=false`，`item_pt` 是固定宽度，`viewport_h` 是视口高度。用左右键、滚轮或横向触控板手势浏览。两个方向都支持 Home、End、回车和空格。PageUp 和 PageDown 按完整可见的行数翻页，扣除吸顶标题遮挡的部分，至少移动一行。
- 对独立视口调用一次 `list.scroll.snap(item_pt=40)`，松手且惯性结束后对齐到最近的固定间距。省略间距则按页对齐，横排加 `vertical=false`。开启减少动态效果时直接对齐，不播放动画。

## 按子节点吸附

对普通滚动容器调用 `area.scroll.snap(children=Center, vertical=false, near=18)`，横向滚动结束时若离某张卡片的居中位置不超过 18 点就吸附。省略 `near` 则总是吸附。用 `Start` 对齐起边，`End` 对齐末边。取直接子节点的实际布局，适用于卡片宽度不一、有间隔、尺寸会变化的情况。传入 `children` 时忽略固定间距。等系统惯性结束才移动，手指重新按住即可中断。

## 行内输入

`Ui::list`、`Ui::lazy_list` 和数据表等控件自动保留含焦点的行。直接使用 `mount_virtual_list` 或 `mount_var_list` 在行内有输入框时，挂载后调用一次 `list.keep_focus(driver)`。滚出窗口时最多多留一行，`window()` 不计它。继续输入会把行带回视口，Tab 和 Shift+Tab 走到相邻记录的控件。切换焦点、删除记录后释放屏幕外的旧行。可筛选的列表请绑定记录键，避免编辑落到同一行号的新记录。

## 多列等宽单元格

`Ui::lazy_grid` 按容器宽度和 `min_cell_width` 自动分列，`item_pt` 是行高。只挂载与视口相交的行，最后一行保持列宽。列数最少为一，最多为 1024。`active`、`selected`、`render_cell` 和 `on_activate` 使用从零开始的项目序号，返回的 `LazyListHandle` 按行计数。调整宽度后光标仍指向同一项。

左右键在行内移动并跟随阅读方向，上下键按列移动。输入文字按 `item_label` 前缀查找，包括屏幕外的项目。读屏使用相同的标签和项目总数。回车、空格或点击选中当前项。Data 页可按编号查找构建记录。

## 从指定行开始，加载两端和预取

创建列表后调用 `list.into_view(60)`，在第一次布局时显示第 61 行。`active` 设置光标，`-1` 表示没有光标。独立视口会在挂载时显示初始光标。共用页面滚动时，初始光标不会滚动页面，之后改变光标才会滚动。列表和行节点的 `into_view` 都为吸顶标题留出空间。

`window()` 响应式返回视口相交的原始行范围，左闭右开，包含部分可见和被标题遮住的行。下面按进入范围标记已读。若要严格判断已读，可在行内调用下方的可见比例观察。`load(true)` 加载上一页，`load(false)` 加载下一页，`warm` 预取接下来的 12 行。应用按页去重，插入前一页后按记录键重新定位。行内容应通过绑定读取当前记录，使用 `row_key` 和 `index_of` 让点击跟随记录。

```moonbit
fn observe_builds(
  sc : @signal.Scope,
  list : @signal.LazyListHandle,
  count : () -> Int32,
  load : (Bool) -> Unit,
  warm : (Int32, Int32) -> Unit,
  read : (Int32) -> Unit,
) -> Unit {
  sc.effect(() => {
    let (a, b) = list.window()
    guard b > a else { return }
    let n = count()
    if a == 0 {
      load(true)
    }
    if b == n {
      load(false)
    }
    if b < n {
      warm(b, (b + 12).min(n))
    }
    for i in a..<b {
      read(i)
    }
  })
}
```

## 可见比例和连续停留

在 `render_row` 里取 `let read = driver.watch_visibility(row, threshold=0.6, dwell_ms=250)`。行作用域内的 effect 读取 `read()`，得到面积可见比例和是否连续满足条件。离开阈值、窗口隐藏都会重新计时。所有节点共享最近一次到期唤醒。

默认以最近有滚动范围的裁剪容器为界，否则用窗口。传 `ancestor=panel` 指定祖先，`margin=12` 向外扩 12 点，负数向内缩。其他裁剪边界仍生效。按布局后的矩形计算，包含吸顶行的裁剪，不判断浮层或不透明兄弟节点的遮挡。未挂载的行没有矩形。

## 下拉刷新

`let read = list.scroll.pull_refresh(threshold=64, done => load(done))`。在顶端下拉时，用 `read().0`（0 到 1）驱动进度提示，达到阈值并松手后调用一次 `load`。提前松手或取消手势会复位。加载期间保持满格，`read().1` 为真，成功或失败后调用 `done()` 复位。节点销毁后的完成通知无效。

此方法占用该节点的 `on_wheel`，只接收有开始和结束阶段的精确手势（macOS 触控板、Web 触摸），滚轮和惯性不会触发。另提供刷新按钮供键盘、读屏和没有该手势的宿主使用。

[可运行示例与测试](../packages/nativebit/widgets/pull_refresh_test.mbt)

## 看板

`Ui::board` 读取应用提供的列名和每列的卡片 ID。列名需要唯一且稳定，卡片 ID 在整个看板内唯一。
`draw_card` 的最后两个参数分别表示这张卡片已被拿起、插入线在它前面。看板负责画线、滚动和播报，应用负责画卡片。

用空格或回车拿起和放下，方向键移动，Home 和 End 到列首和列尾，Esc 放回。左右键按屏幕方向移动。
也可以拖到两张卡片之间、列头（放到最前）或末尾的空白处。拖到边缘会滚动。
提供 `on_column_move` 后，可以拖动列头或按 Alt 加左右键移动焦点所在列。

接受移动时，在 `on_move` 内同步更新数据。先从 `BoardMove.from_column` 删除 `from_index` 处的卡片，
再插入 `to_column` 的 `to_index` 处。下标从零开始，`neighbor` 是插入后紧跟它的卡片 ID，列尾为 `None`。
焦点随卡片移动。拒绝时保持数据不变，焦点回到原位。列移动也由应用同步更新。
可运行示例在[目录的 Data 页](../apps/catalog/page_data.mbt)。

## 数据表格与多级表头

`Ui::data_grid` 在固定行高的虚拟列表之上同时虚拟化列：无论有几千还是上万列，每行只挂载与水平视口相交的自由列以及两侧固定列，读屏仍拿到完整列数和真实的 1 基列号。行高始终取固定的 `metrics.row_h_pt`，不随单元格内容或当前挂载了哪些列变化，横向滚动不会引起行高跳动。方向键、`Home`、`End`、`Cmd/Ctrl` 加方向键或 `Home`/`End`（配合 `Shift` 扩选）、范围复制、过滤行 `Tab` 切换和 `F2` 行内编辑都可直接落到尚未挂载的列并自动滚入视口，RTL 下按行内起点镜像。编辑中的单元格无论纵向还是横向滚出视口都会保留草稿，滚回时恢复且不抢焦点。

`GridFeatures::new` 的 `header_groups` 按列 ID 返回从顶到底的组路径（如 `["2026", "Q1"]`），`filters` 绑定列过滤输入行：

- 多级表头在单个固定区（`Left`、`Free`、`Right`）内把相邻同路径的列归并为一段，组标题在横向滚动时吸顶保持可读，无障碍角色报告跨列数。调用 `pin` 固定单列时只移动该列，原组在固定区与自由区各自显示对应组头而不会把整年拖过去；需要整组固定时调用 `pin_group`。拖动组头或按 `Alt` + 左右键会整段移动且不拆散同级邻组，移动叶子列则留在父组范围内。
- 传入 `column_sizes` 后，双击表头分隔线（或在分隔手柄上按回车）按当前挂载行（最多 64 行）与表头自适应列宽；若应用能直接算出全表列宽，可传 `fit_width`，结果夹在 `min_column_width` 与 `resize_limit` 之间。单独调用 `Ui::data_grid_header` 不带滚动监听时会按同一列计划挂载全部列。
