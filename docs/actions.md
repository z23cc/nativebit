# 快捷键、命令面板与多标签应用

[Studio](../apps/studio/view.mbt) 给出了多文档窗口的完整示例。先确定命令编号与文档身份，再把快捷键、菜单和命令面板接到同一组应用操作。

## 用一份绑定驱动按键与提示

[工作台](../apps/workbench_app/commands.mbt)用 `UInt32` 标识命令，[Studio](../apps/studio/view.mbt) 直接传递带文档路径的 `Msg`。两者都使用 [Shortcut](../packages/nativebit/widgets/shortcut.mbt)。下面的 `owner` 是持有快捷键的节点，`execute` 负责处理命令编号。

```moonbit
let jump = @widgets.Shortcut::primary(@engine.mod_ctrl, 'j', 12U).unwrap()
let bindings = [jump]
driver.on_keys(owner, () => bindings.map(k => k.bind(execute))) |> ignore
let hint = @widgets.shortcut_label(bindings, 12U)
let menu = @widgets.menu_action(1UL, "跳转", 12U, shortcut_label=hint)
let command = @widgets.CommandItem::new(12U, "跳转", shortcut_label=hint)
```

例中的固定组合显示为 `Ctrl+J`。跨平台应用应传入宿主的主修饰键，使用 `mod_meta` 时显示为 `⌘J`。用户配置的键位需要处理 `None`，只有可打印 ASCII 字符配合 Ctrl 或 Command 才能用这个构造器。F6、Escape 等功能键继续使用 `chord_key`。

把文档命令注册在编辑器上，把窗口命令注册在根节点上。同一组合键优先交给当前焦点所在的控件。提示从相应作用域的绑定表中取首个匹配项。切换文档后，Studio 还会核对绑定时的文档身份。

## 应用级快捷键表

每个窗口建一个 `CommandRegistry::new(sc, send, driver~)`，在根节点用 `driver.on_keys(root, () => registry.bindings())` 接入。焦点路径上的绑定优先。创建命令时用 `group` 分组，`shortcut` 指定首键，`second` 指定可选的第二键。多键序列和上下文条件需要传入同一信号图上的 `driver`。在[控件目录](../apps/catalog/page_overlays.mbt)的 Overlays 页打开 Keyboard shortcuts，可以按组名、标题或按键搜索，用两个录制框依次设置按键。

`registry.shortcuts()` 列出所有仍在作用域内的命令，包括禁用项。修改前用 `shortcut_owner(first, second~)` 查占用者。设置页会提示冲突。程序调用 `set_shortcut(id, first, second~)` 时，用户设置优先于默认值，后设置的命令接管相同组合，原有的用户绑定被清除。传入首键 `0U` 取消绑定，`reset_shortcut(id)` 恢复默认值。菜单、命令面板和按键同步更新。用户设置的首键不能占用系统菜单的主修饰键加 Q、W、H、O、S。AppKit 菜单只显示序列文字。Web 无法接管浏览器保留的 Cmd+W、Cmd+T、Cmd+N 等组合键。

用 `set_sequence(id, [k, x, y, z], condition="editor and not readonly")` 绑定一至四键。空数组解除绑定。`CommandKeys.keys`、`condition` 和菜单文字保留整个序列，录制框仍编辑前两键。删除某一键也会删除其后各键。序列和单键共用前缀时，匹配器等下一键。每次等一秒，超时或按错时执行已匹配的最长完整命令，再把剩余按键依次交还普通输入处理。没有完整命令时交还全部按键，交还时不会启动新序列。Escape、失焦和开始组字则直接取消。等候期间 `pending_shortcut()` 返回首键，`shortcuts(after=first)` 列出候选。

用 `registry.key_context(node, () => ["editor", "readonly"])` 给节点指定上下文。匹配时从焦点往外查找，最内层命中的绑定优先，同层按注册顺序。没有焦点时查根节点。名称由英文字母、数字、点、下划线和短横线组成，区分大小写。保留字 `not`、`and`、`or` 按此顺序降优先级，支持括号。`when` 用来引出条件。条件最长 192 个 UTF-16 单元。用 `sequence_owner(keys, condition~)` 查冲突，只有相同序列的条件可能同时成立才冲突。合计超过 8 个不同名称时保守地报告冲突。

