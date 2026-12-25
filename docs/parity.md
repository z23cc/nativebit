# 组件对照表

[文档目录](README.md) · [控件接口](../packages/nativebit/widgets/pkg.generated.mbti) · [组件目录应用](../apps/catalog/)

本表把 NativeBit 的控件和绘制能力与三个项目逐项对照。改动某项能力时，在同一次提交里更新这一行。对照的版本固定如下，升级对照版本时要重新核对全表。

| 项目 | 提交 |
|---|---|
| [longbridge/nsh](https://github.com/longbridge/nsh/tree/d5c9c3c45999f83fd8c6673f4c96cc2fc0f86d63) | `d5c9c3c` |
| [anomalyco/rune](https://github.com/anomalyco/rune/tree/fe9b5cfd5409a32d66958d3ecad4645197ae2c75) | `fe9b5cf` |
| [zed-industries/gpui](https://github.com/zed-industries/gpui/tree/cdd4e3f8a47e338e8a0f0142f8072668e9612cc6) | `cdd4e3f` |

**状态**一栏的含义：

- **有** · 已合入，附接口名。
- **部分** · 已有基础，缺的部分写在说明里。决定不补的能力列在[这一轮不补的能力](#这一轮不补的能力)。

“有”只表示行为和键盘路径已经实现并有测试，不表示外观或性能与对方相同。

## 按钮与标签

| 组件 | 状态 | 说明 |
|---|---|---|
| Button | 有 | `Ui::button`，四种表面和六种色调。`custom_button` 允许应用自绘内容并通过 `ButtonState` 读取前景色与悬停、按下、焦点和禁用状态，须提供读屏名称。`busy_button` 忙时保留宽度和焦点，忽略重复操作，读屏名称附加 `busy_text` |
| Toggle、Toggle group | 有 | `Ui::toggle`、`Ui::toggle_group` |
| Link | 有 | `Ui::link`，段落里的链接用 `Ui::rich_text` |
| Copy button | 有 | `Ui::copy_button`，按宿主回执显示结果 |
| Badge、Kbd | 有 | `Ui::badge`、`Ui::kbd` |
| Avatar、Avatar group | 有 | `Ui::avatar`、`Ui::avatar_group`，可加图片，加载中和失败时显示首字母，见[图片与画布](images.md#头像) |
| Card、Description list | 有 | `Ui::card`、`Ui::description_list` |

## 输入

| 组件 | 状态 | 说明 |
|---|---|---|
| Checkbox、Switch、Radio、Segmented | 有 | `checkbox`、`toggle_switch`、`radio_group`、`segmented_control`。复选框 `mixed~` 优先于勾选，切换由应用决定。signal 和 host 的 AxRole 新增 MixedCheckBox，穷举匹配需补分支 |
| Web 表单、链接与粘贴 | 有 | [connectPage](../platform/web/WEB_ABI.md#表单链接和粘贴按钮) 与共享 `signal_page.Port` 的 `field_purpose`、`link_address` 和 `read_paste`，支持密码管理器、键盘类型、浏览器链接操作和点击读取文本 |
| 输入框（Input、Textarea） | 有 | `text_input` 默认支持撤销和重做。对返回的节点调用 `placeholder` 设置占位文字和颜色，`field_colors` 设置光标和选区颜色，`grow_lines` 限制多行输入框的最小和最大行数。到达上限后滚动显示光标，拖选越过边缘会继续滚动。桌面和 Web 可选[拼写检查](#拼写检查) |
| Select、Combobox | 有 | `select` 展开后输入连续字符按前缀定位，跳过禁用项，确认才提交。关闭时保留快捷键。与 `combo_box`、`multi_select` 共用 `SelectParts`，支持分组、固定上下栏、前置节点和清空按钮（触发器上按主修饰键 + Backspace）。上下栏可用 Tab 到达，Esc 关闭 |
| 自绘选项 | 有 | 选择器和命令面板支持自绘行、组标题和统一行高，多选支持自绘标签。保留原标签检索和读屏，行内仅放图文 |
| 键位和键义 | 有 | [键位与字符](images.md#键位和键义)，保留左右修饰键、小键盘和长按信息 |
| 触觉反馈 | 有 | macOS 下 `driver.haptic(Alignment)`、`LevelChange`、`Generic` 请求系统反馈。返回 true 表示已请求，实际反馈取决于设备和设置，其他平台返回 false。`slider` 和 `range_slider` 拖过步进刻度、`split_pane` 拖到边界时可用 `haptics=true` 开启 |
| 游戏手柄 | 有 | [标准布局、焦点和振动](system.md#游戏手柄)，仅前台订阅时读取 |
| 查词 | 有 | macOS [查询选区或指针下的词](system.md#查词)，密码框除外 |
| 系统搜索 | 有 | macOS [Core Spotlight](system.md#系统搜索)，支持冷启动和按账号清除 |
| Slider | 有 | `slider` 和 `range_slider` 支持 `vertical=true`（从下往上，`width_pt` 为轨道长度）、`logarithmic=true`（需 0 < min < max，非法范围禁用）及 `thumb` 回调在滑块手柄上自绘随动内容（如数值气泡或图标，附手柄序号）。对数模式 step 是轨道比例，如 1–100 设 0.5 得 1、10、100。回调、读屏文本和最小间距均为实际值 |
| Date picker | 有 | `date_picker`、`date_range_picker`、`date_time_picker` 均可清空。单日和区间支持应用提供的预设与 `CalendarDay` 自定义日期格内容和读屏附注，日期时间按本地钟面值比较，不带时区 |
| Form | 有 | `FormField` 与校验。内置规则有必填 `required`、正则 `pattern`（与查找栏同一引擎，无回溯）和最短、最长长度 `min_length`、`max_length`，每条规则一条本地化消息；空值只由必填拦截 |
| Calendar | 有 | `calendar`、`range_calendar` 按实测宽度并排显示整月，支持 `CalendarDay` 自绘日期格内容、行高与读屏附注。点击标题或按 Alt+↑ 逐级选择月份和年份 |
| Number input | 有 | `number_input` 和可留空的 `optional_number_input`，支持步进、范围、精度与按住连发 |
| 智能标点 | 有 | [文本框](text.md#智能标点)和富文本编辑器可按地区替换引号、连字符、省略号和双空格 |
| 精确整数输入 | 有 | [`int64_input` 和 `uint64_input`](language.md#精确整数和拖动步进) 保留全部整数位，支持拖动步进 |
| OTP input | 有 | `otp_input`，分格输入、整段粘贴、可遮盖 |
| Time field | 有 | `time_field`，时、分、秒与上下午分段编辑 |
| 地区格式 | 有 | [按需导入的地区格式](language.md#按需导入的地区格式)，日历和输入框共用 Locale |
| IANA 时区 | 有 | [系统时区和固定 TZif 数据](language.md#指定时区)，反查区分不存在和重复的钟面时间 |
| 设备时钟 | 有 | [时区名、短日期模式及绝对期限](system.md#设备时钟和绝对期限)。用户短日期模式限 macOS 和 Windows |
| Multi-select、Tags | 有 | `multi_select`、`tag`、`tag_group`。标签按宽度多行排布，字段随之长高；`max_lines` 限制行数，超出的合入“+N”。方向键按阅读顺序走标签，RTL 镜像。`multi_select` 的搜索框为空时，方向键也能走到标签，退格删除走到的那一个 |
| Shortcut input | 有 | `shortcut_input`、`chord_label` |
| Range slider | 有 | `range_slider`，双滑块不交叉，可设最小间距 |
| Color picker | 有 | [拾色器](color.md) `color_picker`、`color_button`，可单独组合面板、滑条、色样和输入框。屏幕取色由应用提供回调 |
| Emoji picker | 有 | `Ui::emoji_picker`，分组、按名称和关键词检索、肤色、最近使用（由调用方保存）。数据在单独的 `emoji` 包，由 `scripts/generate_emoji.py` 生成，不引用就不会链接；默认只列到 Emoji 16，更新的要用 `newest` 打开 |
| Wheel picker | 有 | `Ui::wheel_picker`，一列或多列，停下时对齐到行，可首尾相接，可禁用某些行；另有 `Ui::date_wheel`（按地区排布年月日列，月末自动修正日期，支持范围与禁用日）与 `Ui::time_wheel`（按地区决定 12/24 小时制与上下午位置，可选分钟越界进位小时） |
| Number pad | 有 | `Ui::number_pad`，数字、小数点、退格（按住清空），可加自定义键，也接收实体键盘输入；`allow_digit` 按当前状态动态禁用单个数字；`secret` 让输入记录不写下按了哪个键 |

直接使用 `TextBuffer` 时调用 `keep_history()` 开启历史。连续输入合为一步，停顿超过 750 毫秒、移动光标、粘贴或删除会分步，输入法一次提交算一步。最多保留 100 步、256 KiB，应用调用 `set_text` 会清空历史。用 Cmd/Ctrl+Z 撤销，Shift+Cmd/Ctrl+Z 或 Ctrl+Y 重做。`select_all_on_focus()` 只在 Tab 或 `focus_id` 切入时全选，点击仍定位光标。密码框允许 Cmd/Ctrl+A 全选替换，禁止复制和剪切，不留历史。

占位文字在输入或组字时隐藏，不能替代标签，也不计入值。读屏分别使用 Web 的 `aria-placeholder`、macOS 的 `AXPlaceholderValue` 和 Windows 的 `HelpText`（工具提示优先）。NBAX v7 的输入框可附带占位文字的字符串池范围，直接构造 `DecodedNbaxNode` 时需补 `placeholder`，无占位文字填空串。

## 导航与弹层

| 组件 | 状态 | 说明 |
|---|---|---|
| Accordion、Collapsible | 有 | `Ui::accordion`、`Ui::collapsible` |
| Tabs、Nav list | 有 | `tabs` 支持 `vertical=true`，上下键切换、Home/End 跳转。另有 `Ui::nav_list` |
| Dialog、Alert dialog | 有 | `dialog`、`Ui::alert_dialog`（默认点击外部不关闭，传 `on_dismiss` 后点外部或按 Escape 均回调关闭而不选动作） |
| Popover、Tooltip、Menu、Context menu | 有 | `popover`、`tooltip`、`menu`、`context_menu` |
| 独立弹窗 | 有 | [弹层与菜单](headless.md#弹层与菜单)在 macOS 和 Windows 使用不抢焦点的子窗口，按锚点所在屏幕的工作区布局。Linux 使用 [GTK 弹层](linux.md)。Web 仍在窗内绘制 |
| Command | 有 | `command_palette` 支持分组、隐藏关键词、禁用与勾选、应用搜索和保留旧结果。注册表用 `CommandRegistry::palette`，见[命令](actions.md) |
| Callout、Empty state | 有 | `Ui::callout`、`Ui::empty_state` |
| Skeleton | 有 | `Ui::skeleton`，传入 `motion` 时有流光，看不见时休眠，减少动态效果时静止 |
| Toast | 有 | `Ui::toast` 显示一条；`Toasts`、`Ui::toast_stack` 支持堆叠、排队、更新、操作和进度。`folded=true` 折叠旧通知，悬停或获得焦点时展开并暂停计时。传 `motion` 后，关闭或到期的通知滑出淡出，其余补位；退场中按钮不再响应，减少动态效果时直接移除 |
| Hover card | 有 | `Ui::hover_card`，指针停留或获得焦点后显示，可移入内容 |
| Sheet、Drawer | 有 | `Ui::sheet`，从四边滑出的模态面板。底部可用 `heights` 指定多档高度，支持拖动、键盘和读屏调整 |
| Menubar、Menu button | 有 | `Ui::menu_bar`、`Ui::menu_button`，菜单栏和菜单支持连续输入定位，F10 或 Windows 左 Alt 单键进入，再按一次或按 Escape 恢复原焦点。`MenuItem` 为此多了 `checked` 字段：用 `menu_action` 等函数构造的不受影响，直接写记录字面量的要补上它 |
| Toolbar | 有 | `Ui::toolbar`，`vertical=true` 纵排，`separator_before` 在项目之前分隔，放不下的项目收进菜单；macOS 另有 AppKit 工具栏 |
| Breadcrumb、Pagination | 有 | `Ui::breadcrumb`、`Ui::pagination`，放不下时中间层级收进菜单，页码改为“3 / 20” |
| Title bar、Status bar | 有 | `Ui::title_bar` 自动标记拖动区，避开系统按钮和交互控件。统一标题栏在 Windows 绘制窗口按钮（最大化按钮支持 Windows 11 贴靠菜单），macOS 保留系统按钮并支持调整红绿灯位置；另可用 `window_resize_region` 标记缩放边角。`Ui::status_bar` 提供底部状态栏 |
| Web 静态首屏 | 有 | [package --first-frame](package-app.md#网页静态首屏) 按宽度和明暗主题生成可读的 HTML，应用交出首帧后移除 |
| 网页历史与离开确认 | 有 | [History](system.md#站内历史与离开确认) 支持深链接、前进后退、子目录部署和脏状态提示。原生窗口共用内存历史接口和关闭确认绑定 |
| Nav stack、Master detail | 有 | `Ui::nav_stack`、`Ui::master_detail`，返回时恢复页面状态和焦点。嵌套两层可做三栏，见[分栏布局](headless.md#分栏布局) |
| Carousel | 有 | `Ui::carousel`，支持多张同显（`visible`）、按单张或按页步进（`by_page`）、邻页露边（`peek`），所有已挂载页可键盘到达并以范围播报；自动播放默认关闭 |
| Tab strip | 有 | `Ui::tab_strip`，可滚动、可关闭、可重排的标签条。`groups=TabGroups::new(...)` 要求同组相邻、组键与标签键不重复。方向键到组头，空格折叠，拖动或 Alt+Shift 加方向键移动整组或单项。组回调替代 `on_move`，给出有序标签键、移除后插入位置、目标组。溢出菜单含组名 |

## 列表、表格与布局

| 组件 | 状态 | 说明 |
|---|---|---|
| List、Tree | 有 | `list`、`tree`、`tree_view`，均支持虚拟化，树按输入前缀定位可见层级中的可用项，自动滚入视口。两种树的 `TreeOptions` 可自绘内容（按槽读取键、选中、焦点、可用状态），并用 `checks` 独立受控三态。空格默认选行，开启后切换勾选，回车仍选行。`tree_toggle_checks` 包括折叠子树，禁用项保留并参与汇总 |
| 文件树 | 有 | [filetree](files.md) 的 `rows(compact=true)` 合并单子目录链，`Row::covers` 定位链中路径 |
| 虚拟网格列表 | 有 | [`Ui::lazy_grid`](lists.md) 按宽度分列，只挂载可见行，支持四向导航和输入前缀查找 |
| Lazy list | 有 | [虚拟列表](lists.md)支持固定行高、实测行高、分组吸顶、共用页面滚动和定宽横排。滚动停止后可按固定间距或整页对齐 |
| Split view、Resizable、Dock | 有 | `split_pane` 横向两栏，`panels` 纵横多栏，[Dock](dock.md) 支持四向分组、三边停靠、整组放大、锁定、窄屏抽屉和 v1 布局迁移。拖出窗口的屏幕坐标由宿主随 `WindowMoved` 给出（Web 无） |
| Stepper | 有 | `Ui::stepper` 向导步骤条，横向或纵向：已完成、当前、待办、出错、禁用，可带说明，可点击或只展示。读屏按列表读出位置与状态，放不下时折成“第 2 步，共 5 步” |
| Tour | 有 | `Ui::tour` 聚光引导：页面变暗只留目标，目标旁弹出卡片（标题、正文、上一步、下一步、跳过、进度）。目标未挂载时跳过并回调，Escape 结束，焦点回到原处；可锁定目标或让它继续可用 |
| Responsive | 有 | `responsive_stack`、`adaptive_columns` |
| 读屏状态、动作和快捷键 | 有 | [节点动作](system.md#读屏状态与节点动作)最多 16 项，快捷键随本地绑定更新。Web 的读屏状态为未知。直接构造 `DecodedNbaxNode` 时须补 `shortcut`，无快捷键时填空字符串。 |
| Board 看板 | 有 | [看板](lists.md#看板)按列和行虚拟化，拖动或用键盘移动卡片与列，播报落点。穷举匹配 `WidgetText` 的应用需补上七个 `Board*` 分支 |
| Data table | 有 | [`Ui::data_grid`](lists.md#数据表格与多级表头) 横纵双向虚拟化（上万列按可见窗口挂载，行高固定为 `row_h_pt` 与挂载列无关）。`GridFeatures` 支持两侧固定列、隐藏、拖动与 Alt + 左右键调序、多级分组表头（`header_groups`，组标题横向吸顶、按单侧固定区连续段归并、`pin_group` 整组固定）、过滤行（`filters`）、多列排序、行分组与汇总、范围复制及行内编辑；双击列宽分隔线或按回车自适应列宽（默认量已挂载行与表头，或由 `fit_width` 给出全表宽度） |
| Table | 有 | `Ui::table` 支持固定、按比例和按内容分配列宽，支持条纹、汇总和行操作 |
| 列表焦点与可见性 | 有 | [虚拟列表](lists.md)支持保留焦点行、底部起排、可见比例和连续停留时间。按子节点边缘或中心吸附，下拉刷新限 macOS 触控板和 Web 触摸 |
| Scroll area、Scrollbar | 有 | `Ui::scroll_area`、`Ui::scrollbar` 支持双轴滚动条和键盘翻页，`SceneDriver::watch_scroll` 读取位置、尺寸和边界，支持平滑定位。`auto_hide` 可[跟随系统设置](system.md#窗口偏好) |
| Drag and drop、Sortable | 有 | `Ui::draggable`、`Ui::drop_target` 用同一个 `DragGroup` 在桌面应用的多个窗口间传递类型化数据，Web 限同一页面内的同一实例。拖出窗口时，`external` 可提供 `Text`、`Url` 或 `Data(Png/Files)`，`on_end` 收到 `Copied`、`Cancelled` 或 `Unsupported`。桌面拖出只允许复制，文件须已存在。如需移交文件，应用可在收到 `Copied` 后自行删除原件。Web 画布捕获指针后无法补发可信的 `dragstart`，返回 `Unsupported`，仍可拖回窗口。`Ui::sortable` 支持列表、网格和同组跨列表拖动，空格拾取和放下，方向键移动，Esc 取消。`SortGroup::multi` 起拖时锁定同列表选中行，按原顺序回调一次，目标为移除前位置。落在选区内或来源卸载、变位、禁用则取消。空格起落，方向键定位，Alt 加左右键跨列表 |
| Cursor styles | 有 | `SceneDriver::bind_cursor` 按节点和位置指定 16 种光标，见[鼠标光标](headless.md#鼠标光标)。Windows 没有抓取手形 |
| Swipe row | 有 | `Ui::swipe_row`，两侧操作，`full_swipe` 打开后滑到底直接执行，每个列表只开一行；行尾“…”菜单给键盘和 AX 同样的操作。鼠标拖动或 Web 单指横滑，触控板横向轻扫还不支持 |
| 绝对定位 | 有 | 子项用 `with_absolute` 脱离排版，按父框内边框定位，支持点数、百分比和局部 `z` 顺序 |
| 宽高比 | 有 | `with_aspect(3)` 用已知边长推算另一边 |
| 自定义测量 | 有 | 没有子节点的盒子可用 `with_measure` 提供内容尺寸 |
| 换行排列、单项对齐 | 有 | `with_flow(reverse=true)` 反转行内顺序，`wrap_reverse()` 反转行的堆叠方向，`align_self` 设置单项对齐 |
| 行列间距 | 有 | `with_gaps(row=6, column=16)` 适用于换行布局和网格 |
| 扩大按压范围 | 有 | `with_press_insets` 在四边分别增加鼠标和触摸按压范围 |
| Grid layout | 有 | `Ui::grid` 等宽分列，`LayoutStyle::with_grid` 支持固定、比例和内容轨道，`with_span` 跨行跨列，`with_repeat` 自适应列数，`with_cell` 定位，`with_dense` 回填，`column_first=true` 先排满一列 |
| Safe area | 部分 | Web 通过 `services/insets` 实时读到安全区，桌面为 0 |

## 文本与内容

| 组件 | 状态 | 说明 |
|---|---|---|
| Code editor | 有 | `code_editor`，含随内容增高、自定义语言、行间视图、花括号和应用指定的折叠范围、多光标、[列选择](editor.md#列选择)、[辅助线与改动条](editor.md#辅助线与改动条)、补全、[代码片段](editor.md#代码片段)、[行内建议与类型提示](editor.md#行内建议与提示)、诊断、悬停卡片、定义跳转和操作菜单。没有拼写检查 |
| Find bar | 有 | 编辑器查找与替换，[文本视图](text-view.md#在正文中查找)和日志查找与定位，支持忽略大小写、全词和正则 |
| Terminal | 有 | [交互终端](terminal.md#交互终端)、macOS/Linux PTY、Windows ConPTY、只读输出、输入法、键鼠报告、有界带样式历史、备用屏幕、宽字符、滚动区域与 Studio 终端 |
| 图片文字层 | 有 | [定位文字](text.md) 通过 `Ui::positioned_text` 覆盖扫描件，支持旋转、缩放、选择、复制、行内查找和按阅读顺序朗读 |
| 段落断行 | 有 | [段落换行](text.md) 支持贪心、标题均衡、两端对齐和按整段代价断行。`ParagraphFlow` 增加 `Pretty`、`PrettyJustify`，穷举匹配需补齐 |
| 字重、斜体、字体族、下划线 | 有 | `Ui::rich_text`、`TextRun`，另有背景、删除线、字号倍数和行内链接，见[文本样式](text.md)。Web 端含双向控制字符的段落按单一方向近似排布。`Ui::styled_text` 配合 `inline_control` 在行内放置控件。片段不能隐藏并保留占位 |
| 省略号、行数上限、对齐、行高 | 有 | `Ui::text` 的 `format` 参数，三个宿主的截断规则相同。`Ui::ellipsized_text` 可在单行开头、中间或末尾省略。`paragraph_format` 支持按词两端对齐和标题均衡换行。`fit_text` 可按宽度或矩形缩小字号。下划线和删除线各有五种样式，可设置粗细和颜色 |
| 文字阴影 | 有 | 整段和局部可各设四层，见[文字阴影](text.md#文字阴影)和目录的 Fonts 页 |
| 路径裁剪 | 有 | [自定义路径](box-fill.md#路径裁剪)同时裁剪内容和命中区域，支持奇偶与非零环绕规则 |
| 连续圆角 | 有 | [平滑度](box-fill.md#连续圆角)用于边框、阴影、图片和圆角裁剪，命中跟随裁剪 |
| 字间距 | 有 | [段落和片段](text.md#字间距) 都可以按点设置，三个宿主支持 |
| Text selection | 有 | `Ui::selectable` 跨段落选择与复制，虚拟列表用 `SceneDriver::text_region`，见[选择与复制](text.md#选择与复制)。触摸屏没有长按选择 |
| Text view、Markdown | 有 | `Ui::text_view` 支持任务勾选、图片操作、链接菜单、代码和表格操作，显示 Markdown、流式文本和虚拟化的长文档，解析在独立的 `markdown` 包，见[文本视图](text-view.md)。标题、列表和表格有对应的[无障碍角色](text-view.md#无障碍)。脚注、详情折叠和少数行内标签受支持，其余 HTML 标签显示为文字 |
| 代码着色 | 部分 | [55 种语言](editor.md#代码着色)共用编辑器、Markdown 围栏和差异行着色。词法近似，未达到 Shiki 全部分类的精确率与召回率目标 |
| Diff view | 有 | [差异视图](diff-log.md) 支持分栏、统一布局、逐行背景、词级高亮、补丁、按行定位、改动概览、独立行数统计、按行选择、行间评审和按行接受或撤销。修改文本用代码编辑器，或在行间放小输入框 |
| ANSI log | 有 | [日志视图](diff-log.md) 复用终端解析器，支持调色板、有界滚动记录、清空、跟随、逐行过滤和复制 |
| Rolling text | 有 | `Ui::rolling_text`，按字素逐位滚动到新值，AX 只读最终值；动画需要传入 `WorkbenchExt` |
| Rich editor | 有 | `Ui::rich_editor` 编辑标题、列表、任务、引用、[表格](rich-editor.md#表格)、[折叠块](rich-editor.md#折叠块)、代码和图片，支持撤销、协作、只读、[查找与替换](rich-editor.md#查找与替换)、[字数统计与上限](rich-editor.md#字数)和长文档，高度可随内容增加，复制和粘贴带格式，图片和文件交给应用处理，见[富文本编辑器](rich-editor.md)。不能合并单元格，`Body` 穷举匹配需补 `Table`，`Level` 需补 `Fold`。可选[拼写检查](#拼写检查) |
| Math | 有 | `math` 包显示行内公式和单独成行的公式，自带数学字体，不用的应用不链接，见[数学公式](math.md) |
| 电子表格 | 有 | [sheets](sheets.md) 按需重算公式，支持跨表引用、插删行列和复制，能读写 XLSX 文件；目录 Data 页的发票用现有网格编辑公式。 |
| Mermaid | 有 | `diagram` 包在文本视图里显示流程图、时序图、状态图、类图、实体关系图、饼图、甘特图、时间线、旅程图、思维导图、Git 图、象限图、XY 图、桑基图、块图、需求图和 C4 图（`C4Context`、`C4Container`、`C4Component`、`C4Dynamic`、`C4Deployment`）。流程图、状态图、块图、需求图和 C4 图可指定配色，流程图、块图和 C4 图支持链接回调，流程图支持[扩展形状](diagram.md#流程图的扩展形状)。不用的应用不链接，见[Mermaid 图](diagram.md)。未支持的类型显示源码 |

## 图形与媒体

| 组件 | 状态 | 说明 |
|---|---|---|
| Progress | 有 | `progress` 和 `progress_circle` 用 `indeterminate` 切换未知进度，此时读屏不报百分比。圆环可加居中文字。`spinner` 无名称时仅作装饰。传入 `motion` 才播放动画，减少动态效果时静止 |
| Plot、Charts | 有 | [图表](charts.md)支持组合图形、双轴、键盘、提示、受控图例、框选、联动缩放、SVG 和 PNG 导出及 GeoJSON 分区地图，见目录第 302 页 |
| Image、GIF | 有 | `Ui::image` 支持 PNG、JPEG、WebP、GIF、SVG，APNG 和 WebP 可播放动画。AVIF、JPEG XL 按系统能力显示首帧，穷举 `ImageFormat` 时补上 `Avif`、`Jxl`。支持像素画放大，按需解码、按预算缓存，可[调整亮度、对比度和灰度](images.md#图片调色)。网址图片可读[下载进度](images.md#显示下载进度)、预取结果和[尺寸](images.md#只要尺寸)。选出的照片可在上传前[缩小并去掉附加信息](images.md#选照片缩小上传)。`Ui::web_image` 用 img 显示未开放跨域读取的网页图片，桌面走网址加载。Windows 的 WebP 依赖系统解码器，见[图片与画布](images.md) |
| 图表入场 | 有 | [图表](charts.md#图表入场)传入 `motion` 后按统一进度展开，`AppearScope` 可避免重播 |
| 广色域与 HDR | 部分 | [wide](images.md#广色域窗口) 提供 P3、线性浮点表面和显示器读数。Mac、Windows 可请求 HDR，Web 只输出 SDR，Linux 只输出 sRGB |
| OpenEXR | 部分 | [纯 MoonBit 解码](images.md#openexr)支持分片、取消和读取线性像素。[查看器](images.md#在查看器中比较曝光)支持曝光、三条曲线和指针原值，限单部件、非深度、全采样 RGB 或 Y，可带 A |
| Canvas | 有 | `Ui::canvas` 按设备像素自绘，`graphics.drawing` 按点绘制。支持[文字测量与绘制、描边命中测试](vector.md#画布文字)，文字需要宿主提供轮廓 |
| SVG、Path | 有 | `vector` 包用纯 MoonBit 把路径、描边和 SVG 画进位图，见[矢量绘制](vector.md)。SVG 支持样式表、遮罩、图案、标记、混合和常用滤镜，文字用宿主提供的字体轮廓，Web 上要[另外启用](images.md#web-上的-svg-文字)。`Ui::image` 启用后可以直接打开 SVG，见[图片与画布](images.md#svg)和目录第 307 页。`graphics.svg` 跟随主题和布局 |
| Gradient、Pattern | 有 | `Ui::gradient`、`Ui::stripes` 给任意方块画线性、径向、锥形渐变或斜线，也能画在文字和边框上，可移动，见[渐变与图案背景](box-fill.md)和目录第 306 页。`Ui::soft_picture` 画多点融色和云雾，`Ui::tiled` 重复位图，自带细颗粒。方块和图片也可通过 `Group` 组合十类滤镜及 16 种混合模式 |
| Box shadow | 有 | `PaintStyle.shadows` 最多四层，可内投影、扩张或收缩，见[方块阴影](box-fill.md#方块阴影)和目录第 306 页 |
| Border | 有 | `Ui::bordered` 支持[四边不同的宽度和颜色、虚线和圆点](box-fill.md#四边边框)，相邻边按斜线分色，见目录第 306 页 |
| Edge fade、Group opacity | 有 | `bind_group` 将图片或滚动视口先合成再[淡化四边或整体](box-fill.md#边缘渐隐与组透明度)。Web 需启用 `boxEffects`，不嵌套 |
| Backdrop blur | 有 | `PaintStyle.backdrop_blur_pt` 模糊面板身后的内容，见[背景模糊](box-fill.md#背景模糊)和目录第 306 页。只模糊本窗口的内容，压在宿主视图上时显示纯色。需要系统背景时用[窗口材质](README.md#窗口材质) |
| Path stroke | 有 | `Ui::strokes` 由宿主直接画直线、三次曲线、虚线和渐细线，自带命中判断，见[线条](strokes.md)和目录第 302 页。端点是平头或圆头，没有填充路径 |
| 透视 | 有 | [翻转卡片](turn.md#翻转卡片)随动画或滚动绕三轴转动，按中心深度排序，相交的面不切开。目录第 312 页 |
| Rotation | 有 | `Ui::turn` [旋转或倾斜](turn.md)节点和里面的内容，可带弹簧动画，见目录第 312 页。宿主视图不能转 |
| Pointer lock | 有 | 桌面和 Web 可[锁定指针](images.md#锁定指针)，按 Esc 释放。Web 需用户手势和宿主授权 |
| Zoom pan、Media viewer | 有 | `Ui::zoom_pan`、`Ui::zoom_controls`、`Ui::media_viewer`，见[图片与画布](images.md#缩放与平移)。任意节点用 `on_pinch` 接收捏合，[Web 触摸](images.md#web-触摸)支持双指捏合、`on_rotate` 旋转和 `on_drag` 分轴拖动。macOS 支持捏合、旋转、双指轻点两次和 `on_pressure` 压力 |
| Timeline | 有 | [时间线编辑器](timeline.md)，见目录第 305 页。Shift 扩选不能反向收缩，触控板轻微横移可能拦截页面滚动，Windows 读屏尚不能跟随活动片段 |
| Node graph | 有 | [节点图](node-graph.md)可以浏览、缩放、检查规则，`node_editor` 用鼠标、键盘和读屏软件选择、移动和连线，见目录第 308 页。接入 [Web 触摸](images.md#web-触摸)后可用手指拖动节点 |
| Shader | 有 | `Ui::effect` 由显卡逐像素执行用 MoonBit 写的效果，见[自写效果](effects.md)和目录第 311 页。[画面采样](effects.md#读取画面)可读子树、父层、上一帧和转场两端。支持 Metal、D3D11、WebGL 2 和 GLES 3 |
| 单节点导出 | 有 | [透明背景导出](images.md#导出一个节点)支持 macOS、Windows、Linux 和 Web。Web 要接上读取模块，不含 DOM 视图 |
| QR、条码 | 有 | `codes` 包生成 QR（版本 1 到 40、四档纠错、最短分段）和 Code 128、EAN-13、UPC-A，`Ui::qr_code`、`Ui::bar_code` 按模块绘制，读屏只读应用给的名称，见目录媒体页末尾 |
| Video | 有 | [`Ui::video`](video.md) 支持封面、定位、变速、循环和静音，见目录第 309 页。编码格式取决于系统，Web 跨域视频需允许 CORS，Windows 仅在 WARP 上验证 |
| 图片对比 | 有 | [`compare_view`](images.md#图片对比) 支持并排、拖动分隔线和调节叠加透明度 |
| 视频控制条 | 有 | [`video_controls`](video.md#视频控制条) 支持播放、定位、缓冲进度、音量、倍速和可选全屏 |
| 视频静止画面 | 有 | [`driver.video_stills`](video.md#从视频取静止画面) 不用播放器取多个时刻的画面，逐张返回，可取消，可限制长边，可选准确时刻或附近的关键帧 |
| 外部 GPU 帧 | 有 | [`Ui::frames`](video.md#外部帧) 复用视频表面。macOS 接 IOSurface 或 CVPixelBuffer，Windows 接共享 D3D11 纹理，Web 接 VideoFrame 或 ImageBitmap，Linux 只接同上下文的 GLES 3.1 纹理 |
| 共享屏幕 | 有 | [`watch_screen`](video.md#共享屏幕) 从系统选择器取得窗口或屏幕，以 `FrameSource` 显示，支持停止、调整尺寸、光标和帧率选项 |
| 摄像头 | 有 | [`watch_camera`](video.md#摄像头) 列举和监听设备，显式请求权限，视频帧交给 Ui::frames。支持 macOS、Windows、Linux 和 Web |
| Host view | 有 | [HostViews::host_view](host-views.md) 可嵌入 macOS 的 NSView、Windows 10 及以上的分层子窗口、Linux 的 GTK 控件和 Web 的 DOM 元素。菜单和弹层绘制在上方。视图重叠时下层显示占位 |
| Web view | 有 | [WebPage](web-page.md) 支持 macOS WKWebView、Windows WebView2、Linux WebKitGTK 6.0 和浏览器沙箱 iframe，见目录第 310 页。可关闭页面脚本。三个桌面端都可接收[下载](web-page.md#下载)、轻扫后退、[带请求头加载](web-page.md#加载时带上请求头)，并[在页面里运行脚本](web-page.md#在页面里运行脚本)取回 JSON。浏览器只能批准首地址，消息通道目前仅在 macOS 提供 |

## 查看组件

`apps/catalog` 按组展示 P30 以后新增的控件，每组一页，窄于 640 pt 时侧栏变成下拉菜单。更早的控件见 [Gallery](../apps/gallery_app/)。`apps/catalog_mac` 是目录应用的 macOS 入口：

```sh
bash scripts/build_macos_host.sh
moon run --target native apps/catalog_mac
```

`NATIVEBIT_CATALOG_PAGE` 选择起始页，`NATIVEBIT_CATALOG_DARK=1` 使用深色主题。加 `--nb-snapshot out.png --nb-size 960x1100` 会离屏渲染一张图片后退出，不打开窗口。

## NBAX v7 控件语义

切换按钮和工具栏中的切换项通过按下状态表达选择。折叠面板、手风琴和菜单触发器单独报告展开状态，名称保持不变。工具栏、菜单栏和分隔线有独立角色。

滑块、双滑块的两个滑柄、分栏拖柄和滚动条都提供步进和设置位置操作，数值文本与名称分开。普通进度条和通知中的进度条只读。页面、对话框和侧面板标题为一级标题，卡片和空状态标题为二级标题。

普通树和虚拟树按行报告层级、选中和活动状态。分支直接接受展开和折叠操作。树项在展平前统计同级序号和总数。列表、选项、菜单和标签页也按完整集合计数，虚拟列表只挂载可见窗口，仍能报告第 5,000 项，共 10,000 项。

属性列表的两列分别为行标题和值。数据网格和表格报告总行列数、行、列标题、行标题和单元格。坐标从 1 开始，包含标题行。排序和过滤后的坐标按当前视图计算，跨行和跨列至少为 1。列标题可设置升降序提示语 `ascending_label` 和 `descending_label`。

导航、分页、面包屑和日历可区分当前页、步骤、日期和一般当前项。复选菜单项允许混合状态，单选菜单项只接受布尔值。数值和时间输入提供当前值、范围、步长和显示文本。手风琴要求至少展开一项时，最后一个展开项的标题会报告禁用。

同一窗口的每个状态节点独立播报。首次出现且文本非空、或文本更新为非空时按树顺序播报，节点销毁后清除记录。模态窗口关闭后只播报遮挡期间变化的文本。新连接首次同步时保持安静。网格报告活动行和选中项。网页只在一个列标题上报告排序方向。数字输入框只报告实际设置的上下限。

## 网格布局

目录的 Labels 页展示了六个编号框。用 `with_grid(Array::make(3, Fraction(1)), rows=[Content, Content], column_first=true)` 先从上到下排满两行，再向右开一列。列优先时未指定行数就按一行排，缺少的列按内容定宽。此时固定位置、跨度的限制也随行列互换。可以叠加 `with_dense()` 回填空位。

编号框的 `with_aspect(3)` 表示外框宽度是高度的三倍。宽高之一为 `Auto` 时用另一边推算它，最小和最大尺寸优先。拉伸确定的交叉轴尺寸和伸缩后的主轴尺寸都算已知，两边都已确定时不再调整。网格子项先按分配的列宽算内容行高，最终仍铺满单元格。

先定排列方向，再用 `with_gaps(row=6, column=16)` 设行间距和列间距。它覆盖原来的 `gap`。之后改 `gap` 只改变主轴间距，横排改列距，纵排改行距。只写 `gap` 时两轴共用。`wrap_reverse()` 使横排从下往上叠行、纵排从右往左叠列，保留每行或每列内部的顺序。交叉轴上的剩余空间均分给各行或各列。

`with_measure((w, h, aw, ah) => (width, height))` 只在无子节点的盒子需要测量时调用。前两项是已知外框宽高（未知为 `None`），后两项是可用内容宽高（无限制为 `-1`）。返回内容尺寸，不含内边距和边框，负值和非有限值按零算。回调必须是纯函数，不能读写场景。测量结果会缓存。要重新测量，在 `bind_layout` 里读信号，再用 `with_measure` 重新构造样式。

小图标用 `with_press_insets(left=4, right=8, bottom=6)` 扩大按压范围，按节点自己的坐标以点为单位，负值按零算。其他分支的按钮本体优先于扩展范围。可点击的父项和弹窗的指针屏障不会抢走子项的按压，禁用父项则同时禁用子项。多个扩展范围重叠时选最上层。祖先裁剪和变换仍然生效，悬停、焦点框与读屏边界保持原样。

`with_absolute(top=Pt(8), end=Pct(5), z=1)` 从父框的内边框起算。百分比的基准未知时按 `Auto` 处理。同侧冲突时 `start`、`end` 优先于 `left`、`right`。两端固定时自动尺寸拉伸。绝对定位项不参与父框测量，随父框裁剪和滚动，可扩大滚动范围。先画普通项，再按 `z` 从小到大绘制，同值按声明顺序。命中取最上层，焦点和辅助功能仍按声明顺序。

`JustifyContent` 新增 `SpaceAround` 和 `SpaceEvenly`，分别让两端留半份和一份间距。`AlignItems` 新增 `Baseline`，横排文字按首行基线对齐，普通盒子取底边。反向排列改变绘制、命中顺序，保留阅读顺序。单写 `flex_wrap` 仍只换行，纵排用 `with_flow(wrap=true)`。

`GridTrack` 新增 `MinMax(80, 2)`，表示至少 80 点并参与 2 份剩余空间的分配。这三个枚举的穷举匹配需要补新分支。`with_repeat(120, Fit)` 按宽度重复等分列，折叠空列及其间距；`Fill` 保留空列。宽度未知先排一列，最小列宽至少一点，至多一万列。`with_cell(column=1, row=0)` 从零计数，先占格再自动排布，列限制在现有列内，行号至多 65535。在网格后调用 `with_dense()` 可回填空位。

`with_grid([Fixed(80), Fraction(1), Content], rows=[Content, Content])` 按行从左到右找下一个放得下的位置，不回填空位。子项用 `with_span(columns=2, rows=2)` 跨格，内部间距计入宽高。跨度最小为一，列跨度最多占满全部列。行跨度可延伸到隐式行，上限为子项数和显式行数中较大的一项，至少允许跨两行，自动增加的行按内容定高。留在树上但不绘制的子项仍占位，移除后腾出位置。

固定轨道按点计算，比例轨道按权重分剩余空间，最小为零。先满足单格，再按子项顺序处理跨格。只要有正权重的比例轨道，缺少的尺寸就只由它们按权重分担，轴长确定时直接分配剩余空间。否则由内容轨道均分，内容轨道不收缩。轴长不确定时，所有比例轨道采用最大的每份尺寸。先定列宽，再按实际宽度测量行高。子项填满网格区域，内边距放在子项内部。

## 框架能力

| 组件 | 状态 | 说明 |
|---|---|---|
| 异步派生值与失败占位 | 有 | [async_value 和 async_view](actions.md#派生值与异步加载) 支持进度、取消、重试，刷新保留已有视图 |
| 可写派生值 | 有 | [writable_memo](actions.md#派生值与异步加载) 允许手动赋值，来源变化后重新计算 |
| 滚动动画 | 有 | [ScrollValue](animation.md#跟随滚动) 读取偏移、累计差值或节点进度，驱动绘制、变换与独立悬浮层尺寸，支持越过阈值回调。 |
| 阶梯与帧率 | 有 | [Steps](animation.md#阶梯与帧率) 支持四种跳变位置。单次动画可用 `max_fps` 限帧，共用最近的唤醒时间。 |
| 关键帧与布局动画 | 有 | [关键帧](animation.md#关键帧与颜色)支持分段缓动、重复、往返和颜色插值。[布局动画](animation.md#布局动画)支持位置与尺寸过渡、新增淡入。[普通节点退出](animation.md#退出)支持淡出与同键返回。 |
| 共享元素动画 | 有 | [共享元素](animation.md#共享元素)按图层、`shared_group` 和非零 `shared` 键配对，支持两端内容交叉淡化、等比缩放、裁剪、圆角和中途反向 |
| 静态分栏 | 有 | [按行均分文字](text.md#静态分栏)，跨栏选择，随栏宽重排 |
| 选区导出 | 有 | [文本视图](text-view.md#选择与复制) 的 `selected_markdown()`、`selected_html()` 保留标记、链接、列表和表头 |
| 系统快捷短语 | 部分 | [macOS 文本替换](text.md#macos-文本替换) 由普通输入框逐个开启，其他平台可传查询函数 |
| 系统字体 | 部分 | [按顺序回退、应用默认字体、已安装字体目录与缺字订阅](text.md#字体顺序和缺字)。桌面监听字体变更。Web 目录需要浏览器支持和授权，Canvas 不提供缺字信息。 |
| 应用字体 | 有 | macOS、Windows、Web 支持[注册 TTF、OTF、WOFF、WOFF2 和已安装字体](text.md#应用字体)，含多个字重和可变字重。`FontSlices` 可按字符范围加载。枚举 `FontFamily` 新增 `App(_)`。用 `FontFace::with_settings` 为段落或片段选择 OpenType 特性和可变轴。Web 取决于浏览器对字体描述符的支持 |
| 画布文字 | 有 | [`text_cache` 和 `Canvas::text`](vector.md#画布文字) 量字、写字和描边文字，可随画布旋转。彩色表情不支持 |
| 多语言 | 部分 | [texts](language.md) 从各语言 JSON 生成具名参数和整数复数方法，支持逐键回退与运行时切换。[运行时语言包](language.md#运行时装入语言包) 可同时添加应用和组件译文，整批校验后生效。`Ui::with_words` 同步更新各组件的默认文案和读屏标签（开发者检查器除外），可选简繁中文、日语、德语、阿拉伯语和希伯来语译表 |
| 本地数字与日期格式 | 有 | [窗口格式](language.md#窗口格式) 支持英、德、简繁中文和日语。Ui::with_locale 同步组件文案、数字、日期、周首日和时制。date_input 接受键入日期 |
| 从右到左布局 | 部分 | [显式绑定窗口或子树方向](language.md#阅读方向)，支持行、换行、网格、文字对齐、滚动、弹层和混排段向、视觉光标和跨方向选区，横向控件、冻结列、抽屉和菜单按当前方向响应键盘与拖动 |
| 桌面卡顿 | 有 | [超时日志与恢复回调](ui-testing.md#桌面卡顿)，按需开启 |
| 离线解码 | 有 | [分块读取 PCM](sound.md#离线读取采样)，Web 先解码整段，桌面每次等待读完一块 |
| 采样流 | 有 | [应用边算边放的 PCM](sound.md#采样流)，桌面和 Web，含断流计数、暂停、结束、组音量和换设备 |
| 声音设备 | 有 | [随插拔更新的输入输出列表，为短音效和采样流选择输出](sound.md#声音设备)，Safari 和 Firefox 不能选择，返回 `Unsupported` |
| 波形 | 有 | [Peaks 和 `Ui::waveform`](sound.md#波形)，分级峰值、可见范围、定位和选区，见目录第 313 页 |
| 声音 | 部分 | [应用静音、系统提示音、静默回放、桌面和 Web 短音效混音、分组音量、压缩格式、长音轨和麦克风录音](sound.md)，Web 无系统提示音 |
| 正在播放和媒体键 | 有 | [macOS、Windows 与 Web 的主动发布和可用指令](sound.md#正在播放和媒体键)，Web 仅音轨 |
| 串口和 HID | 部分 | [串口与 HID](hardware.md)，Linux 暂无 hidraw。USB 批量传输需要接口认领和驱动权限，本机动态插件需要单独的签名与隔离机制，两者均未开放 |
| MIDI | 有 | [端口、热插拔、定时发送和系统专用消息](hardware.md)，Linux 使用 ALSA 序列器，未接实体设备验证 |
| 朗读 | 有 | [三端语音合成、选声、暂停和词边界](sound.md#朗读)，边界取决于声音 |
| 应用更新 | 部分 | 可[发布、检查、下载、校验和解包更新](package-app.md)，支持进度和取消。三个桌面端支持安装、重启和失败回退，Linux 限当前用户可写的应用目录。另有现成的[更新窗口](package-app.md#更新窗口) |
| 摘要与随机数 | 有 | [SHA-256、SHA-384、SHA-512、HMAC、等长比较、系统随机数与 UUID](phase7.md#摘要与随机数) |
| HTTP 手动重定向 | 有 | [`Call::manual`](phase7.md#71-http) 在第一次响应停下。桌面读取原始目标，Web 的 `Part` 新增 `OpaqueRedirect` |
| 桌面 TCP | 有 | [读写、半关闭、保活、超时与 TLS 升级](phase7.md#桌面-tcp) |
| 测试替身 | 有 | [`@http.fake`](phase7.md#71-http) 记录请求，由测试给出头、正文和结束 |
| 剪贴板图片与文件 | 有 | [`copy_data` 和 `on_paste_data`](rich-editor.md#复制与粘贴) 读写 PNG 和桌面文件路径，可附文字，上限 64 MiB。Web 文件只读，`ClipData` 穷举匹配需补 `WebFiles` |
| 窗口与显示器 | 有 | 桌面可改标题、选屏、恢复位置、限制尺寸和宽高比、按内容自适应尺寸、订阅显示器和窗口状态、置顶、禁止截屏与录屏、输入时隐藏指针以及透明处穿透。macOS 可在所有桌面显示。网页支持标题和全屏，见[窗口设置](README.md#窗口设置) |
| 窗口标签 | 部分 | macOS 普通窗口可按标识[编入原生标签组](README.md#窗口设置)、合并、拆分和切换，Windows 和 Web 没有 |
| 窗口材质 | 有 | [跟随主题的全窗或局部背景](README.md#窗口材质)支持 macOS 最多八个跟随节点的圆角区域、视觉效果与玻璃、Windows 11 云母与亚克力。减少透明度时显示应用底色 |
| 浮动面板 | 有 | [桌面窗口](README.md#窗口设置)支持不抢焦点的浮动面板和透明边缘。Windows 分层窗口每个变化帧有一次复制 |
| 桌面发布 | 有 | [签名与安装包](package-app.md#签名与安装包)支持 macOS 应用和 DMG 签名、公证与票据装订，以及 Windows x64 EXE 和 MSIX 签名。需要发布者自己的证书和公证凭据。 |
| 网页标题与安全区 | 有 | 运行时标题用 SignalWindow；打包的链接预览文字由 `nativebit.json` 的 `page` 写入 index.html；安全区与键盘边距见 `services/insets`（桌面为 0） |
| 路由页元数据 | 有 | Web 的 [page_head](system.md) 按页面作用域设置标题、规范网址和搜索信息 |
| 站点更新 | 有 | Web [等待新版](system.md)，由应用决定何时接管和刷新 |
| Web 按需拆包 | 暂不支持 | 打包仍是单个 wasm，工具链暂不支持拆分。 |
| 度量制与温度单位 | 有 | [`source.units(sc)`](system.md#窗口偏好) 随系统变化，系统没有的一项按地区推断，Web 两项都按地区 |
| 系统文字大小 | 有 | [`prefs.text_scale`](system.md#窗口偏好) 给出相对默认大小的倍数，应用自己决定哪些字号跟随 |
| 键盘布局 | 有 | [桌面与 Web](system.md#设备状态)的无修饰键位和布局变化，Web 取决于浏览器支持 |
| 应用级快捷键表 | 有 | [CommandRegistry](actions.md#应用级快捷键表) 按作用域列出命令，支持搜索、录制、冲突查询、用户改绑与导入导出、一至四键序列、超时回退和节点条件。同页说明侧键和大写锁定。[桌面窗口](README.md) 支持按前后顺序查询和首次显示不激活，Wayland 除外 |
| 后代取值 | 有 | [ContextKey 和 Scope::provide](actions.md#派生值与异步加载) 取最近的值，弹层继承声明处的值 |
| [WebSocket](phase7.md#websocket) | 有 | macOS、Windows、Linux 和 Web 支持文本与二进制消息、子协议、收发限额和关闭原因。只有桌面可加握手头 |
| 客户端代理 | 有 | [HTTP 和 WebSocket](phase7.md#客户端代理) 按客户端选择系统、直连、HTTP 或 SOCKS5。各端支持范围见表，不支持的组合返回 Unsupported |
| 按需上传 | 有 | 桌面端 [Stream](phase7.md#按需上传) 每次取一块，可等待唤醒或取消。Web 返回 Unsupported |
| 网络进度与取消 | 有 | [macOS](phase7.md#macos)、[Windows](phase7.md#windows) 和 [Web](phase7.md#web) 共用字节流、下载进度、限时、取消和 [SSE](phase7.md#服务器发送事件sse)。三端支持[文件、切片和表单上传](phase7.md#文件上传)，桌面还报告已上传字节和总量 |
| 容器宽度响应 | 有 | `driver.watch_layout(panel)` 读取自身宽度并调整内部布局，见[分栏布局](headless.md#分栏布局) |
| 独立动画值 | 有 | [MotionValue](animation.md) 可绑定多个数值和颜色属性，支持弹簧、定时缓动、延迟、有界滑行和结束回调 |
| 离屏导出 PNG | 有 | [`Bitmap::png()`](vector.md#从路径画到位图) 返回非预乘 RGBA 的 PNG 字节，逐行选滤波器并压缩 |
| 压缩 | 部分 | [DEFLATE、zlib、gzip](vector.md#压缩流) 支持分块输入和输出上限。未提供 Brotli 和 Zstd |
| 测试标识与帧预算 | 有 | `@testkit` 按测试名、文字或角色在无障碍树里找控件并操作，手动时钟推进帧，`work()` 给出各机器相同的帧与布局计数供断言 |
| 保存时重启 | 部分 | 保存后从头重启进程，不保留状态换入新代码 |

## 系统服务

[调用方式和平台限制](system.md) · 组件目录第 313 页使用替身。

| 服务 | 状态 | 说明 |
|---|---|---|
| Linux 桌面 | 有 | [Linux x64](linux.md) 应用可打包为 `tar.gz` 并按用户安装和卸载，支持 X11、Wayland、HTTP、WebSocket、TCP、桌面启动项、着色效果、捏合和指针锁 |
| 打开链接 | 有 | `Links.open_url`，Web 需要用户手势 |
| PDF | 有 | [多页矢量文档、文字子集和链接](pdf.md) |
| PDF 阅读器 | 部分 | [pdf_viewer](pdf.md#阅读-pdf) 支持翻页、缩放、缩略图和单页位图打印。macOS 和带 Poppler 的 Linux 还提供分层目录、查找、单页选择复制和链接。Windows 部分支持，仅提供页面图像。Web 由应用提供文档端口 |
| 打印 | 有 | [系统打印面板](pdf.md#系统打印)，macOS、Windows 和支持内置 PDF 查看器的 Web 浏览器 |
| 文件 | 有 | [异步读写、分页目录、链接目标、应用目录与监听](files.md)。Web 支持 OPFS 改名与递归监听，缺少原生观察器时轮询 |
| 子进程 | 有 | [参数、管道、退出码与进程树清理](system.md#子进程)。Web 不支持 |
| 打开文件或文件夹 | 有 | `Links.open`，桌面 |
| 剪贴板扩展 | 部分 | [应用格式、变化通知和定时清除](system.md#剪贴板的应用格式)。Web 依赖浏览器自定义格式和变化事件，不提供定时清除 |
| 选择和保存文件 | 有 | [文件选择器](system.md#文件选择器) 支持桌面和 Web。Web 返回一次性键，保存可回退到下载 |
| 拖入待生成文件 | 部分 | 桌面用 [`Port::receive`](system.md#放下后才生成的文件) 逐项接收，Linux 只认 NativeBit 应用拖出的文件，Web 返回 `Absent(Unsupported)` |
| 拖出待生成文件 | 部分 | 桌面用 [`Port::offer`](system.md#拖出待生成文件) 按需生成并复制，Web 返回 `Absent(Unsupported)` |
| 拖入文件和文字 | 有 | 桌面和 Web 的 [`on_file_drag`、`on_text_drag`](system.md#拖入文件) 分别接收文件、纯文本和网址，交给最内层匹配节点。只有文件能回退给窗口 |
| 定位文件 | 有 | `Links.reveal`，桌面 |
| 移入废纸篓 | 有 | `Links.trash`，桌面 |
| URL 协议 | 有 | [启动事件](system.md)，桌面和支持协议处理程序的 Web 应用 |
| 关联文件 | 有 | 桌面路径和 Web 文件句柄键 |
| 单实例 | 有 | 桌面入口按需启用，转交参数和目录 |
| 再次打开 | 有 | 桌面用 `manager.hold()` 无窗口驻留，macOS Dock 可触发重开 |
| 通知历史、静音、免打扰、开发注册 | 部分 | [通知中心](system.md#静音历史和免打扰)，Linux 缺历史，Web 缺免打扰，开发注册限 Windows |
| 通知、权限、动作、角标、进度、请求注意 | 部分 | [系统通知和应用图标](system.md#系统通知和应用图标)，仅 Mac 支持文字回复，Web 无进度和请求注意。Arrival 新增 Notification 分支 |
| 应用信息 | 有 | [启动适配器](system.md) 提供名称、版本、构建号、标识符、资源目录和[图标与随包文件](package-app.md) |
| 系统菜单 | 有 | macOS 原生菜单，Windows 在窗口菜单中调用系统命令，见[系统菜单](README.md#系统菜单) |
| 托盘、菜单栏、图标窗口、Dock 菜单、跳转列表、最近文档 | 有 | [托盘与图标窗口](system.md#托盘与图标窗口)、[启动菜单与最近文档](system.md#启动菜单与最近文档)。Windows 任务使用一级菜单项 |
| 强调色、内存压力、快捷键按下和松开、退出来源、重启、打开文件夹 | 有 | [桌面服务](system.md#强调色内存压力与退出)，macOS 另有空间切换、查找剪贴板和字符检视器 |
| 全局快捷键、登录启动 | 有 | 桌面按作用域注册，支持[双击单个修饰键](system.md)，登录启动须显式请求。macOS 13+ 需应用包，Windows 写入当前用户的 Run 项，Linux 用 XDG 登录项，快捷键限 X11 |
| 睡眠、唤醒、屏幕休眠、会话活跃、防休眠、电源 | 有 | [桌面设备状态](system.md#设备状态)，Web 只支持屏幕防休眠 |
| 语言、地区、每周首日、时制、文字大小、减少动态效果、增强对比度 | 有 | [窗口偏好](system.md#窗口偏好)，Web 根据浏览器偏好推断 |
| 网络状态 | 有 | [网络状态](system.md#设备状态)随系统更新，在线不保证服务器可达 |
| 密钥、字符串存储 | 部分 | [按名存储](system.md#字符串与密钥)，各端支持字符串，密钥仅限桌面 |
| 取色、分享、快速查看、消息框、响铃 | 部分 | [系统面板](system.md#系统面板)，快速查看仅 Mac，Windows 无屏幕取色，Web 无系统消息框。响铃用 @sound.Audio::alert |

### 键入定位

菜单、菜单栏、展开的选择框和树在获得焦点时用键盘传来的文字匹配名称前缀。可用任意文字，重复同一首字符会跳到下一个匹配项，停顿一秒后重新开始。定位只移动高亮，按回车才确认。行内编辑器仍接收自己的输入。列表不启动输入法会话，也不会弹出候选窗，因此只能匹配键盘直接提供的文字。

### 拼写检查

在支持弹层的桌面窗口中，从 `z23cc/nativebit/platform/services/spelling` 取得 `let port = @spelling.desktop(ui.driver)`。对 `text_input` 返回的单行或多行节点调用 `ui.spellcheck(field, port)`。富文本见[编辑器](rich-editor.md)。默认不启用，密码框和代码编辑器不接入。SDK 不附带词典。

macOS 交给 NSSpellChecker，Windows 在后台线程调用 ISpellChecker，Linux 按需加载 Enchant 2。停笔 260 毫秒后只检查变动的段落，每个编辑器每帧最多提交一段。单段超过 32,768 个 UTF-16 单位时跳过，单个节点最多画 1,024 处。当前输入的词和组字不画红色波浪线。右键点错词先列建议，再列「忽略」和「学习拼写」。忽略只在这个编辑器生效，只有选择学习才会写入系统用户词典。

Web 入口导入 `z23cc/nativebit/platform/web_services/spelling` 为 `@spelling`，把下面的 `setup` 传给 `startApp`。两种检查可单独开启。

- 需要浏览器原生检查时传 `forceTextarea: true`，对普通输入框调用 `@spelling.enable(ui, field)`。这会给对应的真实 `textarea` 设置 `spellcheck`。具体行为取决于浏览器及用户设置。EditContext 没有这个输入框。浏览器不提供错误范围、建议列表或读写系统词典的接口，画布也看不到隐藏输入框上的下划线。
- 要在画布内标错、建议和替换，调用 `ui.spellcheck(field, @spelling.dictionary())`，富文本用 `ui.spellcheck_rich`。词典由应用提供，EditContext 下同样可用。下面是只认识一个错词的例子。学习只修改本页的集合。查询可以返回 Promise，字段销毁时中止 `signal`。返回范围用 UTF-16 左闭右开区间，每次至多 1024 项。每个词取前 32 条建议，单条至多 256 个 UTF-16 单元。省略或失败的查询返回空列表。

```js
import { connectSpelling } from "./js/spelling.mjs";
const learned = new Set();
const setup = context => connectSpelling(context, {
  check(text, language, signal) {
    return learned.has("teh") ? [] :
      Array.from(text.matchAll(/\bteh\b/g), m => [m.index, m.index + 3]);
  },
  suggest(word, language, signal) { return word === "teh" ? ["the"] : []; },
  learn(word, language) { learned.add(word); },
});
```

`words_for_language` 自动提供语言标签。自定义 `with_words` 可为 `SpellingLanguage` 返回如 `en-US` 的标签，返回空串则沿用系统语言。`SpellIgnore` 和 `SpellLearn` 是两个菜单项的译文。

## 这一轮不补的能力

对方有、NativeBit 没有，且已经决定这一轮不做的能力。需要其中一项时先提出来，再排批次。

| 能力 | 对方 | 原因 |
|---|---|---|
| 苹果远程推送 | rune | 需要应用作者自己的推送证书和服务器，SDK 单独做不完 |
| 差量更新包 | rune | 只减少下载量，完整更新包已经可用 |
| 独立的 Brotli、Zstd 库 | rune | HTTP 响应由系统解压，应用自己的数据可用 DEFLATE |
| 显卡就绪前先用 CPU 绘制 | rune | 要在 Windows 和 Linux 上再维护一套完整的绘制后端 |
| 最小化后释放显卡资源 | rune | 恢复窗口时要重建全部资源，收益只限长期最小化的窗口 |
| 直接画进编码器的显卡纹理、同一帧内的计算着色器 | rune | 只有录制和图形工具需要，应用可传入自己的外部纹理 |
| 把整个 NativeBit 界面嵌进别家的原生窗口 | nsh | 窗口、输入和生命周期的归属要另行设计。反方向已支持，见[原生视图](host-views.md) |
| 应用自己写 `Cookie` 请求头 | nsh | 有意拒绝。浏览器不允许网页写这个头，桌面端保持一致，[受控字段](phase7.md)都返回错误 |
| 沿曲线排字、现成的调参面板 | rune | 用得少，应用可用[逐字定位](vector.md)和现有滑杆拼出 |
| 按语言标签换数字字形、原位隐藏一段文字、滚轮逐格缓动 | nsh | 用得少，没有它们也能完成相同的任务 |
| 列宽下限取最长单词、Windows 次像素文字、竖排光标 | gpui | 用得少。Windows 文字统一用灰度抗锯齿 |
| 过热时降帧、按住字母连发、凭据只在不存在时创建 | gpui | 只影响个别 macOS 应用 |
| 禁止最小化、禁止移动、当前桌面全屏、列出原生标签 | gpui | 用得少，窗口的其他设置已覆盖常见情形。前两项对方在 Windows 上也有 |
| macOS 服务菜单接收文字 | rune | 只影响个别 macOS 应用 |
| 按扩展单独下载并试运行签名包 | nsh | 对方下载的是 JavaScript 包。NativeBit 应用是编译后的程序，代码随应用更新 |
| 把新块、粘贴规则、按键和命令注册成一个富文本扩展 | nsh | 自定义块、命令、按键和剪贴板各有入口，应用可自行组合 |
| 借用宿主显卡设备、在渲染线程里绘制 | nsh | 会把应用绑定到某一种图形接口。[自定义效果](effects.md)和外部帧已覆盖常见需要 |
| 按最近的父级捕获子树异常并重建 | nsh | MoonBit 的错误需显式处理，程序中止后无法在界面层恢复。失败状态用 `Ui::async_view` 显示 |
| 一次改掉所有弹层的窗口边距 | nsh | 每个弹层可单独指定 |
| 子树留在原位置、按数字优先级延后绘制 | gpui | 弹层已画在最上面。再加一套顺序会让绘制与点击命中不一致 |
| Wayland layer-shell 停靠面板、断开后换显示会话重连 | gpui | 只有桌面环境组件和测试工具需要 |
| 面板的异步回调随窗口迁移 | gpui | Dock 换窗口时重新挂载面板，应用自己保管回调 |
| 视频剪辑引擎：按采样点混音、保持音高的变速试听、直接录成 AAC、回声消除通话、缩略条池、媒体时钟、帧环形缓存、LUT 调色链、播放器分块输入流、dma-buf 导入、容器探测、裁去编码延迟和尾部填充 | rune | 属于剪辑软件的引擎，不属于界面框架。应用可传入自己的 PCM 和视频帧 |
| 把撤销历史存为 JSON、编辑器任意替换片段的双向位置映射、按 Unicode 标量限制输入长度 | rune | 用得少。撤销、代码折叠和按 UTF-16 限长均已支持 |
| 说明文档专用的 Markdown 块（要点、对比、步骤） | rune | 对方自己文档的写法，不是通用 Markdown |
| Web 按需拆包 | nsh | 工具链只产出单个 wasm |
| WebUSB、本机动态插件 | nsh | 前者需要接口认领和驱动权限，后者需要单独的签名与隔离机制 |
| 网页上导入外部纹理 | rune | 网页用 Canvas 绘制，外部画面以帧的形式传入 |
| Windows 上 PDF 的文字查找与选择 | rune | 系统的 PDF 接口只给页面图像 |
| 富文本的词数上限 | nsh | 用得少，已有字数上限和词数统计 |
| 视频上显示浏览器自带的播放栏 | nsh | `Ui::video_controls` 四端一致 |
| 数字框的自定义编解码 | rune | 整数、小数、可空数字和 64 位整数各有字段，其他格式用文本框加应用自己的解析 |
