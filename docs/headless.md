# 自定义控件外观

在应用的 `moon.pkg` 导入 `z23cc/nativebit/signal` 和 `z23cc/nativebit/widgets`。可从[组件示例](../apps/gallery_app/)开始。旧版无样式控件的接口见[迁移前的指南](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/headless.md)。

## 一个带状态的按钮

给 [Ui::button](../packages/nativebit/widgets/button.mbt) 传入当前作用域、父节点、稳定键、标题函数和点击回调。保存状态由应用持有。标题函数读取 `saving.get()`，保存期间显示“保存中”，`enabled` 函数返回 `!saving.get()`。操作完成后重新设置状态，按钮会恢复。

## 行为与宿主要求

每个窗口都支持弹层。`RuntimeHost` 在挂载应用时创建窗口根。直接使用 `SceneDriver` 时，调用 `mount_root` 或 `mount_root_in` 创建主内容节点，可用 `driver.root()` 取回。再次挂载会替换主内容并关闭旧弹层。新根的作用域必须独立于即将释放的旧根和弹层。

同一作用域中的控件要使用不同的键。为文本框设置 `label`，即使 `show_label=false` 也要提供有意义的名称。测试时同时检查鼠标、键盘和无障碍操作。

## 统一样式

用 [Palette::light() 或 Palette::dark()](../packages/nativebit/widgets/theme.mbt) 选择配色，并在 `Ui::new` 中传入 `palette` 和 `metrics`。尺寸和间距由布局决定，见[控件接口](../packages/nativebit/widgets/pkg.generated.mbti)。

## 响应式布局与动效

在布局绑定内读取 `ui.driver.watch_viewport()`，可在窗口尺寸变化时更新几何信息。事件处理器只需要读取一次时用 `viewport()`。工作台在宽度小于 640 点时，通过 `ui.responsive_stack` 切换为上下布局，复用带键的两个面板，保留编辑器的焦点和组字状态。

对随侧栏宽度变化的网格，将可用宽度绑定到 `ui.adaptive_columns` 的 `width`。未提供时按窗口宽度计算。列数取决于最小列宽、列间距和上限。例如最小列宽 180 点、间距 12 点，三列至少需要 564 点。

[工作台按钮](../apps/workbench_app/view.mbt)通过 `ui.transition(node, ext, specs)` 为背景色和按下时的缩放设置弹簧。传入同一窗口安装的 `WorkbenchExt`，用扩展帧流程提交。动画作用于绘制和变换，布局几何仍由布局绑定决定。用空数组移除该节点的过渡。

```moonbit
let config = @engine.SpringConfig::snappy()
ui.transition(panel, ext, [
  @engine.SpringSpec::new(Opacity, config),
  @engine.SpringSpec::new(Bg, config),
]) |> ignore
```

自定义宿主可调用 `ext.set_reduced_motion(true)` 直接呈现目标状态，恢复时传入 `false`。工作台在 macOS 和 Windows 打开窗口时读取系统偏好，并在事件循环中更新。Web 监听 `prefers-reduced-motion`，卸载时移除监听器。

## 搜索和选择

给三种选择器传入 `SelectParts::new(row_height=52, row=..., header=..., tag=...)` 可绘制双行联系人等内容。行高按 pt 计算，全列表统一，非有限值或不足 1 pt 时沿用主题。内联的 `select` 用 `visible_rows` 控制页长，浮层还会按窗口空间缩短每页。

`row(scope, parent, key, active, selected)` 在键挂载时构建一次。在颜色或文本绑定中调用 `active()`、`selected()`，禁用状态按键从选项读。分组标题 `header(scope, parent, name)` 用 `name()` 读组名，高 22 pt。多选的 `tag(scope, parent, key)` 只画标签内容，删除按钮、方向键和退格键由控件处理。只放图文，行内按钮无法获得焦点。搜索、前缀定位和读屏仍使用原标签。