应用自行保存 `export_shortcuts()`，注册命令后用 `import_shortcuts(text)` 载入。每行依次是十进制命令编号、两至四个键码和可选的 `when 条件`，用空格分隔。单键的第二个键码写 0，解除绑定写 `0 0`。空文本清空设置。重复编号和冲突只取第一条有效记录。未知编号、语法错误或超过 256 个 UTF-16 单元的行会被跳过，返回拒绝行数。

## 鼠标侧键和大写锁定

`driver.on_navigation(node, button => ...)` 接收后退和前进按下，从命中的节点向外传递，返回 `true` 表示已处理。在网页上，只有同步接手才拦截浏览器自己的导航。穷举 `PointerButton` 的应用需补 `Back`、`Forward`，`Aux` 只表示中键。Linux 使用 8、9 号侧键，F13 到 F20 可用 `@signal.key_position` 查键码。

桌面在窗口激活时即可读取 `manager.caps_lock()`。网页用 `connectWindow` 和 `entry.caps_lock()`，收到键盘或指针按下事件之前以及窗口失焦后返回 `None`。设备不提供状态时也是 `None`。

## 从声明到执行

用 `CommandItem::new` 指定稳定的命令编号与显示名称。把 `CommandPaletteModel::closed()` 放进当前窗口的 Signal，调用 [Ui::command_palette](../packages/nativebit/widgets/command_palette.mbt)，由 `items` 提供可选命令，`on_run` 根据编号执行操作。过滤会改变显示顺序，因此不能把列表位置当作命令编号。可用性取决于当前文档时，执行前再核对一次。

在 `items` 内读取 Signal 的 `get()`，更新数据时发布新值。查询不变时，重排后仍按 ID 选中原命令。若命令消失，选中位置会收进新的有效范围。查询改变后从首项开始。方向键和翻页复用当前排序，输入法组字期间保留已提交文本的结果。

给 `command_palette` 传 `options=CommandOptions::new(details=...)`，按 ID 返回 `CommandDetails::new(group~, keywords~, enabled~, checked~)`。相邻同组共用标题，空组名不显示标题。搜索时平铺结果，避免组名打断相关性排序，隐藏关键词匹配排在可见文字之后。禁用项可见，光标跳过，全部禁用时回车无效。使用 `registry.palette(ui, sc, key, model)` 可直接显示命令的启用与勾选状态，原有 `registry.items()` 只列可用命令。

应用自行检索时，传入 `CommandOptions::new(searching=() => busy.get())`，读取 `model.get().query` 发起检索。等待期间保留上一批结果，完成后按 `items` 原顺序显示，保留仍存在的活动 ID。应用负责丢弃过期响应。

