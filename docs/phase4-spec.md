# NativeBit Phase 4 实施规范与多平台验收

## 验证记录

**现行范围** · [主线检查](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain)覆盖三系统的共享包、四个独立模板、macOS 和 Windows 原生宿主及 Web 工作台。Linux 运行共享包和 Web 检查，尚无 Linux 窗口宿主。[7.4 的 SDK 验证](phase7.md#74-本地验证记录)另列 macOS 和 Web 交付数据。独立的 RequestLab 只接入这两个平台。Windows 交互桌面、Safari 和[移动端设备证据](device-evidence.md)仍需独立采集。

**Phase 4 基线** · 下表保留 2026-12-12 [`94f6598`](https://github.com/z23cc/nativebit/commit/94f659879abae63935e86313468a7ba4a8cac326) 上的三次运行。后续 Android 窗口和文本实测见 [Phase 5 移动端准入决定](phase5-spec.md#54-移动端准入决定)。

| 工作流 | 本次触发 | 通过 | 实际覆盖 |
|---|---|---|---|
| [check](https://github.com/z23cc/nativebit/actions/runs/48994692913) | 推送到 main | 7/7 | 三系统四后端核心包、macOS 宿主、Windows WARP 探针与 MSVC 验收包、Chrome 工作台、WebKit 和 Chromium 回归 |
| [phase4-probes](https://github.com/z23cc/nativebit/actions/runs/48994700840) | 手动 | 2/2 | Web 批量桥和字体探针、iOS 双目标构建和 Simulator 直接渲染 |
| [android-spike](https://github.com/z23cc/nativebit/actions/runs/48994697150) | 手动 | 1/1 | Ubuntu 上构建窗口与文本两个双 ABI APK，未启动模拟器 |

§1–5 说明设计约束和验收要求。§6.1 按迭代保留实测环境与历史数据，其中第 14–16 项记录 Windows 验收包、Android 窗口和引擎优化。发布前尚缺的证据及复测步骤见 [§6.3](#63-下一轮验证顺序)。

---

## 1. 全局硬约束、预算红线与核心架构裁决

### 1.1 不可退让的 5 条铁律

1. **纯包四后端同构 + 新增语义纯度（`core-semantic-purity`）**：
   - `engine/`、`element/`、`base/` 继续保持零原生依赖、零 `@async`、零 `native-stub`，四后端（`wasm` / `wasm-gc` / `js` / `native`）全绿。
   - **新增语义纯度铁律**：纯包禁止出现单一平台的裸魔数键码（如 macOS Carbon `kVK_*`）或写死的平台主修饰键（如把 `mod_meta` 硬编码为编辑快捷键）。所有物理修饰键由宿主如实上报，由宿主声明 `primary_mod` 并在 `element/` 与 `base/` 解析逻辑编辑快捷键。
2. **RC 三原则与零热路径抽象税**：
   - 保留层（`Scene`、布局缓存、文本缓存、`TextBuffer`）零闭包、零 `&Trait` 对象字段、零用户 `Msg` 泛型、交叉引用只用整数 ID（由 `.mbti` 持续守卫）。
   - 每帧跨语言边界维持单次 `#borrow` 整包提交；禁止引入运行时多态 `PlatformShell` 或热路径 `if platform` 分发，全部宿主能力经编译期静态泛型单态化 + 启动期能力位协商完成。
3. **`examples/web_preview.wasm` 永久硬锁（永不放宽）**：
   - Wave 0 基线 `186297b` 为 97,412 B。引擎优化后，`94f6598` 的预览为 **96,602 B、484 个定义函数、零导入**。`python3 bench/run_bench.py --mode ci --skip-native` 要求不超过 98,200 B、484 个定义函数且零导入。外层工作流另检验体积小于 102,400 B。
   - **W0 验收条件**以改造前的 97,412 B 为参照。该轮仅余 788 B 空间，退出时要求逐字节不变。移动端和 Web 特有逻辑应放在预览不可达的代码路径，后续优化沿用同一组 CI 上限。
   - **Web 生产宿主必须双产物双预算**：`examples/web_preview` 永久冻结为 `<100KB` DCE 看门狗；生产 Web 宿主另建独立包 `platform/web/` 与 `apps/web_workbench/` 并单独核算冷下载总预算。
4. **v1 线协议向后兼容 + 启动期版本握手**：
   - 冻结 `NBFP v1`（64B Header + 32B Cmd + 64B Quad）、`NBEX v1`（32B Header + 48B Entry）、`NBMN v1`、`NBDG v1`、`NBAX v1`（32B Header + 72B Record）及 16B `NbEventHeader` / 24B `NbDispatchEntry` 的既有字节布局；Y 轴翻转留各后端着色器（HLSL/WGSL/GLSL）。
   - 为补齐 16B 事件环与 24B 调度账本缺失的协议版本标识，新增一次性启动握手 `nb_host_protocol_versions(out)`，不改逐条帧/事件字节格式。
5. **非阻塞步进入口与单一权威几何快照**：
   - 纯包提供非阻塞的 [`element.step_window`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/host_command.mbt)。Windows 工作台用它驱动单窗。事件循环、系统回调和屏障确认留在宿主。macOS 多窗、Web 和移动探针各自安排调度。
   - 所有同步 OS 查询（Win32 `WndProc`/TSF/UIA、`UITextInput`、Web ARIA）一律只读已提交镜像，变更只入队禁止同步重入；`Retry` 帧绝不提前发布候选几何。

### 1.2 核心源头架构裁决表

| 承重决策 | Phase 4 终审定稿方案 | 否决 / 延后的备选 | 消除的整类风险 |
|---|---|---|---|
| **D1 · 平台优先级与波次** | **W0**（去 macOS 化 + 5 天三线并行探针）→ **W1**（Windows x64 单窗工作台 + Apple 纯 ObjC 共享层）→ **W2/W3**（生产 Web 与 iOS/iPadOS 双门控候选，按晋级实证排序）→ **Android 延后 Phase 5**（本期仅 Spike） | 四端齐头并进；Web 与 Windows 同波生产；W1 承诺物理双窗 Windows 产品；无条件写死 iOS Wave 2 | 杜绝在纯包仍含 `kVK`/`mod_meta` 耦合时强上新宿主，避免 iOS 工具链或 Android 文本排版阻塞桌面主线 |
| **D2 · ABI 与包边界** | C 头三分：`platform/common/nb_wire.h`（纯线格式 + 版本握手）、极简 `platform/common/nb_host_core.h`（仅经第二宿主证实的公共签名）、`nb_host_<os>.h`；Apple 共享 `platform/apple/native/`（~5,250 行零 AppKit）；MoonBit 统一 `HostSession::step()` | 736 行 `nb_host.h` 原样升格为全平台必选；共享拉取式 `HostPump`；运行时 trait object `PlatformShell` | 兼容桌面拉取与移动/Web 推入两类主循环；消除跨 OS 链接与协议版本盲区；热路径零虚表 |
| **D3 · 渲染/文本/输入/AX** | **Win**: D3D11 + DirectWrite + TSF + UIA（WARP CI）；**Apple/iOS**: 共享 Metal（`ImageIO` + 后台 GPU 闸门）+ CoreText + `UITextInput` + `UIAccessibilityContainer`；**Web**: Canvas2D 双图集先行 + 条件 WebGPU、同步 `TextLayoutPort` + 字体 `font_epoch` 切换、`EditContext`+隐藏 `textarea`、首帧 `Accepted` 常驻轻量 ARIA；**Android Spike**: 薄 Vulkan 1.1 + `Activity`/`SurfaceView` + 对比 JNI `StaticLayout` vs HarfBuzz/FreeType | Windows 首上 D3D12；Web 首上 WebGPU 或两阶段原地替换 `shape_id`；iOS 套隐藏 `UITextField`；Android 选 `wgpu` 或 `GameActivity` | 避开 D3D12/WebGPU 过早故障域；三端统一“旧 `Accepted` 几何可查询、组字期延迟 `font_epoch` 生效”合同；`KeyInterp` 5 变体零扩张 |
| **D4 · 能力非对称与 0 B 规则** | 能力三分离：`NBEX required_caps`（渲染专用）\| 独立 `nb_host_shell_caps` + `primary_mod` \| 平台 quirks 不进核心头；现 kVK 值定名为 **NB 虚拟键表 v1**；安全区/软键盘/生命周期走 `HostCommand` 归 `element/` 解码（共享 `metrics_gen`）；触屏滚动归宿主 `Pointer(Cancel)+Scroll`；0 B 方案清触屏 hover | 在 `engine` 重编键码表或扩 `HostSignal`；宿主伪造 Ctrl 为 Meta；放宽 `web_preview` 484 函数红线 | 实测守住 `web_preview` `+0 B / +0 函数`；杜绝触屏粘滞 `:hover` 与最低公分母抽象 |
| **D5 · 工具链与 CI 门禁** | `core-semantic-purity` + `wire-abi-parity`；Windows MSVC `cl.exe`（`clang-cl` 备选）+ 无 HWND WARP CI + 实体双屏最小第二 HWND 验焦；Apple 共享层 `grep` + `iphonesimulator -Werror`；Web 双轨门禁 + Playwright 双浏览器 | 用 WARP/SwiftShader 计时冒充性能；把未验证模拟器塞进 PR 阻塞；预览与生产共用预算 | 每一波可独立编译、独立回归、独立止损，不污染既有 macOS 与纯包绿灯 |

### 1.3 三组分离能力矩阵（冻结规范）

- **组 1 · 渲染能力位（`NBEX required_caps`，维持不变）**：`NB_CAP_ROUNDED_CLIP (1<<0)`、`NB_CAP_R8_ICON_ATLAS (1<<1)`、`NB_CAP_OFFSCREEN_SURFACE (1<<2)`。
- **组 2 · 外壳与输入能力位（新增 `nb_host_shell_caps(app_handle) -> uint32_t` + `nb_host_primary_mod(app_handle) -> uint32_t`）**：

| 能力位 / 字段 | macOS | Windows (W1) | iOS / iPadOS | Web 生产宿主 | 缺失时的确定性降级契约 |
|---|---|---|---|---|---|
| `primary_mod` | `mod_meta` | `mod_ctrl` | `mod_meta`（外接键盘） | 按 UA 报 `meta`/`ctrl` | 宿主如实上报物理修饰键；`element`/`base` 据 `primary_mod` 匹配编辑键（Windows 必验 `Ctrl+C` 触发、`Win+C` 不触发） |
| `NB_SHELLCAP_MULTI_WINDOW` | 1 | W1: `0`，7.17 SDK: `1` | 0 | 0 | Windows 工作台仍为单窗，SDK 支持[同级窗口](phase7.md#717-windows-多窗口) |
| `NB_SHELLCAP_NATIVE_MENUBAR` | 1 | 0 | 0 | 0 | `menu_set` 如实报不支持，`element`/`base` 降级为自绘 Overlay 菜单 |
| `NB_SHELLCAP_AUX_PANEL` | 1 | W1: `0` | 0 | 0 | Inspector 等辅助面板降级为应用内停靠或 Overlay 抽屉 |
| `NB_SHELLCAP_SYSTEM_FILE_DIALOG` | 1 | 1 | 按异步选件接入 | 0（仅手势触发） | 统一以选择结果或宿主授权令牌为边界，不暴露裸文件系统假设 |
| `NB_SHELLCAP_HOVER_POINTER` | 1 | 1 | 0 | 按媒体查询动态 | 触屏 `Up/Cancel` 同组补发 `Move(-1,-1)` 清 hover（0 B 方案） |
| `NB_SHELLCAP_TOUCH_DIRECT` | 0 | 按设备 | 1 | 按设备 | 宿主识别 touch-slop 后发 `Pointer(Cancel)` + 标准 `Scroll` |
| `NB_SHELLCAP_SOFT_KEYBOARD` | 0 | 0 | 1 | 移动浏览器 1 | 软键盘遮挡经 `HostCommand` + `metrics_gen` 通知，不误触发文档 resize |
| `NB_SHELLCAP_SAFE_AREA_INSETS` | 0 | 0 | 1 | 移动浏览器 1 | 安全区四边 insets 经 `HostCommand` + `metrics_gen` 通知 |
| `NB_SHELLCAP_SF_SYMBOLS` | 1 | 0 | 1 | 0 | `base/` 以 `RawR8` 为跨 OS 真源，`SfSymbol` 仅作 Apple 增强通道 |
| `NB_SHELLCAP_SYNC_CLIPBOARD` | 1 | 1 | 1 | **0** | 为 0 时粘贴经事件账本 `InsertText`/`SpillRef` 注入，严禁同步阻塞读取 |
| `NB_SHELLCAP_RELIABLE_AX_DETECTION` | 1 | 1 | 1 | **0** | 为 0 时首个 `Accepted` 帧后常驻轻量 ARIA 镜像 |

- **组 3 · 平台 Quirks**：不进 `nb_wire.h` 或 `nb_host_core.h`，仅写入各宿主实现规格（如 Web `textformatupdate` 子句样式有损折叠为 0/1、Canvas2D `Path2D` 圆角近似、iOS `Info.plist` 120Hz 声明）。

---

## 2. Wave 0 · 协议与语义去平台化、三层头拆分与 5 天并行探针（P4.0）

> **时间盒与范围**：建议上限 **5 个工作日**，**不交付任何新宿主产品**；目标是为全平台清除隐性 macOS 耦合，并用真实工具链与离屏探针消除高风险未知数。

### 2.1 P4.0a — 纯包语义去 macOS 化与单窗入口

1. **NB 虚拟键表 v1（0 B / 0 函数实证方案）**：
   - 纯包采用 `@engine.vk_*` 常量，对应值镜像至 [nb_wire.h](../platform/common/nb_wire.h)。宿主负责把物理键映射为统一键值。Wave 0 保持键值不变，预览器体积和函数数目均未增加。
2. **主修饰键与菜单角色去 macOS 化**：
   - `element/` 依据宿主声明的 `primary_mod` 匹配标准编辑快捷键（`A/C/X/V/Z`），系统菜单角色由平台能力决定。
   - `CursorKind` 在纯包中统一定义，各宿主复用。
3. **非阻塞入口 `step_window` 与共享工作台逻辑**
   - `DispatchBatch` 和 `DispatchItem` 是 `element/` 中的纯数据类型。`step_window` 接收运行时、窗口 ID、批次、时间及宿主端口，返回 `FrameDemand`，其中包含 `needs_frame`、`max_ack_serial` 和可选的 `submitted`。`render_due=false` 时仍处理事件，跳过该次绘制。
   - [共享工作台](../apps/workbench_app/) 提供 `WorkbenchState`、`WorkbenchMsg`、`workbench_view`、`workbench_update` 与脚本，四个后端均可编译。窗口和系统集成留在各平台的可执行包。
4. **移动端/Web 扩展预备通道（`web_preview` 0 B）**：
   - 在 `packages/nativebit/host/dispatch.mbt`（经 `NB_DISPATCH_CHAN_HOST_CMD`）预留三类扩展命令并**强制携带与 `ViewportChanged`/`drag_rects` 同源的单调 `metrics_gen`**：`SafeAreaInsetsChanged(win_id, metrics_gen, top, right, bottom, left)`、`KeyboardFrameChanged(win_id, metrics_gen, x, y, w, h, anim_ms, visible)`、`AppLifecycleChanged(Active | Inactive | Background | MemoryPressure)`。因仅在 `element/` 解码，对 `web_preview.wasm` 严格 **0 B / 0 函数**。
   - 触屏防粘滞 `:hover` 统一采用 0 B 约定：触屏宿主在 `Up`/`Cancel` 同一事件组内紧跟补发 `Move(-1.0, -1.0)` 同帧清 hover（仅当后续真机探针暴露冲突或正式立项 Apple Pencil 悬停时再启用空闲位编码 `PointerKind`）。

### 2.2 P4.0b — C ABI 三层拆分、版本握手与双纯度 CI 门禁

1. **三层 C 头文件拆分（替代单体 736 行 `platform/macos/native/nb_host.h`）**：
   - `platform/common/nb_wire.h`（纯 C99 `<stdint.h>`，零函数声明）：冻结 `NBFP v1`、`NBEX v1`、`NbEventHeader (16B)`、`NbDispatchEntry (24B)`、`NBAX v1 (32B+72B)`、`SubmitResult`、NB 虚拟键表 v1、三组能力位常量及 `_Static_assert`（禁止使用 C `long` 或指针宽定义线格式）。
   - `platform/common/nb_host_core.h`（克制最小公共集）：仅收录经第二宿主（Windows）实证共享的最小 C API（`app`/`window` 生命周期、版本握手 `nb_host_protocol_versions(out)`、`nb_host_shell_caps`/`nb_host_primary_mod`、`submit_ext`、`shape_*` 五件套、账本与 `ack_barrier`/`retire_barrier`、IME 双通道同步、剪贴板、offscreen 读回、`ax_*`、单调时钟）。**不在 W0 提前把 macOS Phase 3 全部私有 API 升格为全平台必选**。
   - `platform/<os>/native/nb_host_<os>.h`：平台私有扩展（macOS 保留 `nb_host_arc`、融合标题栏拖拽区、SF Symbol、`NSMenu`、`NSPanel`、Live Resize trampoline、计时探针与 `test_*`；原 `nb_host.h` 初期保留兼容包装 include）。
2. **协议版本握手**：新增 `int32_t nb_host_protocol_versions(uint32_t *out6)`，一次性上报 `[nbfp_ver=1, nbex_ver=1, event_ring_ver=1, dispatch_ledger_ver=1, nbax_ver=1, wire_abi_ver=1]`，启动期校验失配即拒绝启动。
3. **新增两条 CI 守护门禁**：
   - `core-semantic-purity`（Ubuntu Python 脚本）：禁止 `engine/`/`element/`/`base/` 出现裸 kVK 魔数与硬编码编辑 `mod_meta`。
   - `wire-abi-parity`（三 OS CI）：分别以 Apple clang、MSVC `cl.exe`（或 `clang-cl`）与 GCC/clang 编译 `nb_wire.h` 验证全部 `_Static_assert`、`offsetof` 与 MoonBit 常量逐一相等。

### 2.3 P4.0c — 三线独立并行限时探针（各自止损、互不阻塞）

1. **Windows 工具链与 WARP 探针（W-P1，阻塞 Wave 1）**：
   - 在 GitHub `windows-latest` 实跑最小 MoonBit `native` 程序链接 MSVC `cl.exe` 编译的 `extern "C"` COFF `.lib`（核实 CRT、64 位返回、链接标志；若 MSVC 阻断则用同 ABI `clang-cl` 复验）。
   - 用无 HWND D3D11 WARP 离屏渲染目标读取已知 NBFP v1 样张，断言精确 sRGB 像素与圆角/阴影容差。
   - 三系统核心包验证会分别报告通过、失败和不支持的用例。见 §6.1 第 3 项。
2. **Web 两项硬探针（Web-P1，仅 2 项硬卡，不阻塞 Wave 1）**：
   - **批量传包桥 PoC**：在 100k 列表滚动包长下对比“甲案：`wasm-gc` 批量导出读取”与“乙案：线性内存 `--target wasm` 视图”（已知原样 `web_preview` 编 `--target wasm` 得 `118,139 B` 但无 memory 导出，须实证），测定每帧跨界次数与拷贝耗时。
   - **字体/几何同代夹具**：验证首帧就绪回退字体同步排版 + `FontFaceSet.loadingdone` 触发单次 `font_epoch` bump 走 `NeedReshape` + `Accepted` 一次性切换几何/命中/ARIA（组字期延后至 `UnmarkText` 后）。
   - *(裁剪规则：`EditContext`/隐藏 `textarea` 事件序在同一夹具顺手取样；5 天到期未出结论则列入 Web 晋级阶段，绝不阻塞 Windows W0/W1。)*
3. **iOS 运行时与 Simulator 探针（iOS-P1，独立线，不阻塞 Wave 1）**：
   - 基于本轮已实证的纯 C 标量 UTF（`utf.c` 不开 `MOONBIT_USE_SIMDUTF`）+ 临时 `env.c` 两处 `getentropy` 换 `SecRandomCopyBytes` 方案，推进至最小 UIKit Xcode App 链接双 slice（`arm64-apple-ios` + `arm64-apple-ios-simulator`）并在选定 runner 验证 Simulator 启动与 `MTLCreateSystemDefaultDevice()` 可用性。

---

## 3. Wave 1 · Windows x64 单窗旗舰工作台与 Apple 纯 ObjC 共享层（P4.1–P4.2）

> **本波次是 Phase 4 唯一必达的主线产品波**：Windows 交付首个跨平台原生自绘桌面宿主，同时完成 Apple 底层共享抽离为后续 iOS 铺路且永锁零 AppKit 回归。

### 3.1 P4.1 — Windows x64 单窗旗舰工作台（`platform/windows/` + `apps/workbench_win/`）

宿主已合入 `main`，`windows-host` 已通过 MSVC 构建、WARP 离屏测试和工作台脚本回归。发布前实体机验收待完成，实测记录见 §6。

1. **范围锁死为单窗产品（`NB_SHELLCAP_MULTI_WINDOW = 0`）**：
   - 单窗 `apps/workbench_win` 复用 `apps/workbench_app`，覆盖 100k 定高与可变行高 `VirtualList`、多行中英文 IME 编辑器（`Undo`/`Redo`、双击/三击选区、Tab 缩进）、`StreamGate`、`Ctrl+K` 命令面板、Overlay 菜单、`SurfaceQuad`、主题热切换与 UIA 无障碍。共享工作台按宿主声明的 `primary_mod` 匹配快捷键。物理多工作台窗口留待 W1.5。
2. **Win32 STA 消息泵、焦点围栏与零重入契约**：
   - 单一 UI STA 线程拥有消息泵与 `HWND`；`WndProc`、TSF 与 UIA 的同步回调**一律只读宿主镜像**，任何状态变更深拷贝载荷（绝不缓存含临时指针的 Win32 消息），附 `(window_gen, stable_group_handle, uint64_t serial)` 入账并合并唤醒。
   - 外泵在 `TranslateMessage` / TSF keystroke 之前暂存受焦点围栏阻挡的键，放行时只翻译一次；先消费旧组并同步 IME 模型，再在栈外 `ack_barrier(serial)`；过期组按 `exact_serial` 精确 retire。系统 sizing 或嵌套菜单泵期间仅允许 Win32 同步应答，禁止重入 MoonBit 更新。
3. **Per-Monitor V2 DPI 与融合标题栏**：
   - 建首窗前启用 `DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2`；`WM_DPICHANGED` 采用系统建议 rect 并将 size/scale 合并为单代 `metrics_gen`。
   - 布局采用 DIP，UIA 与 IME 候选框从最近 `Accepted` 几何映射至有符号屏幕物理像素（支持副屏负原点与 100%/125%/150%/200% 混合缩放）。`WM_NCCALCSIZE` 保留最大化工作区，`WM_NCHITTEST` 先交 DWM 再按最近 `Accepted` 交互区划分按钮、拖拽区与四边调整区。
4. **D3D11 渲染管线、色彩一致性与三槽强租约**：
   - 采用 **D3D11 + DXGI Flip-Model**（`DXGI_FORMAT_B8G8R8A8_UNORM` 后缓冲配 `DXGI_FORMAT_B8G8R8A8_UNORM_SRGB` RTV），线性空间预乘 `ONE / INV_SRC_ALPHA` 混合（与 macOS Metal 色彩管线 1:1 对齐；straight-alpha 表面逐采样点解码并预乘后再过滤）。
   - HLSL 复刻 4 条极简 PSO（`UberQuadPSO` 含内扣外影与 `blur==0` smoothstep、`GlyphPSO` R8/BGRA8 双图集、`IconPSO`、`SurfacePSO`），NDC Y 翻转留在顶点着色器内。
   - 生产者表面沿用三槽强租约规则（排除 `published`、`leased` 与 GPU 在途，经 D3D11 `D3D11_QUERY_EVENT` 完成后回收，无空槽返回 `Retry`）。Live sizing 期间允许系统拉伸最后 `Accepted` 帧，退出 sizing 后释放旧 RTV/缓冲引用、重建并全量提交。支持 `DXGI_ERROR_DEVICE_REMOVED/RESET` 域资源重建且禁止旧句柄取新槽。
   - *(D3D12 门控条件：仅当同机实体 GPU 基准证明 D3D11 在 `W2` 提交线程持续超刷新预算且采样归因驱动提交、且 D3D12 原型以相同画质与内存披露把 p95 拉回预算时，才开启 D3D12 评估。)*
5. **DirectWrite 整段排版与 TSF 组字不断连**：
   - 同一 `IDWriteTextLayout`（逻辑 DIP，原生 UTF-16）产出行度量、glyph run、cluster、UTF-16 caret 与反向命中（覆盖 RTL、连字、代理对、Emoji 回退）。灰度覆盖入 R8；彩色字形按 `DWRITE_GLYPH_IMAGE_FORMATS` 栅格化入 BGRA8，**严禁在透明/半透明背景上使用 ClearType RGB 覆盖**。
   - TSF 每编辑上下文维护 UTF-16 文本、选区、`marked_range` 与 `edit_seq` 镜像；`ITextStoreACP::RequestLock` 锁内更新镜像并记录事务，遵循锁协议延后通知，外层批量交付；焦点代际阻断迟到旧提交进入新文档；更新候选窗几何不重建 TSF context。IMM32 仅作显式互斥后备，同一 composition 的 `WM_IME_COMPOSITION(GCS_RESULTSTR)`、`WM_CHAR` 与 TSF commit 严格单所有权。
6. **UI Automation 桥接 `NBAX v1`**：
   - `WM_GETOBJECT` 暴露 `IRawElementProviderFragmentRoot`；读取端持有不可变 `NBAX v1` 树与值仓库，Wrapper 绑定 `(window_gen, packed_id)`，过期返回 `UIA_E_ELEMENTNOTAVAILABLE`。
   - `Invoke` / `SetFocus` / `SetValue` 按已发布能力入账并在消费时复核代际与语义；通知在快照原子替换后、锁外发送；首查懒激活，干净 `Accepted` 帧直接物化首份快照。首波仅承诺经验证的 pattern（不伪造完整 `TextPattern` 几何范围），并用真实 Narrator 验收可读与可操作边界。
7. **PR CI 与发布前实体双门禁（已拍板采纳最小第二 HWND 验焦项）**：
   - **PR CI（`windows-host` on `windows-latest`）**：WARP 离屏像素与透明边/三槽饥饿回归、DirectWrite cluster/命中、无头双逻辑窗账本与焦点屏障测试、**`Retry` 几何反证测试**（断言 TSF/UIA 仍读到旧 `Accepted` 几何）、核心 `--script` 双跑确定性等价、10s 空闲 0 ticks/0 submits 与设备丢失重建。
   - **发布前实体机验收（不阻塞 PR CI，但为 W1 发布硬门禁）**：在双屏混合 DPI（如 100% + 150%）实体 GPU 机器上，使用**最小第二 HWND 测试夹具**（不作为产品对外发布）验证真实 `K1 → 跨窗切焦 → K2`、微软拼音连续改词/翻页/组字期滚动与焦距切换、Narrator 朗读与动作、DXGI 呈现统计及同机 Electron 口径报告（`W0`/`W2`/`W5`）。WARP 耗时严禁冒充性能结论。

### 3.2 P4.2 — Apple 纯 ObjC 共享层抽离（`platform/apple/native/`）

1. **精确拆分清单（从 `platform/macos/native/` 11,509 行中抽离 ~5,250 行零 AppKit 代码）**：
   - `nb_apple_context.m`（源自 `nb_host_macos.m` + POSIX/Darwin 时钟函数）：资源域、上传环、能力缓存，仅留 2 个平台清理/表面变化钩子。
   - `nb_apple_metal.m`（源自 `nb_metal_renderer.m` 2,639 行）：将 `nb_host_offscreen_save_png` 的 `NSBitmapImageRep` 替换为 macOS/iOS 通用的 `ImageIO`（`CGImageDestinationCreateWithURL` + `kCGColorSpaceSRGB`）；新增 **原子级 + 无锁在途 CB 追踪的后台 GPU 提交闸门**（先原子阻断新提交返回 `NB_SUBMIT_RETRY`，再无锁追踪在途 CB 完成，杜绝主线程持锁死锁与 iOS 后台 `MTLCommandBufferErrorNotPermitted` 崩溃）。
   - `nb_apple_text_atlas.m`（源自 `nb_text_atlas.m` 1,456 行）：保留 95% CoreText + CoreGraphics + Metal 双图集代码，抽离 2 个薄 SF Symbol 钩子（`nb_apple_measure_sf_symbol`、`nb_apple_rasterize_sf_symbol_rgba`）由 macOS/iOS 各自实现约 45 行。
   - `nb_apple_dispatch.m`（源自 `nb_window_macos.m` 纯 Foundation 部分约 750 行）：二进制事件环编码、24B 调度账本、`NbImeSpillPayload` 与 64 位焦点屏障。
   - `nb_apple_ax_store.m`（源自 `nb_ax_macos.inc.m` 上半部约 550 行）：NBAX v1 校验器、不可变分块值仓库与 30s 滞回状态机。
2. **双门禁锁定零回退**：
   - `macos-host` 切换链接 `libnb_apple_shared_macos.a` + 薄 `libnb_host_macos.a`，现有 27+13 条 ObjC 测试、34 条 `MTL_DEBUG_LAYER=1` 测试、13 条 `--script` 与 M5 Max `W0–W7` 零退化。
   - 新增 CI 门禁：`platform/apple/native/` 零 `#import <AppKit/AppKit.h>` grep 检查 + `xcrun -sdk iphonesimulator clang -fobjc-arc -Wall -Wextra -Werror` 交叉编译 `libnb_apple_shared_iossim.a` 并跑离屏 smoke。

---

## 4. Wave 2 / Wave 3 · 双门控候选（生产 Web 宿主与 iOS/iPadOS）及 Android Spike（P4.3–P4.5）

> **动态排波规则**：生产 Web 与 iOS/iPadOS 均为 **双门控候选**，不预先写死谁排 Wave 2、谁排 Wave 3；在 W0/W1 完成后，**哪个平台率先集齐各自准入证据与维护归属，哪个优先进入 Wave 2**。

### 4.1 候选 A（P4.3）— 生产 Web 宿主（`platform/web/` + `apps/web_workbench/`）

Canvas2D 宿主已合入 `main`，`web-workbench` 已在 Linux Chrome + Node 24 上通过。Playwright WebKit 和 Chromium 的桌面输入回退检查已在本机与 `macos-host` 通过。前台人工验收仍待完成，见 §6。

- W0 在 Chromium 上验证了 Wasm-GC UTF-16 批量桥与字体/几何同代夹具。`web-workbench` 对 E2E 服务提供的 Wasm、生产 JS 和入口 HTML 统一计量，当时上限为 `600,000 B` 原始体积和 `225,000 B` gzip。当前预算见 [Web 体积表](../README.mbt.md#web-size-budgets)。后续新增部署资产应纳入总预算。`examples/web_preview.wasm` 继续由 `bench/run_bench.py --mode ci` 检查，本轮实测 `96,602 B / 484 funcs / 0 imports`。[构建脚本](../scripts/build_web_workbench.py) · [批量桥契约](../platform/web/WEB_ABI.md)
- **渲染**：**Canvas2D 双图集先行**（`OffscreenCanvas` R8/BGRA8 页、`NBEX` kind 1 用 `Path2D` 圆角近似并备案锯齿差异、kind 2 复用 R8 图集、kind 3 `SurfaceQuad` 降级为 `surface_id+gen+rev` 外部 canvas 查表且绝不伪造三槽强租约）。**WebGPU 严格按条件触发**：仅当工作台实测 Canvas2D 在 Chromium 上帧耗时超 120Hz 预算一半（`> 4.16 ms`）或高 DPI 下 `drawImage` 成为瓶颈时，才移植三条 WGSL 管线并保留 Canvas2D 作永久回退。
- **文本（统一同步 `TextLayoutPort` 合同）**：废除任何异步原地替换 `shape_id` 方案。冷载期仅允许使用已就绪系统回退字体完成同步排版（确定性桩永不发布可编辑几何）；收到 `FontFaceSet.loading` 后等待本批 `fonts.ready`，对新加载成功的字体去重并触发单次 `font_epoch` bump 走标准 `NeedReshape` 产生新 `shape_id`，并在首个 `Accepted` 原子切换几何/命中/ARIA/IME bounds；若当前处于活跃组字期，则推迟 `font_epoch` 生效至 `UnmarkText` 后的首个非重入 `step()`。
- **输入、IME、剪贴板与无障碍**：
  - `EditContext`（Chromium）+ 单个隐藏零尺寸 `<textarea>`（Safari/Firefox/移动浏览器）双路统一写入二进制事件环，全部映射至既有 `KeyInterp` 5 变体（`textformatupdate` 子句样式有损折叠为 0/1 写入规格）；组字期滚动严守 `discard_ime = 0`。
  - `NB_SHELLCAP_SYNC_CLIPBOARD = 0`：粘贴经异步 Clipboard API 采集后以事件账本 `InsertText`/`SpillRef` 注入，绝不阻塞主线程。
  - `NB_SHELLCAP_RELIABLE_AX_DETECTION = 0`：首个 `Accepted` 帧后常驻画布同级轻量 ARIA DOM 镜像（不依赖不可靠的读屏探测），镜像事件只入队不直改状态，杜绝与画布双份 Tab 序。
- **硬退出门禁**：Playwright 固定版本双浏览器 CI（Chromium + Safari/WebKit fallback）验证挂载、DPR/resize、键盘焦点、滚动停表、CDP 组合事件与 ARIA 角色；前台真实浏览器人工验中文 IME 与至少一种读屏；`web_preview` 门禁 0 变动。

### 4.2 候选 B（P4.4）— iOS / iPadOS 单窗编辑宿主（`platform/ios/`）

- **准入门禁（三证缺一不可）**：(1) 基于纯 C 标量 UTF + `env.c` `SecRandomCopyBytes` 适配，跑通 **device + simulator 双 slice** 最小 UIKit Xcode App 真实链接（同时登记 `moon` 固定版本与本地补丁淘汰责任人，待上游官方 iOS slice 发布后移除）；(2) 在选定 CI runner 上验证 Simulator 稳定启动（并明确 `MTLCreateSystemDefaultDevice()` 在虚拟化环境是否可用）；(3) 真机前置探针验证 `UITextInput` 滚动期中文组字不断连与 `CADisplayLink` 120Hz 生效。
- **薄 UIKit 壳层（约 1,800–2,400 行，复用 `platform/apple/native/` ~5,250 行）**：
  - `UIWindowScene` + `CAMetalLayer`-backed `UIView` + `CADisplayLink`（计划接入 `step_window`，静止 0 提交，iPhone Pro `Info.plist` 声明 `CADisableMinimumFrameDurationOnPhone = YES`，发布包支持预编译 `.metallib`）。
  - 自绘 `UIView` 直接实现 `UITextInput`（严禁偷懒套隐藏 `UITextField`），以宿主 UTF-16 镜像 + `edit_seq` 双通道围栏服务同步 `textInRange:`/`tokenizer` 查询，软键盘回调走既有 `key_code_synthetic_ime = 0xFFFFFFFFU` + `key_flag_synthetic_ime_only = 2U`。
  - 触屏滚动由宿主识别 touch-slop + 原生衰减参数，越阈值发 `Pointer(Cancel)` + 标准 `Scroll(precise=true)`；抬手/取消同组补发 `Move(-1,-1)` 零粘滞 hover；安全区/软键盘/前后台/内存压力经 `HostCommand`（带 `metrics_gen`）下发，`MemoryPressure` 主动驱逐未 pin 图集页。
  - `UIAccessibilityContainer` 直接读取 `nb_apple_ax_store.m` 的 72B `NBAX v1` 快照，VoiceOver 动作走既有零重入账本。
- **硬退出门禁**：真机验证 10s 静默 0 提交、后台切回 + 并发 `SurfacePort` 写入 100 次零 `MTLCommandBufferErrorNotPermitted` 崩溃、可滚动多行中文拼音不断连且 0 粘滞 hover、`MemoryPressure` 图集页回收、VoiceOver 聚焦与动作；CI 跑通双 slice 编译与离屏/模拟器回归。

### 4.3 P4.5 — Android Phase 4 有界 Spike（生产交付明确延后 Phase 5）

Android 分成两个独立 APK，使用 NDK 和 Android SDK 命令行工具直接构建。两者都覆盖 `arm64-v8a` 与 `x86_64`。CI 从 [runtime_patch.json](../platform/android_spike/runtime_patch.json) 读取 NDK 版本，窗口探针还校验 MoonBit 版本与运行时源文件哈希。

- [窗口与渲染](probes/p45-android-vulkan-spike-report.md) 使用 API 28、`Activity`、`SurfaceView` 和 Vulkan 1.1。已验证离屏参考像素、交换链呈现、旋转和前后台恢复。窗口路径绘制矩形与裁剪，跳过 `DrawShape`。
- [文本](probes/p45-android-text-route-report.md) 使用 API 26，优先验证 `StaticLayout`、Canvas 与批量 JNI。Android 14 模拟器已测编辑重排、命中和像素搬运。HarfBuzz/FreeType 方案只评估了字体访问和格式限制，仍缺两套完整实现的真机对照。
- Phase 5 准入仍需实体 GPU 和输入、无障碍证据。当前两套探针还没有把文字图集上传与窗口呈现接通。

---

## 5. 分波排期总表、硬退出门禁与止损规则

| 波次 | 范围 | 必达硬退出门禁 | 独立止损 / 顺延规则 |
|---|---|---|---|
| **Wave 0 (P4.0)** | 纯包去 macOS 化 + 三层头 + 版本握手 + `step_window` + `workbench_app` + 5 天三线探针 | `web_preview.wasm` **逐字节不变（97,412 B / 484 / 0）**；macOS 13/13 `--script` 逐字节一致；`core-semantic-purity` & `wire-abi-parity` 绿灯；`workbench_app` 四目标可编；Windows `windows-latest` 两次复跑 WARP 样张 | Web/iOS 探针超期未达标自动顺延、不阻塞 W1；Windows 若 MSVC 失败先验 `clang-cl`，仍阻断则停在探针重排 |
| **Wave 1 (P4.1–P4.2)** | **Windows x64 单窗旗舰工作台** + **Apple `platform/apple/native/` 共享抽离** | CI 已通过 `windows-host` 和 Apple 共享层检查。发布前待验收双屏混合 DPI、最小第二 HWND 焦点切换、微软拼音、Narrator、DXGI 呈现及同机 Electron 对照 | W1 严守单窗（`multiWindow=false`），物理双工作台延后 W1.5 |
| **Wave 2/3 · A (P4.3)** | **生产 Web 宿主**（`platform/web/` + `apps/web_workbench/`） | CI 已通过 Chromium E2E、独立冷下载门禁与 `web_preview` 检查。固定版本双浏览器桌面测试已通过 CI。待验正式版 Safari、前台真实 CJK IME（`discard_ime=0`）与读屏签字 | 双浏览器 CI 与人工验收完成前维持实验状态 |
| **Wave 2/3 · B (P4.4)** | **iOS / iPadOS 单窗宿主**（`platform/ios/`） | 双 slice Xcode App + 固定 runner Simulator + 真机（10s 0 提交、后台切回 100 次并发 Surface 0 崩、滚动拼音不断连、0 粘滞 hover、`MemoryPressure` 回收、VoiceOver） | 三项准入证据缺一不可；明确 `env.c` 补丁版本锁与上游淘汰归属 |
| **Spike (P4.5)** | **Android 窗口与文本探针** | 已有双 ABI 构建、离屏与窗口模拟器结果和系统文本路线实测。实体机对照仍缺 | 仅手动触发构建。真机证据与维护归属明确后再决定生产立项 |

---

## 6. 实测结果与待验证项

### 6.1 已在本机 / GitHub CI 实测确认的事实

1. **P4.0a / P4.0b（Wave 0 底座，commit `842f469`，Run `48800079742` 全绿）**：
   - 纯包隐性 macOS 耦合已清除：NB 虚拟键表 v1（`@engine.vk_*`）落地、`element/` 改按宿主 `primary_mod` 解析编辑快捷键、`CursorKind` 合并为单源、`DispatchBatch` 与非阻塞 `step_window` 下沉 `element/`、共享业务拆入四目标纯包 `apps/workbench_app/`。
   - 三层头 `platform/common/nb_wire.h` / `nb_host_core.h` / `platform/macos/native/nb_host_macos.h` 落地；`scripts/check_core_semantic_purity.py` 与 `scripts/check_wire_abi_parity.py`（Ubuntu clang / macOS clang / Windows MSVC `cl.exe` 三平台 `9 _Static_assert + 15 offsetof + 48 constants`）持续绿灯。
   - `examples/web_preview.wasm` 保持精确 **`97,412 B / 484 defined funcs / 0 imports`**（SHA-256 与基线 `186297b` 逐字节一致），13/13 `--script` 门禁逐字节一致。
2. **P4.2 Apple 共享层抽离（commit `4945867`，Run `48810295799` / `48821558750` 全绿）**：
   - `platform/apple/native/`（`nb_apple_context.m` / `nb_apple_metal.m` / `nb_apple_text_atlas.m` / `nb_host_apple.h` / `nb_apple_internal.h`）实现零 AppKit 抽离，`nb_host_offscreen_save_png` 切至 `ImageIO`，新增基于独立 `NbGpuSubmitGate` 的无锁后台 GPU 提交闸门（`seq_cst` 先增后检，completion handler 不持有 `NbAppContext`）。
   - `scripts/check_apple_shared_purity.py --build-iossim` 持续通过（7 文件 0 AppKit，`arm64-apple-ios17.0-simulator -fobjc-arc -Werror` 0 告警）；`scripts/build_macos_host.sh --run-tests` 82/27/13 项 ObjC 回归、34/34 `MTL_DEBUG_LAYER=1` 测试与可重现 `.app` 打包全绿。（`nb_apple_ax_store.m` 顺延至 iOS 无障碍切片。）
3. **P-WIN-1 & P-WIN-2（已实证 Go，commit `526a1a5` + `4945867`，GitHub `windows-latest` Run `48810295799` / Job `150071575588` & Run `48821558750` / Job `150111489040`）**：
   - 确认 `windows-latest` 实跑工具链为 **`MSVC 14.52.37025 (x64 cl.exe)` + `Windows SDK 10.0.26100.0` + `moon 0.1.20261207`**；`cl.exe /W4 /WX /std:c++17 /MT` 静态 `.lib` 与 MoonBit native COFF 产物直接混链通过，高位 `u64=fedcba9876543210` 往返通过。
   - `94f6598` 的三系统 Debug 与 Release 测试结果一致。每次 wasm、wasm-gc、js 各通过 156 项。native 通过 153 项，另有 [3 项 panic 测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/element_test.mbt) 标记为 `unsupported`，覆盖已封存节点的修改和自引用。
   - 无 `HWND` D3D11 Feature Level `11_0` WARP 离屏渲染 `NBFP v1` 样张（`160×120`）9 处参考像素 **0 LSB 偏差**，两轮独立构建运行 76,800 B RGBA 逐字节一致（`fnv1a64=5d0653d7dec553f4`）。
4. **P-WEB-1 & P-WEB-2 Chromium 部分（已实证 Go，commit `c96d39e` + `801c14d`，本机 M5 Max + GitHub `ubuntu-latest` Run `48821558544` / Job `150111487232`，详见 `docs/probes/p40c-web-probe-report.md`）**：
   - 真实 `workbench_app` 100k `VirtualList` 1,000 帧对比拍板 **甲案 `wasm-gc` UTF-16 批量桥（`use-js-builtin-string`）**：1 次跨界/帧、`444,500 B / 160,701 B gzip`（比乙案 `--target wasm` 线性视图省 **82,977 B gzip** 且无 `memory.grow` 视图脱离风险；乙案实测发生 2 次脱离）、0 JS 宿主导入，每帧取包 p95 本机 `16.7–18.6 µs`、`ubuntu-latest` `44.95 µs`。
   - 无头 Chrome（本机 `158.0.8127.109` / `ubuntu-latest` `158.0.8127.88`）实跑通过 `WEB_PROBE_PASS`：同步回退首帧、`FontFaceSet.loadingdone` 单次 `font_epoch` + `Retry` 隔离 + 旧 `shape_id` 不可变、`Accepted` 原子切换几何/命中/ARIA/IME bounds、活跃 CDP `MarkedText` 期延迟切换（`discard_ime = 0`）、Chrome AX 树暴露 `textbox` 及 `EditContext`/隐藏 `<textarea>` 双路径真实事件序采样。
5. **P-IOS-1 工具链与 Simulator 部分（准入证据 (1)(2) 已实证 Go，commit `04f2cf8` + `9f23a64` + `801c14d`，本机 Xcode 27.2 + GitHub `macos-latest` Run `48821558544` / Job `150111487942`，详见 `docs/probes/p40c-ios-probe-report.md`）**：
   - 真实 `workbench_app`（`engine`+`element`+`base`+`workbench_app`）生成 C + `MOONBIT_ALLOCATOR_SYSTEM` + 纯 C 标量 `utf.c` + SHA-256 锁定隔离修补的 `env.c`（4 处替换，`getentropy` → `SecRandomCopyBytes`，不动 `~/.moon/`）+ `platform/apple/native/` 成功构建双 slice 静态库、`.xcframework` 与最小 UIKit `.app`：11/11 对象分别标 `IOS` / `IOSSIMULATOR`（0 `MACOS`），`strip -x` 后可执行体 **`890 KB`（device）/ `881 KB`（simulator）**，`otool -L` 零 AppKit。
   - GitHub `macos-latest`（Xcode 26.6 / `iPhone 17 Pro / iOS 26.5` Simulator）实跑 `--run-sim --require-sim` 通过：`MTLCreateSystemDefaultDevice()` 返回 `Apple_iOS_simulator_GPU`（`metal_available=1`），`--selftest` 跑通 CoreText、两帧 `Accepted`（`2388×1668` 离屏渲染 `ink=454243`、`rgba_fnv=9af9d1354663d526`）、SF Symbol 正立光栅化与后台 GPU 闸门，UIKit App `simctl launch` 8 秒存活校验通过。
6. **P-AND-1（P4.5 Android 有界 Spike，模拟器实证 Go — 详见 `docs/probes/p45-android-vulkan-spike-report.md` 与 `docs/probes/p45-android-text-route-report.md`）**：
   - **最低 API 与零补丁实证**：NDK `27.2.12479018` 在 **API 28** 下原样零补丁、0 告警编译 MoonBit 生成 C + 全部 4 个 runtime 源文件（`runtime.c`/`utf.c`/`backtrace.c`/`env.c`，SHA-256 锁定）；API 26 因 `getentropy` 缺失编译失败。双 ABI `.so` 满足 16 KB 页对齐（`LOAD align 0x4000`）、0 `libc++_shared`、仅 7 导出符号；含真实 `workbench_app` + 薄 Vulkan 1.1（`glslc` SPIR-V）的双 ABI Debug APK 仅 **`893 KB`**（单 ABI 约 445 KB）。
   - **薄 Vulkan 1.1 离屏实跑（`aosp-sandbox-34` Android 14 `arm64-v8a` / SwiftShader Vulkan 1.3）**：`160×120` 样张 9 处参考像素与 Windows WARP / macOS Metal **全部 0 LSB 偏差**（CLI/APK 一致 `fnv1a64=64ad9c79742a5217`），`moonbit_init` `0.007–0.010 ms`，真实 `WorkbenchApp`（100k 行 `2160×1440`）两帧跑通，`SpikeActivity`（`Activity`+`SurfaceView`+`Choreographer`+`InputConnection`）30 帧与自测后存活通过。
   - **文本选型（优先验证路线 A + 批量 JNI，路线 B 暂缓）**。实跑确认 Android 14 主 `/system/fonts/NotoColorEmoji.ttf`（2.77 MB）为 **COLRv1**（纯 FreeType 无法独立绘制）且 NDK `ASystemFontIterator`/`AFontMatcher` 需 API 29+；路线 A（`StaticLayout` + `Canvas` + 复用 `DirectByteBuffer` 批量度量 + `AndroidBitmap_lockPixels` 零拷贝 R8/BGRA8）在 100 段落首次 shape p50 `256 µs` / p95 `608 µs`，1,200 次交互编辑重排 **0 次 ART GC**、p95 均 `< 0.66 ms`，356/356 caret 精确命中、0 代理对撕裂，独立 JNI 桥仅 2.4 KB 压缩体积。
7. **P4.1 Windows x64 单窗工作台（`85270f6`）**
   - `windows-latest` 上以 MSVC 14.52.37025、Windows SDK 10.0.26100.0 和 `/W4 /WX` 通过原生宿主与 C++ 测试构建。D3D11/DirectWrite 和 Win32/TSF/UIA 两套无头测试通过，覆盖 WARP 9 点像素、透明边、三槽表面饥饿、设备丢失重建、DirectWrite cluster/命中、双逻辑窗焦点屏障、负屏幕坐标与 150% DPI 下 `Retry` 保留旧 `Accepted` 几何，以及空闲 0 tick。
   - `workbench_win.exe --ci-smoke` 在 WARP 离屏提交 2 帧，`Ctrl+C` 复制 `NativeBit`，`Win+C` 无复制动作。14 条 `--script` 全部通过，`builtin` 双跑逐字节一致（155 B）。[GitHub Actions 48846489660（6/6）](https://github.com/z23cc/nativebit/actions/runs/48846489660/job/150200197568)
8. **P4.3 Web 工作台（`c5ec2fd`）**
   - 本机 macOS 和 GitHub `ubuntu-latest` 的无头 Chrome E2E 均通过。覆盖 `EditContext` 与强制 `textarea` 回退、DPR/resize、macOS `Cmd+K` 与 Linux `Ctrl+K`、100k 行滚动、空闲 0 提交、模拟组字期滚动 `discard_ime=0`、`font_epoch` 延迟切换、Chrome AX 树与外部 Canvas `SurfaceQuad`。[GitHub Actions 48855816068（7/7）](https://github.com/z23cc/nativebit/actions/runs/48855816068/job/150233164788)
   - 冷下载门禁实测 `web_workbench.wasm` 为 **470,494 B 原始体积 / 169,646 B gzip**。Wasm 加门禁统计的 `.mjs`（含 JS 单测模块）共 **543,905 B / 193,093 B gzip**，低于双上限。独立的 `web_preview.wasm` 保持 **97,412 B / 484 个定义函数 / 0 imports**。
   - 无头 Chrome 中，Canvas2D 提交函数计时 p95 为 **4.50 ms**（macOS 集成时）、**5.30 ms**（macOS 文档更新时复测）和 **31.90 ms**（Linux CI 软件渲染）。两次 macOS 样本均超过 §4.1 的 **4.16 ms** WebGPU 评估阈值。当前交付使用 Canvas2D。
9. **P4.1 / P4.3 集成后回归**
   - `f5aa0fb` 的 Linux CI 在等待 Chrome 调试端口 12 秒后超时，同一提交重跑通过。重跑时首次页面请求距上一项测试结束约 11.2 秒。[首次运行及重跑记录](https://github.com/z23cc/nativebit/actions/runs/48908872277)
   - 本机人为延迟 Chrome 启动 13 秒，旧脚本复现超时。工作台和探针共用启动逻辑后，Chrome 在两次测试中分别用 13.6 秒和 14.2 秒就绪，工作台 E2E 通过。启动等待上限为 45 秒，工作台页面断言仍为 12 秒。
   - 本机 Chrome 复现了编辑器发起异步粘贴、同帧点击搜索框后文字误入搜索框。粘贴和组字事件现在携带入队时的会话号。`EditContext` 和 `textarea` 两条路径均通过跨焦点丢弃、当前输入框只写一次的回归。共享工作台的快捷键及提示按 `primary_mod` 生成，Ctrl 与 Meta 两组断言通过四目标测试。
   - 本机复测的 Wasm 为 **468,130 B / 168,788 B gzip**。按当前部署清单加上生产 JS 和 HTML，共 **529,644 B / 188,540 B gzip**。Playwright 仅用于测试。第 8 项的历史合计包含单测模块，漏计了入口 HTML，不能直接用两次总量之差衡量代码体积变化。

10. **P4.3 双浏览器输入回退**
    - Playwright `1.62.0` 的 WebKit `26.5` 默认路径和 Chromium `151.0.7922.34` 强制 `textarea` 路径在本机连续三轮通过。覆盖生产 Wasm-GC 加载、DPR 2 缩放及画布像素、10 万行列表的 ARIA 角色、输入焦点、命令面板开关、跨焦点异步粘贴和空闲 350 ms 内零 rAF、零提交。[测试用例](../bench/web/verify.mjs)
    - WebKit 实测字体已加载且 `fonts.ready` 已解决，仍未收到 `loadingdone`。宿主改为监听 `loading` 后等待 `ready`，每批新字体仅通知一次。两个引擎中，合成组字事件期间加载字体并滚动，`discard_ime=0`，会话保持，结束后“你好”只插入一次，`font_epoch` 恰好增加 1。独立的 Chrome CDP 用例继续验证 `EditContext` 和 `textarea`。
11. **P4.1 与 P4.4 人工验收工具**
    - [第二窗口](../platform/windows/native/tests/focus_probe.cpp) 由测试脚本单独构建。它使用系统编辑控件，激活、失活或 DPI 变化时打印两个窗口的 DPI，按进程号识别工作台。产品仍然单窗。本机通过 Zig 的 Windows x64 交叉编译与 PE 链接、Windows MoonBit 包类型检查。[Windows CI](https://github.com/z23cc/nativebit/actions/runs/48935140916/job/150506547938) 在 `5bd4c40` 通过了含验焦夹具的 MSVC 构建，桌面交互待验证。
    - [iOS 探针](../platform/ios_probe/nb_ios_probe_app.m) 新增可见的 UIKit 编辑器，在拖动和减速期间采样组字状态与 `CADisplayLink.timestamp`。Xcode 27.2 双 slice 各 11/11 对象平台正确，设备和模拟器可执行文件剥离后分别为 892,200 B、882,792 B。Mac Catalyst 共享链路通过有 Metal 和强制无 Metal 两条自测。自测不操作新增界面。

12. **P4.3 触屏编辑、无障碍与渲染**
    - `5bd4c40` 的 [macos-host](https://github.com/z23cc/nativebit/actions/runs/48935140916/job/150506547983) 已通过第 10 项桌面回退检查。以下新增用例在本机及 [`d166935` 的 macos-host](https://github.com/z23cc/nativebit/actions/runs/48951411567/job/150559295395) 通过，沿用 `--cross-browser` 入口。
    - 390 × 664 pt 视口原先把编辑器放在 x=315 pt，中心超出屏幕。共享工作台在宽度小于 640 pt 时将编辑区置于列表上方，工具栏保留菜单、命令面板和主题，流状态卡在窄窗或正文不足 390 pt 高时隐藏。复测编辑器 x=23 pt、宽 344 pt。双栏下显式设置右栏宽度，修复了 640 pt 宽时编辑器超出视口约 23 pt 的问题。
    - 原先触摸列表的首帧就把编辑会话从 1 切到 2，下一帧触发滚动取消时组字已丢失。现在编辑期间暂存触点，确认为点按才派发按下和抬起。WebKit 26.5、Chromium 151 的手机模拟均通过列表与编辑器滑动、横竖屏切换、组字会话保持、隐藏输入框锚点随滚动移动、单次提交和点按切焦。[测试](../bench/web/verify.mjs) 使用合成组字和滑动事件。Chrome AX 树能按名称识别搜索框和多行编辑器，双浏览器的 ARIA 按钮动作实际切换了主题。
    - [渲染测试](../bench/web/render.mjs) 经生产 `submit_frame_ext` 提交 NBFP/NBEX。两引擎在 DPR 1 和 2 均通过非对称圆角裁剪、边框、透明中心、硬阴影与模糊阴影、R8 着色、圆角外部画布及图集重放像素检查。文本覆盖中文软换行、空行、组合音标、ZWJ Emoji、独立 RTL 行和行首尾 UTF-16 命中。此检查未覆盖混合双向文本逐字命中或跨平台字形一致性。
    - 本机生产包合计 **530,747 B / 188,882 B gzip**，预览仍为 **97,412 B / 484 函数 / 0 导入**。
13. **Windows 呈现与 iOS 直接渲染探针**
    - Windows 新增 `--present-probe`，默认运行时关闭统计。Zig 0.17.1 已将渲染器编译为 Windows x64 对象。7 组模拟日志覆盖正常递增、空数据、重复、零起点、跨 DPI、查询失败和 WARP。[`d166935` 的 MSVC 构建及 WARP 回归](https://github.com/z23cc/nativebit/actions/runs/48951411567/job/150559295443) 通过。实际 DXGI 数据待采集。
    - iOS 工作台探针改为直接向 `CAMetalDrawable` 提交，离屏读回仅供自测。Xcode 27.2 的两套构建、Mac Catalyst 直接提交及 [Simulator UIKit 路径](https://github.com/z23cc/nativebit/actions/runs/48951411555/job/150559295223) 均通过。[证据与边界](probes/p40c-ios-probe-report.md#6-直接渲染探针与未验证项)

14. **Windows x64 验收包与同机基准**
    - `f6dbbf9` 新增验收包。[主线 Windows CI](https://github.com/z23cc/nativebit/actions/runs/48994692913/job/150697030969) 使用 MSVC 构建并运行了两个 C++ 测试套件、WARP 两帧冒烟和 14 条脚本回放。随后解压 `NativeBit-windows-x64-acceptance.zip`，对包内工作台执行 `--bench-smoke` 并得到 `WIN_BENCH_SMOKE_PASS`。这只检查滚动与编辑进度，不采集硬件计时。
    - [验收说明](windows-acceptance.md) 列出 W0 启动、W2 滚动和 W5 输入的样本要求及计时终点。仅实际 5120 × 2880 像素、200% 缩放的 W5 可标记 5K。NativeBit 的帧调用和 Electron 的 rAF 终点不同，不推导 GPU 耗时或屏幕显示延迟。

15. **Android 窗口呈现与 Phase 5 准入**
    - `94f6598` 让 [Android CI](https://github.com/z23cc/nativebit/blob/main/.github/workflows/android_spike.yml) 从锁文件读取 `ndk_version`，在两次构建前统一设置 `ANDROID_NDK_HOME`。窗口与文本调试 APK 分别为 901,485 B 和 193,070 B。
    - `7890a3a` 对应的本地 [Android 14 与 16 模拟器](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证) 各通过 10 轮旋转、回到桌面、Surface 销毁和恢复。每次按实际像素尺寸生成两帧工作台，确认 `vkQueuePresentKHR` 返回成功或次优状态，并由 `PixelCopy` 取样。当前仅绘制矩形与裁剪，使用 llvmpipe 软件 Vulkan。
    - 运行 `python3 scripts/build_android_spike.py --run-emu --serial <设备序列号> --lifecycle 10`。同一进程和 Activity 内逐次确认窗口代数推进，旋转后取样变化，恢复后同尺寸取样一致。实体 GPU 门禁仍开放。

16. **MoonBit 引擎更新与绘制指令编码**
    - 在 Apple M5 Max、macOS 27.0.1、MoonBit `0.1.20261207` 上，将同一份 [128 行基准](../packages/nativebit/engine/frame_bench_test.mbt) 分别编译到 `d166935` 与 `1fd6a37`。运行 `moon bench --target native --release packages/nativebit/engine/frame_bench_test.mbt` 可复测当前版本。两版交替先后顺序，各运行五轮，取各轮均值的中位数。
    - [场景更新](../packages/nativebit/engine/frame_arena.mbt) 先匹配同序前缀，出现差异后才为后缀建立查找表。[指令编码](../packages/nativebit/engine/packet.mbt) 复用相交后的裁剪边界，矩形批次共用透明度处理。
    - 子节点顺序不变时，场景更新从 24.74 µs 降至 14.88 µs。窗口每次平移一行时，从 25.34 µs 降至 17.85 µs。128 个可见矩形的 NBFP 编码从 9.22 µs 降至 6.79 µs。计时不含视图构造、布局、宿主提交或 GPU 渲染。
    - 对同一组点击、滚动、键盘、窗口尺寸与缩放变化，Web 预览前后 600 帧 NBFP 输出逐字节一致。预览从 97,412 B 降至 96,602 B，仍为 484 个定义函数、零导入。Web 工作台生产资源共 528,944 B，gzip 后 188,264 B。

#### Canvas2D 固定滚动基准

在 Apple M5 Max 上用前台 Chromium `151.0.7922.34` 运行 [scroll.mjs](../bench/web/scroll.mjs)，启动时检查硬件 Canvas2D 和 GPU 合成。固定 1180 × 760 CSS 像素，每个 rAF 向 10 万行列表发送一次 20 px 滚轮事件，预热 30 帧、记录 120 帧，核对每步一次提交且共滚动 3,000 pt。每种 DPR 另开一轮统计 `drawImage` 调用，避免计时开销干扰提交数据。

| DPR | 六轮提交 p95 范围 | rAF 间隔 p95 范围 | 每帧 drawImage 累计耗时 p95 范围 | 每轮采样调用数 |
|---|---:|---:|---:|---:|
| 1 | 0.6–1.3 ms | 8.5–17.5 ms | 0.2–0.4 ms | 9,540 |
| 2 | 0.7–1.2 ms | 8.6–17.5 ms | 0.3–0.4 ms | 9,540 |

**保留 Canvas2D，暂缓 WebGPU 原型。** 两档提交 p95 均低于 §4.1 的 4.16 ms，DPR 2 没有出现显著的 `drawImage` 耗时增长。这里计量的是 JS 端提交调用耗时。rAF 间隔在各轮之间有变化，不能推断 GPU 完成时间或稳定 120 Hz 呈现。无头 Chrome 的混合场景与本组滚动负载分开记录。

#### Web 滚动优化对照

同一份 Wasm 配合优化前后的 JS，按上面的轨迹交替跑三组，每组的两个版本各采样 120 帧。用 `python3 scripts/build_web_workbench.py --bench` 复测当前版本。`stepAvg` 和 `stepP95` 统计宿主 rAF 回调内的同步工作，包含 Wasm、Canvas 提交和 ARIA 更新，不含后续浏览器绘制与 GPU 呈现。表中均值取三轮平均，p95 取三轮 p95 的中位数。

| DPR | 回调均值（优化前 → 后） | 回调 p95 | Canvas 提交 p95 |
|---|---:|---:|---:|
| 1 | 1.919 → 1.714 ms（−10.7%） | 2.9 → 2.9 ms | 1.1 → 1.1 ms |
| 2 | 2.012 → 1.683 ms（−16.4%） | 3.0 → 2.7 ms | 1.1 → 1.1 ms |

- 两档 DPR 每轮的镜像属性变更均由 66,000 降到 7,020，静止编辑器从 840 降到 0。滚轮只读一次画布矩形。示例表面改在首个有效 `SurfaceQuad` 采样前绘制，隐藏时从 120 次降到 0。
- 纯色整数直角矩形跳过路径创建，每轮 `Path2D` 创建从 10,560 降到 6,360。Chromium 和 WebKit 各在普通与离屏 Canvas 对照 1,321 个局部用例，5,284 次 RGBA 读回均一致。分数边缘、描边、圆角和阴影保留原路径。
- Node 24 单独解码 W-P2 探针生成的 1,000 个 NBFP 包，前后结构逐帧一致。固定长度的逐字读取改为预分配数组循环后，交替计时 10 轮的每帧平均耗时中位数从 122.1 µs 降到 17.5 µs。此项仅覆盖解码。
- 生产资源增加 340 B gzip。固定滚动的回调均值下降，Canvas 提交 p95 持平。样本仅来自一台机器。

### 6.2 仍待后续阶段实测的未验证项（未验证前不得宣称完成）

- **P-WIN-W1（Wave 1 发布前实体机门禁）**：双屏混合 DPI 实体 GPU + 最小第二 `HWND` 夹具验证真实 `K1 → 跨窗切焦 → K2`、微软拼音连续改词/组字期滚动、Narrator 朗读与动作、DXGI 呈现统计及同机 Electron 对照。
- **P4.3 剩余项（Web 硬退出门禁）**：正式版 Safari、桌面与移动端真实中文输入法的候选框定位和至少一种真实读屏交互。需人工检查多行字形、圆角和阴影的视觉质量。
- **P-IOS-1 剩余项（准入证据 (3) · 真机门禁）**：签名真机安装、`UITextInput` 滚动期中文拼音不断连与 120Hz `CADisplayLink` 实测；新版直接渲染探针已通过 Simulator，设备路径仍需验证。生产宿主逐帧调度与系统 malloc vs mimalloc 性能评估仍未完成。
- **P-AND-1 剩余项（Phase 5 真机立项门禁）**：实体 Adreno/Mali GPU 帧耗时与 `VkSwapchainKHR` 旋转/后台重建、真实软键盘中文 `InputConnection` 组字与 TalkBack 无障碍，以及路线 A 生产级保守墨迹边界与 Vulkan 图集上传闭环。

### 6.3 下一轮验证顺序

1. **Web 发布验收**。运行 `python3 scripts/build_web_workbench.py --serve`，用正式版 Safari 打开输出的本机地址。点按多行编辑器中部，输入拼音，保留候选窗，依次滚动列表和编辑器。核对候选窗跟随光标、未断连、选词只提交一次。用 VoiceOver 定位“多行中文 IME 编辑器”并激活“主题”，确认朗读和颜色变化。移动端用部署到测试设备可访问位置的同版资源复测。若目标机型固定负载超过 §4.1 阈值，再评估 WebGPU。
2. **Windows 双屏**。使用[验收包](windows-acceptance.md)中的脚本，或在源码目录的 x64 VS 开发者终端运行 `python scripts/build_windows_host.py --focus-probe`。在 100% 与 150% 屏幕间拖动工作台，切焦后核对 `workbench_dpi` 和 `edit_dpi`（96 / 144，其中 0 表示未找到窗口）。工作台输入 K1，切换至独立编辑框输入 K2，再切回，核对两处内容无串写。用微软拼音重复并检查候选框、翻页、组字期间滚动。需人工记录结果，关闭两个窗口即可结束。另测 Narrator 和[同机 W0/W1/W2/W5](windows-acceptance.md#同机基准)。
   - **单屏呈现**。另在单屏环境运行 `python scripts/build_windows_host.py --present-probe`，连续滚动、打字后关窗。检查 `_build/windows/dxgi-*.log` 中每帧的 HRESULT、最近提交编号、呈现计数、刷新计数与 QPC。脚本拒绝 WARP，只有设备代数和窗口指标代数均稳定、查询成功且正计数继续增长才记录为有效进展。日志用于确认采集链路，不能据此推算单帧延迟。[微软文档](https://learn.microsoft.com/en-us/windows/win32/api/dxgi/nf-dxgi-idxgiswapchain-getframestatistics) 指出多显示器场景统计可能不可靠，因此与双屏验焦分开。
3. **iOS 真机准入**。构建脚本生成的设备包仅有临时签名，需使用匹配的开发签名和描述文件安装。在支持 120 Hz 的设备进入 `IME / Hz`，点首行输入拼音，保留候选窗并向上快速滑动。对照候选窗和最终选词，导出 `Documents/ios_admission/` 下的 JSONL，按[设备准入步骤](probes/p40c-ios-probe-report.md)用 `python3 scripts/check_ios_admission.py <session.jsonl>` 复算连续三次滚动的组字状态、距离与回调间隔。`absent at start`、无位移或无有效间隔的样本不能作为通过证据。该页面只建立系统 `UITextView` 基线，后续自绘 `UIView<UITextInput>` 仍需独立复测。
4. **Android 实体 GPU**。按[窗口探针步骤](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证)在 Adreno 和 Mali 设备各用 `--lifecycle 10 --require-physical-gpu` 运行 10 轮。每台设备单独保存 `_build/android_spike/emu_summary.json`、系统版本和 GPU 型号。核对旋转及前后台的采样和会话。核对 Vulkan 时间戳与帧耗时，接入[文字图集](probes/p45-android-text-route-report.md)后再验收中文输入与 TalkBack。