[Ui::select](../packages/nativebit/widgets/select.mbt) 通过稳定键读取和提交选项。命令搜索使用[命令面板](actions.md)，过滤和高亮行为可对照[测试](../packages/nativebit/widgets/command_palette_test.mbt)。

当用户需要输入关键词时，改用 [Ui::combo_box](../packages/nativebit/widgets/combo_box.mbt)。触发器显示已选值，打开后焦点进入浮层中的独立搜索框。输入法组字期间保留当前结果。使用上下键或翻页按钮浏览，回车确认，Escape 或 Tab 取消并返回触发器。只有确认后才会调用 `on_pick`。

```moonbit
let city = sc.signal(1UL)
let model = sc.signal(@widgets.SelectModel::closed())
let cities = [
  @widgets.SelectOption::new(1UL, "London"),
  @widgets.SelectOption::new(2UL, "Tokyo"),
  @widgets.SelectOption::new(3UL, "Sydney"),
]
ui.combo_box(
  sc, parent, 90UL, "City", () => cities, () => city.get(),
  key => city.set(key), model, search_label="Find a city",
) |> ignore
```

## 表单验证

[Form](../packages/nativebit/widgets/form.mbt) 按注册顺序验证已提交的文本。在同一张信号图中创建表单和文本缓冲区，缓冲区的生命周期至少与表单一样长。[Gallery](../apps/gallery_app/gallery.mbt) 的名称输入框使用以下绑定。

```moonbit
let form = @widgets.Form::new(sc, ui.driver)
let name = form.field(draft, @widgets.required("Enter a name"))
let input = ui.text_input(
  sc, parent, 5UL, draft,
  label="Display name",
  error=() => name.error(),
  on_submit=text => if form.submit() { save(text) },
)
name.bind(input) |> ignore
```

`bind` 为输入框注册失焦处理和错误定位。验证函数返回空字符串表示通过，也可以读取其他已注册字段。失焦、调用 `touch()` 或提交后才显示错误。提交失败会聚焦首个可聚焦的无效字段。输入法仍在组字时，提交返回 `false` 并保留焦点。用 `can_submit()` 读取状态，用 `reset_validation()` 隐藏错误并保留草稿。

## 日期选择

[Ui::date_picker](../packages/nativebit/widgets/date_picker.mbt) 需要支持浮层的根节点。用 `CalendarDate::new(2026, 12, 22)` 创建公历日期，非法日期返回 `None`。日期不带时区，`iso()` 返回 `YYYY-MM-DD`。应用传入当前值的读取函数和确认回调，`min` 和 `max` 都包含端点。左右移动一天，上下移动一周，Page Up 和 Page Down 切换月份。Enter 或空格确认，Escape 或点击外部取消。

`calendar` 和 `range_calendar` 的 `months` 指最多并排显示的月数（1–12），`width` 是总宽度。控件通过 `watch_layout` 测量可用宽度，放不下时减少月数。点击标题或按 Alt+↑ 进入月份页，再按一次进入年份页。方向键、Home、End、Page Up 和 Page Down 移动光标，Enter 返回日历，Escape 撤销浏览。

单日选择器保留原有的非空回调。传入 `empty` 和 `on_clear` 即可清空，空值时不调用 `selected`。`date_range_picker` 用 `DateRange?`，选第二个端点时按先后排序并提交。两者均可用 `presets` 传入名称和值，由应用计算“今天”等日期。`date_time_picker` 使用 `CalendarDateTime?`，按 Apply 一次提交日期与时间。上下限按整个值比较，只有边界日限制时间。`iso()` 返回不含时区的本地钟面时间 `YYYY-MM-DDTHH:MM:SS`。后两种选择器清空时返回 `None`。三个选择器都可传入 `open` 信号控制浮层。

## 分栏布局

横向两栏用 `Ui::split_pane`。纵向两栏或多栏用 `Ui::panels`，`vertical=true` 从上到下排列。应用用信号保存固定顺序、固定数量的 `Panel` 数组，`on_resize` 写回数组，`on_commit` 在松手时保存。用 `Panel::new(size=180, min=80, max=300)` 指定期望宽度，省略 `size` 共享余量。`fixed=true` 不让出空间，空间不足时保留最小值并裁剪。用 `panel.with_hidden(true)` 隐藏并保留尺寸。窗口变化不会写回。方向键、Page Up/Down、Home、End 调整分隔条，双击恢复初始尺寸。

