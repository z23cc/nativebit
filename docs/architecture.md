# NativeBit 架构总览与分阶段路线图

NativeBit 把视图、布局、交互和绘制指令保留在 MoonBit 中。宿主负责窗口、系统事件、字体、图形资源和无障碍接口。三套工作台共用[同一个应用](../examples/workbench_app/app.mbt)，从 `workbench_app()` 可以找到状态更新、视图构造和系统事件映射。

[文档索引](README.md) · [运行工作台](../README.mbt.md#run-the-shared-workbench) · [独立应用](phase6.md#运行-explorer) · [SDK 快照](phase7.md#74-开发命令与-sdk-快照) · [平台验收记录](phase4-spec.md#验证记录) · [设备验收](device-evidence.md)

## 1. 核心设计原则

1. **状态显式传递**。应用以 `view(state) -> Element[Msg]` 描述界面，`update` 处理消息。`Theme` 是普通数据。`on_host` 把非节点事件映射为可选消息。
2. **按需生成帧**。输入、动画、帧任务和绘制请求都可以唤醒渲染。运行时按脏位决定是否重建视图、布局或绘制。等待读取文件时可以查询结果而不提交新帧。
3. **批量提交**。每次提交将可见内容编码为 NBFP v1，按能力附带 NBEX v1。图元遍历留在引擎和宿主各自的执行环境中，避免逐图元跨语言调用。
4. **宿主掌握平台资源**。核心不保存 OS 窗口指针、纹理地址或图集坐标。文本布局使用逻辑单位和 UTF-16 偏移，具体字形与回退由平台决定。
5. **分开验证**。纯 MoonBit 包覆盖四个编译后端。原生宿主按操作系统构建。模拟器、软件渲染器与实体设备分别记录结论。

## 2. 总体架构与核心工程约束

```mermaid
flowchart TD
    Input["宿主事件与系统动作"] --> Runtime["element · Runtime 更新状态"]
    Slot["TaskSlot · 当前任务句柄"] --> Desktop["桌面 WindowSource"]
    Desktop --> Runtime
    Callback["Fetch 或文件 Worker 回调"] --> Web["WebDriver 消息队列"]
    Web --> Runtime
    Runtime -->|每帧至多一条消息| Task["应用 frame_task"]
    Task -->|推进进度或提交结果| Runtime
    Runtime --> View["应用 view 与 base 组件"]
    View --> Lower["Element 生成 FrameArena 与动作表"]
    Lower --> Scene["engine · 对齐保留的 Scene"]
    Scene --> Layout["布局与命中几何"]
    Layout <--> Text["TextLayoutPort · 平台排版或测试桩"]
    Layout --> Encode["裁剪、合批与指令编码"]
    Encode --> Packet["NBFP v1 与可选 NBEX v1"]
    Packet --> Draw["宿主提交与呈现"]
    Draw -->|提交结果| Runtime
    Scene -.-> Inspect["语义树与场景审计"]
    Packet -.-> SVG["无头 SVG 导出"]
```

图中展示完整路径。一次调度可以跳过其中多个步骤。

### 2.1 应用与保留场景

- [`headless/`](../headless/) 在 element 节点上绑定控件行为与语义，只依赖 element 和 engine。应用可直接提供皮肤，也可选择 base 的默认外观。
- [`base/`](../base/) 提供受控输入框、列表、菜单和命令面板等组件。应用持有模型。焦点作用域、键盘导航、快捷键仲裁、滚动和指针捕获由引擎维护。
- [`element/`](../element/) 将带 `Msg` 的视图转换为可复用的 `FrameArena`，单独保存动作映射。[保留场景](../engine/frame_arena.mbt) 通过槽位与代数组成的 `StableId` 关联节点，槽位复用后旧 ID 失效。
- 保留层的设计约束包括不保存用户闭包、trait object 或 `Msg` 泛型，交叉引用使用整数 ID。MoonBit UI 状态在 UI 线程更新，系统回调将变更入队。需要同步回答的输入法和无障碍查询读取已发布的镜像。
- 样式由纯值补丁表达。动画使用[解析弹簧](phase2-p210-spring-spec.md)和呈现变换。持久化由应用显式选择 `PersistSlice`，运行中的系统资源由宿主重新创建。

[日志查看器](../examples/logviewer_app/logviewer.mbt)是纯 Signal 应用，在挂载时安装 [`FrameWork`](../signal_work/command.mbt)，复制、取消和追加都作为命令提交。命令只执行一次，绘制重试不会重放。复制结果由宿主回送。Web 回执在编号高位带上驱动实例的会话号，旧会话的回执不能确认新会话中复用的编号。查询切换时取消旧代的追加数据。

[拖动捕获](../element/drag.mbt)开始时保存已接受帧的命中矩形，捕获失效后派发取消，避免重试中的新布局改变旧画面上的拖动坐标。

### 2.2 一帧中哪些工作可以跳过

| 环节 | 触发与复用 |
|---|---|
| 更新视图 | `dirty_view` 同时标记 `dirty_paint`。视图无需更新时，运行时可继续使用原有场景。 |
| 匹配子节点 | `Scene::reconcile_node` 顺序扫描相同键的前缀。顺序稳定、尾部追加或截短时省去查找表。两侧都有未匹配的后缀时才按键建立队列，重复键按原顺序消费。节点类型和键均匹配才复用槽位。 |
| 布局 | 场景对齐发现结构、几何或文本度量变化时置 `dirty_layout`。单纯换色可以跳过布局。窗口尺寸等外部变化也可以直接请求布局。 |
| 编码 | [编码器](../engine/packet.mbt) 用同一组相交边界生成裁剪指令和子树裁剪范围。矩形计算透明度后再判定可见性，按画序合批。 |
| 提交 | [运行时](../element/runtime.mbt) 按需提交完整的可见帧指令。`Accepted` 后发布对应几何。`Retry` 保留重试需求。扩展能力不支持或图标失效时可降级或刷新后有限重试。 |

这里的增量优化发生在调度、场景复用、布局和可见性处理。NBFP 包仍描述本帧可见内容。默认渲染不依赖上一帧的像素，也没有按脏矩形向宿主发送差量包。[128 行微基准](../engine/frame_bench_test.mbt) 分别测量场景匹配与编码，计时范围见 [README](../README.mbt.md#engine-cpu-cost)。

### 2.3 宿主边界

Windows 工作台使用 [`@element.step_window`](../element/host_command.mbt) 驱动单窗。它消费 `DispatchBatch`，根据输入和帧需求决定是否调用渲染路径，返回 `FrameDemand`。宿主读取 `needs_frame`、`max_ack_serial` 和提交结果。macOS 的多窗口泵和 Web 的浏览器回调各自调度共享运行时。

原生协议分为[线格式](../platform/common/nb_wire.h)、[公共宿主接口](../platform/common/nb_host_core.h)及各平台头文件。绘制扩展能力与窗口、剪贴板、输入等外壳能力分开协商。Web 另有 [Wasm-GC 与 JavaScript 批量传输合同](../platform/web/WEB_ABI.md)。

### 2.4 从选择文件到替换表格

[Explorer](phase6.md) 是纯 Signal 应用。两个入口复用同一份 [State 和 update](../examples/explorer_app/explorer.mbt)，[Explorer 视图](../examples/explorer_app/app.mbt)把每次更新的结果交给 Signal 控件。后台完成 I/O 和 UTF-8 校验，应用线程负责分行与提交。两边的唤醒方式不同。

| 路径 | 文件从哪里来 | 结果如何进入应用 |
|---|---|---|
| macOS、Windows x64 | [桌面适配器](../templates/explorer/desktop/session.mbt.in)处理 `--open`、Recent，以及[窗口](../templates/explorer/desktop/window.mbt.in)上系统选择器和拖放交来的文件。每批由原生线程按顺序读取 | 适配器在有工作时登记 `FrameWork::on_frame`，每帧轮询一次，空闲时不请求帧。选择器和拖放的结果经驱动的输入队列按到达顺序交给 `deliver` |
| Web | [导入器](../templates/explorer/web/files.mjs.in)把用户选择或拖入的文件交给模块 Worker。启动失败时用 FileReader | [SignalWebEntry::post](../platform/web_signal/post.mbt) 把回调排进驱动的输入队列，成功后由 JS 唤醒。回调排在先到的输入之后，写门关闭时等待 |

选择器结果和拖放都绑定到本窗口，与按键走同一条输入队列，所以拖入后紧接着按 Esc 可以取消新导入。等待用户操作时适配器不请求帧，系统可以休眠。后台读取进行中，宿主按帧任务的就绪条件缩短等待。

[帧任务](../examples/explorer_app/tasks.mbt)从最新状态选择一个推进动作，在应用线程内分片处理搜索、排序或分行。没有工作时返回 `None`。导入使用票号丢弃迟到结果，整批分行成功才替换工作区。取消和错误都保留原表。详见[切片上限](phase6.md#64-排序和导入也可取消)与[桌面偏好边界](phase6.md#66-桌面文件选择与偏好)。

### 2.5 从请求到响应

[`http`](../http/) 负责跨平台的请求校验、JSON 诊断和响应类型。独立项目 RequestLab 为每份草稿保存各自的在途请求编号，收到结果时再次核对该编号，避免取消或替换前发出的请求覆盖当前结果。

- **macOS** 在窗口的 [`WindowSource`](../element/window_source.mbt) 中轮询[客户端](../platform/macos/http_client/)。[`TaskGroup`](../task/task_group.mbt) 在 UI 线程按编号管理并发任务句柄，平台适配器负责后台执行和取消。
- **Web** 在每帧的 `beforeStep` 中安排同步，由 [Fetch 适配器](../platform/web/http_client.mjs)读取有序请求集合。每个请求单独持有 AbortController。收到响应后，入口调用 `WebDriver::post_message` 投递结果，成功才唤醒宿主。Windows 尚无对应的 HTTP 适配器。

[外观和密度](phase7.md#72-主题与控件)由应用状态选择，`CodeDocument` 保存文本和词元，显示时才按主题生成 UTF-16 颜色区间。[代码排版](phase7.md#73-代码排版与-json)沿用形状 ID 和 NBFP v1。macOS 与 Web 支持局部着色，Windows 回退到普通文本。

## 3. macOS 首发主路径职责划分

### 3.1 窗口与生命周期

[`platform/macos/`](../platform/macos/) 负责 AppKit、窗口、菜单、文件面板和事件分派。每个窗口有独立的视图、`CAMetalLayer`、焦点与视口。融合标题栏的可拖动区域带窗口指标代数，宿主在对应帧被接受后更新，给系统窗口按钮和缩放边缘留出空间。

[`platform/apple/native/`](../platform/apple/native/) 负责共享 Metal、CoreText、图集、PNG 编码和 GPU 提交控制。资源域决定哪些窗口可以共享资源。宿主将 GPU 在途资源的寿命与窗口分开，关窗后的完成回调只释放相应提交持有的资源。

阅读早期规范时，按下表定位 Phase 4 拆分后的实现。旧文件的行号只适用于当时的提交。

| 早期 macOS 文件 | 当前 Apple 共享层 | 主要职责 |
|---|---|---|
| `nb_host_macos.m` | [nb_apple_context.m](../platform/apple/native/nb_apple_context.m) | 资源域、整形与 GPU 统计 |
| `nb_metal_renderer.m` | [nb_apple_metal.m](../platform/apple/native/nb_apple_metal.m) | 帧包校验、图形管线与离屏计时 |
| `nb_text_atlas.m` | [nb_apple_text_atlas.m](../platform/apple/native/nb_apple_text_atlas.m) | 文本布局、字形缓存与图集 |

### 3.2 输入与无障碍

事件环使用 16 B 记录头与变长载荷。按键信封将物理按键与系统解释结果关联，防止同一按键重复插入。应用根据宿主提供的 `primary_mod` 解释快捷键。

`NSTextInputClient` 依据 UTF-16 文本镜像和最新滚动偏移定位中文候选窗。无障碍桥按需从已接受的帧生成 NBAX 快照，系统动作通过事件路径回到运行时。Counter 和日志查看器使用 v1。v2 支持复选、单选和开关。[v3](phase5-spec.md#51b3-标签页与下拉选择) 传递标签页和面板的关联，以及下拉框的展开、活动和选中状态。Gallery 和 Explorer 使用 [v4](phase5-spec.md#51b4-对话框提示与通知)，增加模态对话框、触发器的提示文本和状态播报。每个窗口只记录最近一次实际播报的节点和文本。编辑器、焦点和无障碍的验证条件见 [Phase 3](phase3-spec.md)。

### 3.3 Metal 与文本

默认路径直接绘制到 drawable。图集分配和上传时锁定本次提交使用的资源，放弃编码或命令缓冲区完成后释放。四边形和文字分开处理。直线 sRGB 颜色在线性空间预乘并混合，R8 用于覆盖率，BGRA8 用于彩色字形。圆角裁剪、图标和外部表面通过 [NBEX](phase2-p211-inspector-spec.md) 扩展。

CoreText 在逻辑单位下排版，返回行度量、命中映射和宿主管理的 `shape_id`。物理像素和图集只在宿主内部处理。纯 MoonBit 的 `DeterministicMetricsShaper` 用于无头回归，其几何快照与 CoreText 的基准分开维护。

## 4. 跨平台后端接入点

| 入口 | 窗口、输入和无障碍 | 绘制与文本 | 实现边界 |
|---|---|---|---|
| [macOS 工作台](../examples/workbench/) | AppKit、NSTextInputClient、NSAccessibility | Metal、CoreText | 多窗口、原生菜单与对话框、只读检查器 |
| [Windows 工作台](../examples/workbench_win/) | Win32、TSF、UI Automation | D3D11、DirectWrite | 单窗工作台，[SDK 同级窗口](phase7.md#717-windows-多窗口)，WARP 用于 CI。另有[实体机验收包](windows-acceptance.md) |
| [Web 工作台](../examples/web_workbench/) | EditContext、textarea 回退、ARIA | Canvas2D、浏览器排版与字体版本 | [自动回归和前台人工验收](phase4-spec.md#63-下一轮验证顺序)分别记录 |
| [iOS 探针](probes/p40c-ios-probe-report.md) | UIKit，IME 测量用 UITextView | 共享 Metal 与 CoreText | Simulator 已验证直接提交，自绘输入和签名真机待验 |
| [Android 窗口探针](probes/p45-android-vulkan-spike-report.md) | Activity、SurfaceView | Vulkan 1.1 矩形与裁剪 | [系统排版与批量 JNI](probes/p45-android-text-route-report.md) 在另一个 APK 中验证，尚未接入 Vulkan 图集 |

## 5. 构建与持续验证

[`moon.mod`](../moon.mod) 默认目标是 `native`。该目标同时包含不同操作系统的宿主包。按 [README 命令](../README.mbt.md#commands)选择纯包和本机宿主，避免链接其他平台的 SDK。macOS 的 Objective-C 代码由 [构建脚本](../scripts/build_macos_host.sh) 使用 `-fobjc-arc` 编译为静态库，在可执行包链接。

[独立应用 CLI](../scripts/nativebit.py)在项目自己的 `_build` 中创建临时 Moon 工作区。`doctor` 只读检查入口和工具路径。使用解压包时，[快照校验器](../scripts/sdk_snapshot.py)复核实际文件和清单。`--locked` 还要求项目的 `nativebit.lock` 匹配，校验失败时不启动编译。`pin` 只显式记录快照。`dev` 把严格模式传递给每次重启，`package` 要求全新的输出目录。详见[开发与交付流程](phase7.md#74-开发命令与-sdk-快照)。

| 工作流 | 触发条件 | 覆盖 |
|---|---|---|
| [check](https://github.com/z23cc/nativebit/blob/main/.github/workflows/stable_check.yml) | PR 或推送到 main | 三系统四后端共享包及四个模板、格式与 ABI、[Web 预览检查](../scripts/check_web_preview.py)、只读 SDK 复建与[快照测试](../scripts/test_sdk_cli.py)、macOS 宿主与双浏览器、Windows 宿主与 WARP、Linux Chrome 工作台 |
| [phase4-probes](https://github.com/z23cc/nativebit/blob/main/.github/workflows/phase4_probes.yml) | 手动或 main 上匹配指定路径的变更 | Web 桥接与字体、iOS 准入判定测试、双目标构建与 Simulator |
| [android-spike](https://github.com/z23cc/nativebit/blob/main/.github/workflows/android_spike.yml) | 手动 | 生命周期与混排校验器测试、锁定 NDK 下的两个双 ABI APK |

无头测试从语义树、场景审计、NBFP 回放和 SVG 导出检查逻辑。宿主测试再检查绘制结果和系统桥接。浏览器预览的零导入预算与工作台的下载预算分别计算，见 [Web 体积表](../README.mbt.md#web-size-budgets)。

## 6. Phase 0 历史测量

以下数据来自早期最小探针。探针代码已移除，326 KB 只适用于当时的二进制。工作台的整机数据见 [Phase 3 报告](phase3-benchmark-report.md)。

1. **工具链与体积（Apple M5 Max, macOS 27.0.1, `moon 0.1.20261207` / `moonc v1.0.0-rc2`）**：
   - `moon build --target native --release --strip` 产出单二进制 **326 KB**，`otool -L` 仅链接 `libSystem`、`libobjc` 与 Apple 系统 Framework。
   - 库包声明 `link` 会被误当作可执行文件链接 `_main`；可执行包的 `stub-cc-flags: "-fobjc-arc"` 不会传递给依赖库包的 `native-stub`（实测 `objc_arc=false`）。
2. **FFI 与语言运行时核实**：
   - ARM64 反汇编证实 `#borrow` 传入 `FixedArray[Byte]` 与 `String` 零 `incref`/`decref`、零拷贝；`FuncRef` 需用封闭 lambda 字面量构造，底层为零包装裸函数指针直传。
   - `String::length()` 在本机 `native`、`wasm-gc`、`js` 三目标实测均恒等于 UTF-16 码元数（`"abc"=3`、`"你好"=2`、`"🚀"=2`、`"👨‍👩‍👧‍👦"=11`）。
   - `moonbit.h:83-110` 与 `moonbit_runtime.h:33-35` 证实非原子 `int32_t rc` 且 `MOONBIT_TRIAL_DELETION` 默认 `0`；本机 `NSWindow.h:659` 证实 `performWindowDragWithEvent:` 立即返回且可能不发 `mouseUp`。
3. **Element 构建微基准（本机 `native --release`，仅构建与释放，不含 `layout`/`encode`）**：
   - 原草案 1 万行（30,001 节点）：1.77–1.98 ms（3,000 节点 0.19 ms）；全标量 `LayoutStyle` + 内联 `key` + `sealed` 降至 **1.19–1.26 ms（-36%）**；深拷贝 `map` 增耗 +45%~50%；10 万行不虚拟化 21.5 ms vs 60 行视窗 10.5 µs。
4. **Phase 0 探针 Metal/CoreText 基准（注意：基于旧单图集与 `setVertexBytes` 离屏同步 wall time，不含 present，不可直接背书新协议）**：
   - MSL 编译：冷 131.1 ms / 热 2.46 ms；未缓存 CoreText 33 字形 7.0–11.1 ms；1600×1000 离屏同步全量 0.33–0.38 ms。

---

## 7. 分阶段实施路线图

| 阶段 | 交付与后续工作 |
|---|---|
| [Phase 1](phase1-spec.md) · 已完成 | 视图与场景、Flex/Box 布局、NBFP v1、首个 AppKit/Metal 宿主 |
| [Phase 2 第一批](phase2-spec.md)及[第二批](phase2-batch2-spec.md) · 已完成 | 中文输入、10 万行列表、受控组件、脚本与预览、弹簧、NBEX 与检查器 |
| [Phase 3](phase3-spec.md) · 已完成 | 多窗口、编辑器、可变行高、外部表面、无障碍和 [Electron 同机对照](phase3-benchmark-report.md) |
| [Phase 4](phase4-spec.md) · 进行中 | 共享工作台和平台接口已落地。Windows 与 Web 待人工验收，iOS 待签名真机验证 |
| [Phase 5](phase5-spec.md) · 预览准备 | Counter、Gallery 和日志查看器已在 macOS 和 Web 实测。[资源与性能记录](phase5-spec.md#53-资源与性能验收)覆盖持续滚动、空闲、开关窗与浏览器重挂。Windows 桌面交互和硬件对照待验。移动端等待[实体设备准入](phase5-spec.md#54-移动端准入决定) |
| [Phase 6](phase6.md) · 已集成至 6.6 | 七个组件、拖动捕获、开发重启和应用打包。Explorer 支持[分帧任务](phase6.md#64-排序和导入也可取消)、[后台读取](phase6.md#65-后台读取文件)、[桌面多选、拖放、最近文件和偏好](phase6.md#66-桌面文件选择与偏好)。 |
| [Phase 7](phase7.md) · 已集成至 7.21 | [组合控件与样式](headless.md)、[多标签模块和动作目录](actions.md)、[并发任务组](phase7.md#79-并发任务组)、HTTP、主题与密度、代码排版和 JSON 诊断。[模块订阅与视图复用](phase7.md#710-模块订阅与任务归属)、增量布局、局部重绘和[桌面窗口管理](../platform/desktop/windows.mbt)。[分栏](dock.md)和[工作区恢复](workspace.md)共享面板 ID。[文件树](files.md)和[数据流](streams.md)通过窗口事件循环更新。统一 CLI 支持 SDK 快照、严格复建和 [UI 检查与回放](ui-testing.md)。[四套模板与独立应用验证](phase7.md#74-本地验证记录) |
| [Phase 8](phase8.md) · 已集成至 8.3 | [代码编辑器](editor.md)、[终端模型与 macOS PTY](terminal.md)及[桌面集成示例](studio.md) |
| [Phase 9](phase9.md) · 已集成至 9.3 | [macOS 文件版本与原子保存](files.md#source-documents)、[Studio 冲突处理、关闭确认和草稿恢复](studio.md)、[项目搜索与定位](studio.md#search-project-text) |

`nativebit new` 默认生成的[外部计数器](../templates/counter/app/counter.mbt.in)是纯 Signal 应用，不导入 `element`。应用提供 `Counter::load(platform~)` 和 `host()`：macOS 和 Windows 的 `run_signal` 通过共用的 [SignalHost](../signal_host/signal_host.mbt) 驱动它，浏览器入口用 [SignalWebEntry](../platform/web_signal/entry.mbt) 按同一套 `nb_wb_*` 导出接入 [JS 宿主](../platform/web/js/nb_web_host.mjs)。Gallery、Logviewer 和 Explorer 模板同样是纯 Signal 应用，与 Counter 共用同一组平台入口：[macOS](../templates/counter/macos/main.mbt.in)、[Windows](../templates/counter/windows/main.mbt.in) 和 [Web](../templates/counter/web/main.mbt.in) 入口通过 `run_signal` 或 `SignalWebEntry` 接入相同的宿主路径，各模板目录只补充探针、Explorer 桌面适配器等覆盖文件。[构建工具](../scripts/nativebit.py)在消费者的临时工作区链接静态库或生成 Web 站点。

平台成熟度与 SDK 接入进度分别记录，桌面与 Web 继续执行 [Phase 4 的发布验收](phase4-spec.md#63-下一轮验证顺序)。Android 现有证据见[窗口恢复](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证)和[系统文本](probes/p45-android-text-route-report.md)。