`CommandOptions::new(row_height=52, row=..., header=...)` 的[绘制约定](headless.md#搜索和选择)与选择器相同。行键是命令 ID，`active()` 表示当前高亮，`selected()` 表示勾选或单选选中。只绘制图文，行内按钮不可达。检索和读屏仍使用命令标题。

## 按窗口注册扩展

[Studio 的实现](../apps/studio/extensions.mbt)把项目、编辑器和控制台分别注册到一个
[`ExtensionHost[Msg]`](../packages/nativebit/extensions/host.mbt)。扩展与应用一起编译，
在同一进程内运行，只适用于受信任的代码。窗口级操作共用一份命令定义。
跟文档身份绑定的保存、关闭等操作仍由编辑器校验文档编号。

在 `moon.pkg` 中导入 `z23cc/nativebit/extensions`、`z23cc/nativebit/widgets`、
`z23cc/nativebit/signal`、`z23cc/nativebit/engine`，并将
`z23cc/nativebit/dock/signal` 别名设为 `@dock`。下面的应用消息是 `ShowLogs`，
`send` 把它交给应用处理，`build_logs` 在传入的作用域和父节点下创建面板。

```moonbit
let host = @extensions.ExtensionHost::new(owner, send)
let keys = @widgets.Shortcut::primary(@engine.mod_meta, 'l', 10U).unwrap()
let show = @widgets.Command::new(10U, "显示日志", ShowLogs, shortcut=keys)
let logs = @dock.Panel::new("logs", "日志", build_logs)
guard host.install("tools", commands=[show], panels=[logs]) else { return }
host.bind_dock(state)
driver.on_keys(root, () => host.bindings()) |> ignore
ui.command_palette(owner, 901UL, model, () => host.items(),
  id => host.run(id) |> ignore) |> ignore
```

- 安装前准备好所有面板。把 `dock_view` 的标题和内容回调分别接到
  `id => host.panel_title(id)` 和 `(sc, body, id) => host.mount_panel(sc, body, id) |> ignore`。
  只需要命令或面板时可以单独使用 `CommandRegistry` 或 `PanelRegistry`。
- 同一宿主内，重复的扩展名、命令编号、快捷键或面板编号会使整次安装失败。
  `enabled` 可读取信号。禁用时保留编号和键位，执行前再次检查。
  另行绑定的按键由应用自己协调。
- `activate` 在注册成功后获得扩展的作用域。用 `scope.on_cleanup` 释放订阅和资源。
  `host.uninstall("tools")` 或关闭窗口会释放该作用域。旧的快捷键回调随注册失效。
  `run(id)` 查找当前注册，应用应为不同操作分配不同的稳定编号。
- [工作区恢复](workspace.md)只保存布局与窗口大小。扩展重新加载时由代码提供面板标题和内容。

## 选择合适的控件

- [分段选择与单选组](../packages/nativebit/widgets/checkable.mbt)共用 `Choice`、单选语义和焦点逻辑。短标签可用等宽的 `segmented_control`。长标签可用纵向的 `radio_group`。Tab 进入选中项，方向键跳过禁用项。切换内容面板时仍应使用标签页。
- [Select](../packages/nativebit/widgets/select.mbt) 适合较长的固定选项集。挂载期间保持选项及顺序不变。展开后，`visible_rows` 决定挂载多少行。Page Up 和 Page Down 只在展开时翻页。回车确认，Escape 取消。参见 [Gallery](../apps/gallery_app/gallery.mbt) 的 Choices 和 Schedule。

## 标签的所有权

每份文档保留自己的 ID、编辑缓冲和保存状态。将 [布局](dock.md) 中的面板 ID 映射到该文档。重新排序或切换标签时保持 ID 稳定，后台任务的结果按启动时的 ID 投递，避免写入用户后来切换到的文档。

## 模块订阅与生命周期

为独立面板创建 `Scope::child()`。面板卸载时调用 `dispose()`，保留在窗口级的文档状态仍可用于重新挂载。需要随面板取消的工作可以交给 [FrameWork::tasks](../packages/nativebit/signal_work/tasks.mbt)。需要在后台继续的工作由窗口持有，收到回执时核对文档 ID 和任务编号。可运行 [任务测试](../packages/nativebit/signal_work/tasks_test.mbt) 查看作用域释放和迟到回执的处理。

旧版 `ActionCatalog` 与 `ModuleSet` 的示例保存在[迁移前的指南](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/actions.md)。

## 设计取舍与验证

- [Rune 的分段控件](https://github.com/anomalyco/rune/blob/5179a24ce6bba6f65c10e61da08bfb32ce054dca/crates/rune-headless/src/segmented.rs)按选择含义复用已有行为。[NSH 的示例](https://github.com/longbridge/nsh/blob/58f2f6415d38ed36bb25d62bee5037da32301e80/examples/nsh-gallery-ui/segmented.tsx)展示了等宽排列。NativeBit 在这里支持单选，共用单选组的焦点与无障碍绑定，样式由当前主题提供。
- [Rune Listbox](https://github.com/anomalyco/rune/blob/5179a24ce6bba6f65c10e61da08bfb32ce054dca/crates/rune-headless/src/listbox.rs)和 [NSH Listbox](https://github.com/longbridge/nsh/blob/58f2f6415d38ed36bb25d62bee5037da32301e80/crates/nsh-base/src/listbox.rs)区分高亮、禁用与确认。NativeBit 让焦点留在触发器上，用窗口内的选项创建行，滚动时保留重叠行。测试比较 100 项与 10,000 项在相同可见行数下的订阅数，并在关闭后检查释放。
- [NSH 的命令搜索](https://github.com/longbridge/nsh/blob/58f2f6415d38ed36bb25d62bee5037da32301e80/crates/nsh-base/src/command.rs)启发了增量过滤。仅当数据源不变且新查询延长旧查询时，才对上次命中的项重新评分。退格或换源后全量计算，分数相同且标题等长时仍按原始顺序排列。
- [GPUI 的动作](https://github.com/zed-industries/gpui/blob/3a887c8b1ecff68d0783a5383626f877ffda44fb/docs/src/concepts/actions.md)和[焦点分发](https://github.com/zed-industries/gpui/blob/3a887c8b1ecff68d0783a5383626f877ffda44fb/docs/src/concepts/focus.md)将操作与触发方式分开。NativeBit 沿用 Signal 的 `on_keys`，由节点的作用域负责注销。测试对焦点内外的同一组合键分别验证处理者。

## 派生值与异步加载

下面四段放在同一处。用 `sc` 表示页面作用域，`ui` 和 `parent` 表示当前界面和父节点。
[目录页](../apps/catalog/page_data.mbt)中可以试用加载、失败和重试。

**允许手动选择。** 列表变化后，`writable_memo` 在下一次读取时重新计算，即使还在同一批更新里。默认值与上次相同也会覆盖手动选择。编辑表单时也可用记录的字段作默认值。

```moonbit
let rows = sc.signal(["首页", "日志"])
let selected = sc.writable_memo(() => rows.get().get(0))
selected.set(Some("日志"))
```

**给后代提供值。** 用同一个键沿作用域向上找，最近的提供者优先，找不到就用默认值。绑定在构建时提供。需要响应更新时，传入信号或读取函数。

```moonbit
let choice = @signal.ContextKey::new(() => (None : String?))
sc.provide(choice, () => selected.get())
let detail = sc.child()
let read = choice.get(detail)
```

**加载当前选择。** 这里只演示立即返回。实际任务拿到 `run` 后可用 `progress` 报告 0 到 1 的进度，用 `on_cancel` 登记一个停止回调，完成时调用一次 `finish`。参见[任务队列示例](../packages/nativebit/signal_work/async_value_test.mbt)。

```moonbit
let report : @signal.AsyncValue[String, String] = detail.async_value(run => {
  guard read() is Some(name) else { return run.skip() }
  run.finish(Ok(name + "已就绪"))
})
```

启动时同步读取的信号决定何时重载。来源变化或调用 `refetch()` 后，旧请求的后续回执立即失效，即使在启动回调里重试也一样。一次批更新只启动一次新请求。`report.set(value)` 直接采用手动结果并取消当前请求。释放作用域也会取消请求。

`report.get()` 返回 `Idle`、`Loading(上次结果, 进度)`、`Ready(结果)` 或 `Failed(错误, 上次结果)`。没有选中项时用 `skip()` 清空上次结果，回到 `Idle`。

**显示结果。** 默认首次加载显示转圈，失败时用 `message` 把错误转成提示并提供重试按钮。可传入 `loading` 和 `failed` 自定义这两处内容。`failed` 只接收应用通过 `finish(Err(error))` 报告的错误，构建函数不抛异常。刷新期间和刷新失败时保留已有视图，绑定读取函数即可更新内容。

```moonbit
ui.async_view(detail, parent, 401UL, report, (s, box, text) => {
  ui.text(s, box, text, size=14, color=p => p.text_primary) |> ignore
}, message=e => e) |> ignore
```