[导航页示例](../apps/catalog/page_navigation.mbt) 把第二个 `master_detail` 放进第一个的详情区。外层控制文件夹，内层控制邮件，选中值为 `0UL` 时只保留相应列表。外层关闭标题栏，在邮件列表提供返回文件夹的按钮。两层各按自己的可用宽度决定是否并排，窄屏用 Alt+← 从邮件退到列表，再退到文件夹。

在面板内保存 `let rect = ui.driver.watch_layout(panel)`，在子节点的 `bind_layout` 内读 `rect().w` 选择布局。首次测量前宽度为零。让父级决定面板宽度，子节点不反过来改变它，宽度变化时同一帧内只补一次布局。

底部 `Ui::sheet` 传入 `heights=[200, 400, 600]` 后自动显示手柄。初始高度取最接近 `size` 的档位，快划移动一档，慢拖就近停靠。允许外部关闭时，拖出最低档三成即可关闭。列表仍在内容区滚动。

## 窗口之间拖放

在应用中建一次 `let group = @widgets.DragGroup::new()`，把它交给两个窗口。来源调用 `ui.draggable(card, group, () => item)`，目标用 `let over = ui.drop_target(row, group, can_take, take)`，绘制高亮时读 `over()`。进入其他窗口时按该窗口已显示的画面命中，从内向外找第一个接受者。松手时再判断一次，先清高亮再调用 `take`。按 Esc、关闭来源或移除目标都不会投递到失效节点。

传递的值留在应用内。macOS 和 Windows 用捕获的指针坐标查找窗口。Linux 通过 GTK 跟踪跨窗口位置，只认本进程发起的同一次拖动。部分 Wayland 合成器在接管后不转发 Esc，此时拖到窗口外松手即可取消。需要拖到其他应用时，传 `external` 提供可导出的文字、链接、图片或文件。指针离开且没有命中目标时，显式导出优先。独立网页之间不能共享这个组。

## 鼠标光标

[SceneDriver::bind_cursor](../packages/nativebit/signal/cursor.mbt) 给一个节点及其内容指定光标。读取函数收到指针在该节点布局坐标里的位置、节点的矩形，以及拖动是否从这个节点开始，返回 `CursorKind`，返回 `None` 则交给外层节点决定。

```moonbit
driver.bind_cursor(edge, at => {
  let x = at.x - at.rect.x
  if x < 6.0 || x > at.rect.w - 6.0 {
    Some(ResizeLeftRight)
  } else if at.dragging {
    Some(ClosedHand)
  } else {
    Some(OpenHand)
  }
})
|> ignore
```

离指针最近的一个说了算：绑定了光标的节点、文本框的 I 形光标，或可点击的控件。可点击的控件用平台自己的样式，网页上是手形，桌面上是箭头。拖动期间光标不变，直到松开。从链接上开始拖动文字时，成为选区之前仍是手形。禁用的节点里没有自己的光标。都没有指定时，桌面窗口显示应用用 `SignalHost::set_cursor` 设的光标。

`split_pane`、表格列宽手柄、停靠面板的分隔条、排序手柄、底部面板的把手、`zoom_pan` 和可选择的文字（`Ui::selectable`、`Ui::text_view`）已经绑定。Windows 没有抓取手形，改用四向箭头。macOS 15 之前没有斜向缩放光标，改用箭头。

## 虚拟表格

[Ui::data_grid](../packages/nativebit/widgets/data_grid.mbt) 把表头和可见行放在同一个横向滚动区内。列 ID 和顺序在创建时确定。用 `width` 和 `height` 读取当前视口尺寸，`column_width` 按列 ID 返回覆盖宽度。返回 `None` 恢复该列的初始宽度，非正值表示与其他弹性列均分剩余宽度。Home 和 End 移到首尾，Page Up 和 Page Down 按当前可见高度翻页。

