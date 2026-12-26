# NativeBit 文档

[项目首页](../README.mbt.md) · [工作区与目录迁移](architecture/workspace.md) · [快速开始](../README.mbt.md#quick-start) · [架构图](architecture.md) · [构建与测试](development.md#commands)

**应用界面统一采用 Signal**。[Studio 9.3](phase9.md) 支持项目搜索。独立项目可用 `doctor` 检查环境，用 `pin` 记录已验证的 SDK，交付时加 `--locked` 复建。当前[源码 SDK 候选版](preview.md)为 `0.2.0-rc.1`。`0.2.0` 的[开发者预览条件](phase5-spec.md#55-开发者预览准备)仍有待验项。另有一条并行的 [TSX 界面线](#tsx-界面)，B1 编译器和 B2 的 macOS、Web 运行时已合入 main。

## 升级到 Signal

旧版 Elm 项目需要迁移。要复现旧应用，请保留原 SDK 快照和锁文件。新建项目请从当前模板开始，把应用状态放入 Signal，在作用域内挂载控件并绑定回调。不要把旧版平台入口复制到新模板。

- 界面从 [Counter](../templates/counter/app/counter.mbt.in) 和 [Gallery](../apps/gallery_app/) 开始。`widgets` 提供控件和编辑器，`dock/layout` 处理布局数据，`dock/signal` 负责交互。
- [组件目录](../apps/catalog/catalog.mbt) 在窗口顶部使用 `Ui::title_bar`。它会保留系统按钮空间，自动标记空白处可拖动，Windows 统一标题栏还会绘制最小化、最大化或还原、关闭按钮。按钮支持辅助技术，不占 Tab 顺序。双击空白处遵循桌面系统的标题栏行为。
- 自绘标题栏可向桌面 `run_signal`、`SignalWindowManager::open` 或 `SignalHost::new` 传入 `unified_titlebar=true`。在布局绑定中读取 `let insets = driver.titlebar_insets()`，例如用 `max(insets.height, 36.0)` 保证最小高度。macOS 全屏时系统标题栏高度为 0。仅在系统标题栏高度内为 `safe_left` 和 `safe_right`（单位 pt）留白，系统按钮在右侧时预留右边距。
- 手写标题栏可读取 `driver.draws_window_controls()` 判断是否需要绘制按钮。Windows 开启统一标题栏后由应用绘制按钮，`safe_right` 为 0。用 `driver.window_control(node, Maximize)` 等标记命中区域（`Minimize`、`Maximize`、`Close`），并在按钮点击时分别调用 `driver.minimize_window()`、`driver.toggle_maximize_window()`、`driver.close_window()`。关闭仍通过正常关闭请求。绑定 `driver.window_maximized()` 可切换还原图标。macOS 上操作对应最小化、缩放和关闭。Web 上操作和最大化状态均返回 `false`。
- 用 `driver.window_drag_region(node)` 标记拖动区域，`driver.window_resize_region(node, edge)` 标记无边框窗口的边缘或角落缩放区（`Left`、`Right`、`Top`、`Bottom` 及四角），并自动绑定对应的缩放光标。宿主按绘制顺序扣除后绘制的交互控件，模态层或点击外部关闭的浮层打开时暂停拖动。Web 的边距均为零，标记不触发窗口操作。`Ui::menu_bar` 自动监听 Windows 左 Alt 单键释放，进入菜单栏后再按 Alt 或 Escape 恢复原焦点。如需自定义，可用 `driver.on_alt_release(scope, handler)` 监听左 Alt 单键释放。重复注册返回 `false`，作用域销毁时自动注销。
- 桌面端使用 `run_signal` 或 `run_signal_windows`。Web 使用 [SignalWebEntry](../packages/nativebit/platform/web_signal/entry.mbt)，与同一 SDK 的 JS 一起发布。宿主要求 NBAX v7。
- 旧版阶段记录和示例保留历史接口。当前 API 以各包的 `pkg.generated.mbti` 和模板为准。

## 先选一个入口

| 想做的事 | 从哪里开始 |
|---|---|
| 绘制图表和随主题变化的 SVG | [绘图与图表](charts.md) |
| 给方块加渐变、斜线、融色背景、颗粒、流光或背景模糊 | [渐变与图案背景](box-fill.md) |
| 自己写逐像素的画面，例如极光、水面和纸纹 | [自写效果](effects.md) |
| 编辑多轨片段、修剪素材和控制播放头 | [时间线编辑器](timeline.md) |
| 画直线、曲线、虚线和箭头，并判断指针在哪条线上 | [线条](strokes.md) |
| 用一个数值同时驱动多个节点的变换和绘制 | [独立动画值](animation.md) |
| 把节点连同内容旋转或倾斜 | [旋转与倾斜](turn.md) |
| 显示节点和连线，检查规则并用代码编辑 | [节点图](node-graph.md) |
| 绘制矢量路径或 SVG 图标 | [二维矢量绘制与 SVG](vector.md) |
| 在 macOS 使用 Liquid Glass 原生工具栏 | [Studio 的 AppKit 接入](studio.md#native-macos-toolbar) |
| 拖动标签、调整分栏并保留面板身份 | [7.18 · Dock and SplitView](dock.md) |
| 保存并恢复工作区布局 | [7.19 · Workspace snapshots](workspace.md) |
| 异步列出目录并监听文件变化 | [7.20 · File tree and directory watches](files.md) |
| 分批消费数据并从上次进度恢复 | [7.21 · Bounded streams](streams.md) |
| 编辑代码、定位匹配项并替换 | [8.1 · Code editor](editor.md) |
| 在本地终端收发文本和控制序列 | [8.2 · Terminal and PTY](terminal.md) |
| 比较源码、查看补丁或跟踪彩色日志 | [差异与日志视图](diff-log.md) |
| 搜索项目正文并跳到匹配位置 | [9.3 · 跨文件搜索](phase9.md#93-项目搜索与跨文件跳转) |
| 保存本地源码、切换文档、关闭确认和恢复草稿 | [9.2 · 桌面文档](phase9.md) |
| 在同一个桌面窗口验证文件、编辑器、终端和工作区恢复 | [8.3 · NativeBit Studio](studio.md) |
| 在 Linux 构建、运行和打包 | [GTK 桌面与运行依赖](linux.md) |
| 运行一个最小窗口，验证点击和重绘 | [Counter](../README.mbt.md#quick-start) 是 `new` 的默认模板，也是四套模板中唯一支持 `probe` 的模板 |
| 试用受控组件、键盘导航和无障碍 | [Gallery](examples.md#component-gallery) 展示分段选择、下拉列表、标签页、模态框和通知 |
| 改变窗口语言 | [生成强类型文案和处理复数](language.md) |
| 管理标签页与后台任务 | [模块订阅与生命周期](actions.md#模块订阅与生命周期)介绍文档身份、任务回执和资源释放 |
| 并发任务、进度、持续事件和取消 | [任务组](phase7.md#79-并发任务组)按编号管理窗口内的任务 |
| 发送 GET 或 JSON POST | [HTTP 接入](phase7.md#71-http)介绍 macOS、Windows 和 Web 适配器。独立示例 [RequestLab](../examples/README.md) 使用旧版 Elm 界面，复建需使用它锁定的 0.1.0 SDK |
| 选择颜色、编辑 CSS 色值 | [拾色器](color.md) 介绍面板、通道、色样、取色回调和对比度 |
| 显示图片和动图，或逐像素绘制画布 | [图片与画布](images.md) 介绍 `Ui::image`、`Ui::canvas`、图片缓存和三端宿主 |
| 展示网页或离线 HTML 报告 | [网页](web-page.md) 介绍主文档授权、消息和浏览器限制 |
| 在布局中放置系统视图 | [宿主视图](host-views.md) 介绍 macOS 的 NSView 工厂、输入和无障碍接入 |
| 应用静音、提示音与回放 | [声音](sound.md) |
| 播放视频、定位和自定义控件 | [视频](video.md) 介绍 `Ui::video`、播放状态和各平台入口 |
| 设置字重、对齐、省略号，混排样式和行内链接 | [文本样式](text.md) 介绍段落格式、样式区间和文本查询 |
| 让用户选择并复制界面上的文字 | [选择与复制](text.md#选择与复制) 介绍 `Ui::selectable` |
| 显示 Markdown、流式回答或长文档 | [文本视图与 Markdown](text-view.md) 介绍 `Ui::text_view` 和 `markdown` 包 |
| 在界面里编辑富文本 | [富文本编辑器](rich-editor.md) 介绍 `Ui::rich_editor`、快捷键、只读和协作 |
| 读写富文本的 JSON、Markdown 和 HTML | [富文本文档模型](rich-document.md) 介绍文档、命令、撤销、协作和格式 |
| 显示 TeX 公式 | [数学公式](math.md) 介绍 `math` 包、支持的命令和字体许可 |
| 把 Mermaid 代码块显示为图 | [流程图、时序图与状态图](diagram.md) 介绍 `diagram` 包、支持的写法，以及用 `fence` 显示其他代码块 |
| 自定义控件外观、搜索选择器、弹层与菜单 | [Signal 控件](../packages/nativebit/widgets/pkg.generated.mbti) |
| 浏览全部控件，查看还缺哪些 | [组件对照表](parity.md) 和 `apps/catalog` |
| 组织多个标签页、快捷键与命令面板 | [快捷键、命令面板与多标签应用](actions.md) |
| 定位一次输入、布局偏移或裁剪问题 | [工作台 Inspector](ui-testing.md#工作台-inspector) 支持回看已接受帧和选取组件 |
| 复现一次交互，查看语义树与截图差异 | [UI 检查和回放](ui-testing.md) 覆盖 Web 脚本、视觉基线和 macOS 离屏首帧 |
| 用 moon test 测自己的应用 | [应用测试](testing.md) 在内存里按无障碍树按键、输入和读回界面 |
| 看懂 `NB` 开头的错误编号，找到改法 | [错误码](faults.md) 列出每个编号的原因、改法和框架的处理 |
| 编辑 JSON、标记错误位置或搜索长响应 | [代码排版与 JSON](phase7.md#73-代码排版与-json) 介绍文本着色与查找 |
| 统一配色、布局间距和键盘选择行为 | [主题与控件](phase7.md#72-主题与控件) 介绍配色和控件样式 |
| 测试十万行虚拟列表、流式追加和复制回执 | [Logviewer](examples.md#standalone-log-viewer) 使用生成的日志，适合可重复的测量 |
| 打开自己的文本文件，跨文件搜索、排序和复制 | [Explorer](phase6.md#运行-explorer) 支持桌面与 Web 选择、拖放，以及桌面 `--open`、最近文件和偏好 |
| 管理多个桌面窗口 | [窗口生命周期](phase7.md#716-macos-多窗口)与[双计数器示例](../apps/peers_app/app.mbt) |
| 调试多窗口、编辑器、绘制或宿主集成 | [工作台](architecture.md#4-跨平台后端接入点) 直接从仓库构建，macOS 版本支持多窗口 |

可以[离线安装源码 SDK](phase7.md#离线安装与恢复)，无需克隆仓库。在 SDK 或仓库根目录运行下列命令。项目目录要放在 SDK 之外，创建时必须尚不存在。Windows x64 开发者终端可用 `python` 替代 `python3`。

```sh
python3 -B scripts/nativebit.py new "../MyApp" --template explorer
python3 -B scripts/nativebit.py doctor "../MyApp" --target web
python3 -B scripts/nativebit.py check "../MyApp"
python3 -B scripts/nativebit.py run "../MyApp" --target web
```

打开终端打印的地址即可查看示例，按 Ctrl+C 停止服务。在 macOS 或 Windows x64 上省略 `--target web` 可打开原生窗口。换模板时选择新目录。

## 开发与交付

- **修改应用** · 从生成项目的 `app/` 开始。参阅[组件表](phase6.md#60-组件)、[分帧任务](phase6.md#接入自己的应用)、[桌面文件事件](phase6.md#接入其他桌面工程)和 [Web ABI](../platform/web/WEB_ABI.md)。
- **调试与打包** · [保存后重启](dev-restart.md)监视外部项目。[应用打包](package-app.md)输出本机应用或静态网站。[源码 SDK 打包](sdk.md)输出供开发者复建的 ZIP。
- **严格复建** · 用 [`pin`](phase7.md#74-开发命令与-sdk-快照) 记录已验证的解压包，构建时加 `--locked`。维护者在源码仓库运行 `python3 -B scripts/nativebit.py release-check` 检查 Web 预览。
- **升级现有项目** · 请按[升级到 Signal](#升级到-signal)迁移应用和平台入口。

## TSX 界面

用受限 TSX 编写界面，编译成 JS 包，由宿主驱动 NativeBit 的场景内核：macOS 用 QuickJS-NG 运行，Web 用 Wasm-GC 运行。表单字段和列表行模板按 WebBit 生成的契约做静态检查。这条线与 9.x 并行推进。[TaskDesk](https://github.com/z23cc/taskdesk) 的 B3 切片在 macOS 和 Web 上运行同一个 TSX 组件。

| 部分 | 内容 | 入口与验证 |
|---|---|---|
| B1 · 响应式内核与宿主 ABI | `signal` 在保留式场景上提供细粒度响应式前端，包括条件渲染、`VirtualList` 和受管文本输入。`runtime_abi` 冻结宿主 ABI v1：句柄表、表单、行模板和 7 个生命周期原语 | 两个包的 `pkg.generated.mbti` |
| B1 · `nb-tsx` 编译器 | Bun 编译受限 TSX，读取 `webbit-tsgen` 生成的契约或 Contract IR，输出 `app.bundle.js` 和 `row_templates.ir.json` | [nb-tsx 说明](../tools/nb-tsx/README.md)，`bun run tools/nb-tsx/verify.ts` |
| B2 · macOS 运行时 | `packages/runtime/quickjs` 用加固的 QuickJS-NG 实现桌面 `BundlePort`。`platform/macos` 的 `SignalMacHost` 接入窗口，并从已接受的场景发布 NBAX v7 无障碍树 | 先运行 `bash packages/runtime/quickjs/build.sh`，再运行 `moon test --target native ./packages/runtime/quickjs` |
| 1e · Windows Signal 宿主 | `signal_host` 是两个桌面共用的 Signal 窗口循环。`platform/windows/signal` 的 `run_signal` 经 D3D11/DirectWrite 提交帧，经 TSF 接入输入法，并通过 UIA 发布 NBAX v7 无障碍树，依赖链不含 `element`。`examples/signal_min` 是两端共用的最小应用和确定性检查 | `moon run --target native examples/signal_min_mac -- --check`；Windows 运行 `examples/signal_min_win -- --ci-smoke`，手工项见 [Signal 最小示例](windows-acceptance.md#signal-最小示例) |
| B2 · Web 运行时 | `platform/web_signal` 提供 `SignalWebDriver`。`startTsxApp` 在浏览器挂载编译好的包，`connectSse` 接入带鉴权的 fetch SSE | [Web TSX 冒烟示例](../examples/web_tsx_smoke/README.md)，`node platform/web_signal/js/test_tsx_web_host.mjs` |

QuickJS 只链接进选择使用它的可执行文件和该包自己的测试。`scripts/check_js_runtime_isolation.py` 检查零 JS 制品不会引入它。

## 验收与测量

[7.4 本地验证记录](phase7.md#74-本地验证记录)列出四后端测试、macOS 与 Web 制品、预览预算和独立应用的验证范围。远端结果请按提交号查 [main 的 check 工作流](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain)。人工验收和设备证据另行记录。

| 范围 | 复现和判断依据 |
|---|---|
| 共享包、原生宿主、浏览器 | [测试命令](development.md#commands)、[平台覆盖范围](platforms.md)、[四模板与 RequestLab 构建记录](phase7.md#74-本地验证记录) |
| Web | [预览器与工作台体积](benchmarks.md#web-size-budgets)、[浏览器回放和日志基准](../bench/web/README.md)、[Safari 验收包](web-acceptance.md)、[早期桥接探针](probes/p40c-web-probe-report.md) |
| 桌面 | [Windows x64 验收](windows-acceptance.md)、[Electron 对照](../bench/electron-baseline/README.md)、[历史样本](phase3-benchmark-report.md)与[优化决策](phase3-gate-decisions.md) |
| 移动端 | [iOS 签名设备](probes/p40c-ios-probe-report.md#74-真机复测入口)、[Android 宿主生命周期](android-lifecycle.md)、[Android 窗口探针](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证)、[Android 文本](probes/p45-android-text-route-report.md)、[离线证据汇总及 Safari 检查](device-evidence.md) |

## 分阶段规范

早期规范保留当时的设计、命令和实测值。旧版 macOS 源文件的位置见[Apple 共享层对照表](architecture.md#31-窗口与生命周期)。查现行接口请从[架构总览](architecture.md)和相应包的 `pkg.generated.mbti` 开始。

1. [布局、场景与 NBFP v1](phase1-spec.md)
2. [输入、列表与流](phase2-spec.md) · [组件与验证](phase2-batch2-spec.md) · [解析弹簧](phase2-p210-spring-spec.md) · [NBEX 与检查器](phase2-p211-inspector-spec.md)
3. [多窗口、编辑器、外部表面与无障碍](phase3-spec.md)
4. [跨平台宿主、探针和人工验收](phase4-spec.md)
5. [独立项目、SDK、资源预算和预览条件](phase5-spec.md)
6. [组件、工具、文件导入与桌面集成](phase6.md)
7. [窗口后台任务、HTTP、主题控件、代码排版、SDK 快照、UI 测试、动作目录、控件设计系统、视图与布局复用、Web、macOS 和 Windows 局部重绘、桌面多窗口、停靠面板、工作区恢复、目录监听和流式投递](phase7.md)（已集成至 7.21）
8. [桌面应用](phase8.md)

### 窗口设置

桌面端用 `manager.open(..., settings=[OnDisplay(id)])` 指定显示器，之后调用 `manager.configure(id, Title(name()))`。放在 `scope.effect` 里即可跟随信号，需处理 `WindowError`。macOS 的 `Edited` 和 `RepresentedFile` 分别控制关闭按钮圆点和文件图标。Windows 的 `Edited` 给标题加星号，不支持文件图标。

`displays()` 列出显示器，`watch_displays(scope)` 和 `watch_window(id, scope)` 返回随宿主事件更新的读取函数。外框坐标从主屏左上角向右、向下，macOS 用点，Windows 用像素。`Restore(bounds)` 把外框限制在交叠最多的工作区，屏幕移除后若完全不可见则在主屏居中。`Limits(min=None, max=None, aspect=Some(16.0 / 9))` 限制拖动时的内容比例，最小、最大内容尺寸用逻辑点。用 `Resizable`、`FullScreen`、`Minimized`、`Zoomed` 调整状态。

网页在入口从 `./js/window.mjs` 导入并接入 `connectWindow`，用 `SignalWebEntry::configure` 设置标题或在用户操作时请求全屏。浏览器异步决定，唤醒后用 `full_screen()` 读取结果。拒绝请求和不支持的选项返回 `Unsupported`。

桌面用 `Topmost(true)` 置顶，macOS 用 `AllDesktops(true)` 加入所有空间。`PassThrough(true)` 将清屏色改为透明，点击穿过已提交画面中完全透明的像素。不要给根节点铺满底色。Windows 切换为无边框分层窗口，半透明边缘与桌面混合，局部重绘只提交变化区域。每个变化帧仍有一次复制，适合小型浮层。嵌入原生视图时不支持穿透。Windows 如果无法建立 DirectComposition 而退回直接向窗口呈现，穿透和材质都返回 `Unsupported`。

普通窗口用 `manager.open(..., activate=false)` 可在显示时保留当前焦点，点按新窗口仍能激活。用 `manager.front_to_back()` 读取同组可见窗口的从前到后顺序。`group.ids()` 仍按打开顺序。macOS、Windows 和 X11 支持这两项，X11 窗口管理器可自行决定是否遵从不激活请求。Wayland 对两项都返回 `Unsupported`。

用 `open(..., role=AuxPanel(owner), settings=[Topmost(true)])` 打开不抢焦点的浮动面板。面板跟随所属窗口关闭。

macOS 普通窗口可在打开时传 `TabGroup(Some("docs"))`，将相同标识的窗口编入原生标签组；传 `TabGroup(None)` 禁止编组。用 `manager.tab(id, MergeAll)` 合并，也可用 `MoveToNewWindow` 拆出当前标签、`Next` 或 `Previous` 切换。其他平台返回 `Unsupported`。

`ExcludeFromCapture(true)` 在截屏和录屏中隐藏窗口（macOS 使用 `NSWindowSharingNone`，Windows 10 2004 及以上使用 `WDA_EXCLUDEFROMCAPTURE`，更低版本、Linux 与网页返回 `Unsupported`），可在打开时传入或运行中切换。该选项只是向系统发出的请求，并非安全防护，较新的 macOS 版本仍允许 ScreenCaptureKit 捕获此类窗口。`SizeToContent(true)` 按根节点固有内容尺寸自动调整窗口大小（在最小、最大尺寸和屏幕工作区范围内，以固定上限测量而不反馈当前视口尺寸，避免折行循环；用户手动缩放后即以用户尺寸为准），网页返回 `Unsupported`。在桌面文本框输入文字时默认隐藏鼠标指针，指针首次移动后恢复；Windows 遵循系统的“打字时隐藏指针”设置。macOS 可用 `TrafficLightPosition(Some((x, y)))` 调整红绿灯按钮起点（从右到左的界面从右边算起，传 `None` 恢复默认），其他平台返回 `Unsupported`。穷举 `WindowSetting` 时需补上新增项。

默认关闭最后一个窗口后退出。服务可用 `let release = manager.hold()` 保持运行，在界面线程调用 `release()` 或交给服务作用域的 `on_cleanup`。重复释放无效，最后一个持有者释放后若没有窗口就退出，确认退出时忽略持有数。需要从 Dock 重开时，在窗口作用域之外订阅[启动事件](system.md)，收到 `Reopen(false)` 后在 `on_turn` 里调用 `manager.open`。

### 窗口材质

用 `bind_material` 把窗口背景绑定到主题和布局。返回的函数报告材质是否启用。为真时将侧栏背景留空，为假时用主题的实色背景。作用域销毁或回调返回 `None` 时恢复普通窗口。Linux 不提供窗口材质。

```mbt
let active = manager.bind_material(id, scope, () => {
  let (w, h) = driver.watch_viewport()
  if w < 640 || h <= 0 { return None }
  Some({
    mac: Sidebar, windows: Mica, dark: dark.get(),
    surface: ui.palette.get().bg_surface,
    region: Some(@nb.Rect::new(0, 0, 190, h)),
  })
})
```

此调用为每个窗口设置一个矩形，从内容区左上角按逻辑点量取，`region: None` 覆盖全窗。区域外保留清屏色。应用提供不透明的 `surface`，开启“减少透明度”后直接使用该颜色，切换设置时无需重开窗口。窗口材质不能与透明处穿透或原生子视图同时使用。穷举 `WindowSetting` 需补上 `Material`。

macOS 可以改用 `manager.bind_material_region(id, node, read, radius=12)`。每个窗口最多八个绑定，第九个返回 `Limit`。节点的外接矩形代替 `region`，圆角半径用逻辑点表示。区域跟随布局、滚动和动画，按可见矩形裁剪。编号较大的槽在上层，节点作用域销毁时释放槽。返回的函数在启用时报告 `Active`，不可见或读到 `None` 时报告 `Hidden`。参数无效或与单矩形模式冲突时报告 `Unavailable`。Windows 和 Linux 报告 `Unsupported`。除 `Active` 外都应画实色背景。

macOS 支持 `Sidebar`、`Header`、`Menu`、`Popover`、`HUD`、`UnderWindow` 和 `Glass`。没有玻璃效果时用 `UnderWindow`。

Windows 11 从内部版本 22621 起支持 `Mica`、`MicaAlt` 和 `Acrylic`，更早版本不启用材质。系统铺满整个窗口，渲染器只在指定区域露出材质。

材质上叠加应用的 `surface`。下表使用默认主题，浅色为 `#0F172A` 文字配 `#F8FAFC` 底色，深色为 `#F1F5F9` 文字配 `#0F172A` 底色。自定义主题也应检查正文至少达到 4.5∶1。

| macOS 七种材质 | 主题 | 底色不透明度 | 最低对比度 |
| --- | --- | --- | --- |
| 减少透明度，实测 | 浅 | 100% | 17.21∶1 |
| 减少透明度，实测 | 深 | 100% | 14.99∶1 |
| 半透明，按纯黑到纯白的背景估算 | 浅 | 62% | 6.41∶1 |
| 半透明，按纯黑到纯白的背景估算 | 深 | 88% | 5.39∶1 |

[macOS 测试机](https://github.com/z23cc/nativebit/actions/runs/51639539647)开启了“减少透明度”，七种材质的截图都只测到实色。半透明时暂用保守值，按 sRGB 和线性光两种混合方式估算后取较低值。

[Windows 测试机](https://github.com/z23cc/nativebit/actions/runs/51642219155)分别在纯黑和纯白窗口上方取样，两种背景下的 sRGB 读数相同。叠加 12% 应用底色后，深色亚克力的对比度最低，仍有 7.72∶1。其他桌面上的读数可能不同。

| Windows 材质 | 主题 | 原始取样 | 叠加底色后 | 文字对比度 |
| --- | --- | --- | --- | --- |
| Mica | 浅 | `#F3F3F3` | `#F3F3F3` | 16.09∶1 |
| Mica | 深 | `#202020` | `#1E1F21` | 15.06∶1 |
| Mica Alt | 浅 | `#E8E8E8` | `#EAEAEA` | 14.84∶1 |
| Mica Alt | 深 | `#202020` | `#1E1F21` | 15.06∶1 |
| Acrylic | 浅 | `#D3D3D3` | `#D7D7D7` | 12.40∶1 |
| Acrylic | 深 | `#545454` | `#4C4D4F` | 7.72∶1 |

### 系统菜单

从 `host/menu_codec` 用 `standard_menu(Standard(Edit), 8U, 0U, words=s => ui.menu_word(s), app=name)` 生成菜单行。编辑、窗口分别占用连续的 7、4 个编号，其他项各占一个。在应用子菜单下添加 `Standard(About)`、`Standard(Services)`、`AppHide`、`Standard(HideOthers)`、`Standard(ShowAll)` 和 `AppQuit`。穷举 `MenuRole` 时补上 `Standard`。`ui.menu_word` 按当前词条翻译这些标签，译文里的 `{app}` 换成应用名。

macOS 用 `manager.set_menu(id, snapshot)` 安装到系统菜单栏，更新时递增版本号。编辑快捷键和 Cmd+M 仍由应用处理。Windows 用 `Ui::menu_bar` 展示行，在回调中调用 `manager.perform_menu_role(id, row.role)`，支持撤销、重做、剪切、复制、粘贴、全选、最小化、最大化切换和退出。没有对应系统动作或原生菜单栏时返回 `Unsupported`。