传入 `column_sizes=sc.signal({})` 后，初始宽度为正的列会显示调宽手柄。拖动期间表头和单元格一起预览，松开后按列 ID 写入新的映射。Escape 取消拖动，左右键每次调整 8 pt，Home 清除该列的覆盖值，恢复 `column_width` 或默认宽度。弹性列继续分配剩余空间。自定义表头可在 `DataGridLayout::new` 传入 `resize_limit`，为其他列留出空间。

把 `cursor` 和 `selection` 分别绑定到两个 `Signal[UInt64?]`，保存活动行和已选行的稳定键。排序和过滤后，`row_key` 与 `index_of` 必须对应同一份数据。过滤掉当前行时保留键，清空选择时写入 `None`。需要自定义行内容和滚动行为时，可像 [Explorer](../apps/explorer_app/view.mbt) 一样复用 `DataGridLayout` 和 `Ui::data_grid_header`。

## 文件树

小型目录可用 [Ui::tree](../packages/nativebit/widgets/tree.mbt)。大目录用 `Ui::tree_view` 并传入 `viewport_h`，窗口变化时用返回值的 `set_viewport_h` 更新可见高度。预先按父节点在前的顺序排列 `TreeItem`，为每项分配非零唯一键。应用负责更新展开状态与选中键。若子项按需加载，可在 `on_expand` 中读取并插入它们。对大量数据，在传入控件前缓存列表，避免每次读取都重新生成。

方向键和翻页跳过禁用项。收起分支时，焦点跟随可见祖先。无障碍树以列表和选项表示各行，分支按钮名称包含展开或折叠操作。当前 NBAX 不传递树的层级。

## 弹层与菜单

[菜单](../packages/nativebit/widgets/menu.mbt)通过命令编号回调应用。[浮层](../packages/nativebit/widgets/overlays.mbt)负责弹出内容。关闭弹层后应检查焦点是否返回触发控件。滚轮只作用于指针下最上面的一层：指针停在弹层上时，后面的页面不会滚动，弹层自己没有滚动区域也一样。

[Ui::popover](../packages/nativebit/widgets/popover.mbt) 将非模态面板锚定到带唯一键的触发控件。由应用保存打开状态，在 `on_dismiss` 中将它设为 `false`。默认情况下，Escape、点击外部或锚点消失都会请求关闭。面板内容使用 `build` 提供的作用域，关闭时释放。用 `label` 为面板命名。可在宽屏 Gallery 的 Layers 页打开 Preview message，检查焦点进入、选择消息与取消。

传入 `fade_out=ext` 可让弹层在关闭时淡出。退出中的面板不再接收输入。最后一帧成功提交后，下一帧边界执行 `on_exit_done`。淡出期间重新打开会创建新面板并取消旧面板的完成回调。

支持独立弹窗的桌面宿主通过 `RuntimeHost::set_popup_host` 提供工作区与缩放比例，在提交父窗口时读取 `Scene::popup_packets()`，只在父帧成功后显示这一组画面。锚定弹层和右键菜单按锚点所在屏幕的工作区翻转与收缩，背景模糊改用不透明的着色。父窗口保留焦点、按键和无障碍树。应用可用 `driver.set_popups_enabled(false)` 限制在窗内。macOS 和 Windows 的 Signal 窗口默认启用此能力。Windows 弹窗使用不激活的工具窗口，不出现在任务栏或 Alt+Tab 列表中，鼠标、输入法和无障碍命中按弹窗所在屏幕的 DPI 换算。创建子窗或提交子窗画面失败时，本次打开的菜单改回窗内绘制。主窗重试或重排时，菜单保留原位。移动、隐藏、最小化、失焦、切换屏幕或空间时立即收起。Web、快照和无头驱动仍在窗内绘制。

## 验证

在仓库根目录运行 `moon test --target all packages/nativebit/widgets`。
