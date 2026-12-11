# NativeBit 架构总览与分阶段路线图（v3 红队终审版）

NativeBit 是面向 MoonBit 的高性能、轻量级原生自绘 UI 框架，目标是以自绘界面替代 Electron，并在综合体验上**融合 OpenCode Rune 与 Native Shell（NSH）的优点、在关键维度超越 NSH**：以 Rune 的纯函数 GPU 自绘内核、闭式解析弹簧与 Agent-First 无头运行时突破 NSH 的原生控件渲染天花板；同时吸收 NSH 的多窗口 OS 原生外壳与无样式组件分离思想，结合 MoonBit 极速编译、数百 KB 级体量与 `native` + `wasm-gc` 同构双目标（无需 QuickJS/TSX 双语割裂或 wgpu/Skia 重依赖），聚焦 IDE、AI 工作台、终端与高密度桌面开发工具。

> 本文档已合入两轮 5 模型联合对抗评审（Claude Opus / Claude Fable / GPT 6.2 Astra / Muse Full / Grok 4.7 Fast / Gemini 4 Neon）与 Phase 0 本地实测的全部终审收敛结论，并已清除全部已证伪的内部矛盾与过早预埋。

---

## 1. 核心设计原则（经全局校准与红队终审）

1. **上层纯函数声明**：采用 OpenCode Rune 风格的纯函数接口 `fn view(state) -> Element[Msg]`（`Theme` 作为普通纯值数据置于 `state` 中，系统级非节点事件经 `App.on_host : (HostSignal) -> Msg?` 进入 `update`），不引入 Entity/Notify 式重型状态模型与隐式订阅图；高密度终端/图表按需经受控逃生舱（宿主离屏表面句柄，Phase 2+ 随真实生产者落地）接入。
2. **按需调度与 CPU/缓冲增量优先**：核心性能优先级为 **按需帧调度（静止帧 0 提交）→ CPU 增量生成与单一管线脏位跳过 → 大场景 GPU 缓冲增量更新**；像素级离屏脏区局部重绘降级为仅当 4K/5K 真实旗舰应用 Direct-to-Drawable 超预算后才启用的可选策略。
3. **零主路径抽象税**：优先保障性能、二进制体积小、平台控制力强；帧热路径禁止跨平台运行时分发或逐图元 FFI，低频边界（窗口、字体、OS 集成）保持清晰分层。
4. **macOS 首发主路径与战略取舍**：AppKit 负责窗口、生命周期、输入与 IME；绘制使用纯 Metal（锁死极简 UI 原语集，低频复杂矢量按需借系统能力光栅化进图集/表面）；文本采用各平台系统原生引擎（macOS CoreText / Windows DirectWrite），**明确以“零额外文本库体积与系统原生观感”优先，不追求跨 OS 像素级完全一致**；界面 100% 自绘，不依赖系统原生 UI 控件，正视自绘文本编辑与 `NSAccessibility` 的长期投入边界。
5. **渲染依赖约束**：macOS 主路径禁止引入 Skia、wgpu 等重型渲染依赖；Android 后续评估 Vulkan 或 wgpu（并提前评估 NDK 文本整形方案）；架构为 iOS、Windows、Web 留出清晰、精简的后端接入点。
6. **外壳与自绘参考分源**：多窗口与生命周期组织参考 NSH；全自绘层的 Metal 合成（`CAMetalLayer` / 多屏 `CADisplayLink` / Live Resize）、自绘 `NSTextInputClient`、系统键位绑定、字体渲染混合与无障碍树同步以 **Zed GPUI、Ghostty、OpenCode Rune** 为第一参考。

---

## 2. 总体架构与核心工程约束

```mermaid
flowchart TD
    subgraph App["0. 应用与薄组件层（Pure MoonBit）"]
        S["UiState / DocState / LiveState\n(含 Theme Token 数据)"] -->|"fn view(state) -> Element[Msg]"| B["base/ 薄受控组件助手 (Phase 2+)\n(Model / update / 原语组合)"]
    end

    subgraph Frontend["1. element 包（泛型前端，Pure MoonBit）"]
        B --> E["Element[Msg]\n(sealed 封印位 / 全标量 LayoutStyle / 纯值 PaintPatch)"]
        E -->|"lower[Msg] 脱去泛型 + StyleTable 哈希去重"| F["单复用 FrameArena SoA + 作用域枚举动作表"]
    end

    subgraph Engine["2. engine 包（零泛型核心，Pure MoonBit，native + wasm-gc 同构）"]
        F --> SC["单保留 Scene（带代际 StableId）\n(指针捕获 / 焦点与 Keymap 稀疏列 / Channel 单写者)"]
        SC --> L["Incremental Flexbox + TextLayoutPort\n(纯 MoonBit 确定性桩供 CI / wasm-gc)"]
        L --> C["Command Encoder\n(保画序 opcode 流 v1 + 64B 单 Quad 内扣外影)"]
        H["纯逻辑无头面\n(dump_tree / P2: audit & NBFP→SVG)"] -.-> Engine
    end

    subgraph ABI["3. 极简 C ABI 边界（单帧一次 #borrow 提交，零热路径虚表）"]
        C -->|"submit_frame(win_id) -> SubmitResult"| FS["Frame Sink"]
        HS["Host Surface\n(只入队禁重入 / 复合 Key 信封 / 过期世代丢弃)"] -->|"确定性 HostEvent 信封"| Engine
        L -->|"逻辑 pt 整段排版 (无 scale, UTF-16)"| TE["Text Engine"]
    end

    subgraph MacOS["4. macOS 首发宿主（独立静态库 libnb_host_macos.a，-fobjc-arc）"]
        HS --- AK["AppKit Host\n(AppContext / WindowContext / NSTextInputClient / NSMenu)"]
        FS --- MT["Pure Metal Renderer\n(Direct-to-Drawable + 3 槽环 MTLBuffer + Submission Pin + --snap)"]
        TE --- CT["CoreText + CoreGraphics\n(整段逻辑 pt 排版 + 宿主封闭双图集 R8/BGRA8)"]
    end
```

### 融合 Rune + NSH 且超越 NSH 的 4 根产品级支柱（经红队去伪存真）

1. **交互原语下沉 `engine` + `base/` 极薄受控组件层**：焦点作用域（`focus_scope` / `FocusTrap`）、键盘组导航（`focus_group` / `Roving` / `ActiveDescendant`）与快捷键路由（`keymap`）作为 `engine` 内部 `Frame` 稀疏列由 `scene` 同步执行（避免分层倒置与隐性 Context）；`base/` 保持极薄的纯 MoonBit 受控 `Model`/`update` 助手与原语组合（上述 `focus_scope`/`keymap`/菜单弹层/命令面板/图标图集/弹簧/`--agent-stdio`/Inspector 严格归入 §7 Phase 2 第二批，Phase 2 第一批仅交付产品证明纵切）。
2. **统一 `StyleRecipe` / `Channel(StableId, Prop)` 单写者 + Phase 2 闭式解析弹簧**：表层采用纯值 `.state(StateMask, PaintPatch)` + 3 项薄语法糖（`.hover_bg`/`.active_bg`/`.focus_outline`，零闭包分配且支持 `Theme` 常量共享去重；`StyleTable` 按纯结构哈希 + `Scene` 槽引用计数回收，`engine` 零感知 `Theme`）；运行时由单一解析函数决定目标值（M1.2 为瞬时跳变，Phase 2 接入闭式解析弹簧在 `now_ns - t0_ns` 处求值，绝不按 `dt` 积分，并定义逐属性收敛 ε）。
3. **三层确定性 Agent/Wasm 验证金字塔（对 NSH 的结构性护城河）**：
   - **Tier 0（纯 MoonBit，跨 OS / `wasm-gc`）**：`dump_tree` 语义树 + Phase 2 实时 `--agent-stdio` 与 6 类物理不变量自动 `audit()`（借纯 MoonBit `DeterministicMetricsShaper` 实现逐 bit 确定性；macOS CoreText 与确定性桩的 `dump_tree` 黄金文件严格隔离，禁止跨引擎逐 bit 比对 rect）。
   - **Tier 1（纯 MoonBit，零 GPU）**：`NBFP` 命令流黄金哈希与 `NBFP → SVG` 导出（Linux CI 无需 WindowServer 即可看图审计）。
   - **Tier 2（宿主能力，`--snap`）**：平台绑定黄金 PNG 快照（宿主独立渲染目标与回读槽，共享同一 `Submission` 寿命协议，不污染零原生 `engine` 包）。
   - 配合 Phase 2 `<100KB wasm-gc` 浏览器 `NBFP` 交互预览器，永久锁死零原生泄漏红线。
4. **OS 原生外壳 + 诚实分级开发期热迭代**：
   - 内容区 100% 纯 Metal 自绘，外壳按平台原生最高标准接入（多窗口、版本化 `pt` 融合标题栏拖拽区、原生 `NSMenu`、`NSOpenPanel`/`NSSavePanel`、触控板橡皮筋回弹）；UI Inspector 走独立调试通道绘制，绝不污染主树、命中测试与 `--snap`。
   - **彻底废除“自动序列化 `AppState` 无损热重启”伪承诺**：M1.1 即冻结 **`UiState / DocState / LiveState` 三分契约 + 显式 `PersistSlice`**。开发期诚实分级：Theme 数据热替换（零重启）→ `UiState`/窗口/滚动 + 显式 `PersistSlice` 热重启（重建 `LiveState` 时显式提示）→ 仅当真实 PTY/LSP 旗舰应用实测重连成瓶颈时，再另行立项开发期双进程（`HostDaemon + ViewProcess`）。

### 核心工程约束（基于本地源码与红队实证）

1. **单线程与 3 条 `.mbti` 可机械检查 RC 规则**：
   - 本地 `moonbit.h:83-110` 与 `moonbit_runtime.h:33-35` 证实 native 为非原子 `int32_t rc` 且 `MOONBIT_TRIAL_DELETION` 默认为 `0`（默认构建不回收环）。
   - 保留层（`Scene`、布局缓存、文本缓存、`TextBuffer`）必须满足 3 条可对照 `.mbti` 机械检查的硬规则：**(a) 无函数类型或 trait object 字段；(b) 无用户泛型参数；(c) 保留对象间的交叉引用一律用整数 ID（杜绝反向指针成环）**。所有用户闭包仅存在于每状态帧整表替换的回调表内。
2. **单管线按脏位跳过 + 单复用 `FrameArena` 直入单保留 `Scene`**：
   - 废除违背无环 RC 铁律的“窗口帧（保留行构建闭包）”与多余的 `Frame_prev` 双缓冲。
   - 全系统只有一条帧管线 `frame(events)` 按脏位跳过阶段：`apply → view → lower/reconcile → layout → hit-test 刷新 → encode → submit`。分发过任意 `Msg` 即置 `DIRTY_VIEW` 并级联 `DIRTY_LAYOUT | DIRTY_PAINT`；命中测试基于最近一次 `Accepted` 几何快照；仅 `Accepted` 清本次绘制/滚动脏位，`Retry`/`NeedFull`/`NeedReshape` 均不重跑 `view`。滚动时，有 OS 原生 momentum 的平台（如 macOS 触控板）直接积分 OS 事件、禁止引擎叠加二次模拟惯性，速度归零即停表；Phase 2 固定行高虚拟列表采用无垫片 `Double` 虚拟原点与电平窗口收敛（详见 `docs/phase2-spec.md` §3）。
3. **单一瞬态身份 `StableId(idx, gen)` 与单向事件环**：
   - 全系统所有瞬态状态（Hover / Active / Focus / Scroll / Motion）统一以 Reconciler 产出的带代际 **`StableId(idx, gen)`** 索引，配合内部 `down/up/cancel` 指针捕获，防止后台 AI 流触发状态帧时丢失点击。
   - 宿主回调一律只入队、禁止同步重入；高频后台流（AI Token / PTY / LSP）支持**丢弃过期世代（如旧语法高亮直接覆盖作废）**作为一等语义，避免时间片排队放大尾延迟。
4. **`AppContext` 与 `WindowContext` 双层隔离**：
   - **`AppContext`（全局共享）**：唯一 `MTLDevice`、`MTLCommandQueue`、PSOs、共享双图集（R8 + BGRA8）、共享字体表与无 `scale` 逻辑排版缓存；统一由单一宿主执行器管理图集查槽、分配、提交排序与引用计数。
   - **`WindowContext`（单窗独立，Phase 1 按严格单调递增不复用的 `window_id` 索引）**：`NSWindow`、`CAMetalLayer`、独立 `Scene` / `Focus` / `Viewport`；Phase 2 扩展多窗 DisplayLink、IME 覆层与版本化标题栏拖拽区。
5. **Direct-to-Drawable 全绘基线与 `Submission` 查槽即 Pin**：
   - Phase 1 默认 Direct-to-Drawable 保画序整帧回放；每次绘制与同进程 `--snap` 均创建宿主私有 `Submission`，从图集查槽与上传槽分配起即 pin，编码放弃即解 pin，commit 后在 CB 完成回调释放（跨屏失配走单窗 `NeedFull`，绝不清共享字体页）；新增图集像素经有序 staging blit 写入（不用无 CB 保护的 `replaceRegion`）；严禁主线程逐帧 `waitUntilCompleted`。

---

## 3. macOS 首发主路径职责划分

### 3.1 Host、多窗口、生命周期与融合标题栏
- **单自绘视图**：每个 `NSWindow` 仅承载一个 `CAMetalLayer`-backed 的自定义 `NSView`（`isFlipped = YES` 统一左上角原点 Y 向下），严禁嵌套系统 UI 控件。
- **帧调度**：无事件、无滚动惯性且无活跃动画时阻塞休眠或暂停 DisplayLink（CPU/GPU 趋近 0）；获取 drawable 先于进入共享图集临界区（避免被遮挡窗口阻塞其他窗口或快照）；窗口关闭后滞后到达的 CB 完成回调仅按 `fontEpoch` 校验并释放上传槽与图集页 pin，绝不解引用已销毁的 `WindowContext`（Phase 1 `window_id` 严格单调递增不复用）。
- **融合标题栏（Phase 2 Batch 1 已于 `examples/workbench` 落地为首个消费者）**：废除单一 `drag_rect`；宿主按 6 元组指标快照 `(wPx, hPx, scale, unified, titlebarH, safeLeft)` 递增 `metricsGen` 并在帧 `Accepted` 后发布同代 `pt` 可拖区域集合（先扣红绿灯、交互子区与窗口边 4pt 安全区），AppKit 原生红绿灯与四边 resize 优先；依据本机 `NSWindow.h:659` 核实 `performWindowDragWithEvent:` 立即返回且可能不发 `mouseUp`，凡宿主命中的拖窗 `down`/`up` 一律不入核心，绝不以返回推定拖窗结束，`PointerCancel` 仅发给核心已拥有且被打断的序列。

### 3.2 输入与 IME（二进制环形缓冲 + 复合按键信封 + 滚动不断连）
- **确定性事件环与复合按键信封（M1.1 定死二进制 ABI，根除双派发）**：为根除早期 Phase 0 探针对普通字母同时派发 `insertText` 与原始键的缺陷，C→MoonBit 采用定长 16B 记录头 + 变长载荷的二进制环形缓冲（覆盖 `Key`、`Pointer`、`Scroll`、`HostSignal` 四类信封，含 `seq_id` 与触控板 `precise`/`phase`/`momentum_phase`）。**Phase 1（M1.1/M1.2）冻结完整 `kind=3 Key` 线协议信封与 `engine/events.mbt` 全量 `KeyInterp` 解码器，宿主 `keyDown:` 输出 `interp_count = 0`（供 M1.2 消费 `chord`）；Phase 2 接入 `TextInput` 与 `NSTextInputClient` 时，在宿主 `keyDown:` 内经 `interpretKeyEvents:` 捕获全部回调序列并打包成单一 `Key` 记录（`chord` + `composing_before` + `interpreted`）入环**，由 MoonBit 侧统一仲裁，确保一次按键恰好产生一种结果（`performKeyEquivalent:` 默认返回 NO，遵循系统 `NSMenu` 优先顺序；具体 AppKit 行为列为 Phase 2 前置真机实验 H1/H2 验证）。
- **IME 滚动不退化**：彻底废除“滚动即提交组合”的退步合同；Phase 2 完整 `NSTextInputClient` 验收必须在可滚动文本框内保持中文组合态不中断，候选窗坐标查询实时读最新快照扣除滚动偏移。

### 3.3 纯 Metal 渲染管线与色彩管线
- **仅链接系统 Framework**：`Foundation`、`AppKit`、`Metal`、`QuartzCore`、`CoreText`、`CoreGraphics`。
- **色彩管线（冻结）**：输入 sRGB 直线色 → 解码为线性光并乘 Alpha → 线性空间预乘 source-over 混合 → 编码 sRGB 输出（可用 sRGB 附件硬件完成）；`opacity` 为线性覆盖率，不做 sRGB 解码。R8 灰度覆盖乘线性色 Alpha 与节点 `opacity`；**BGRA 彩色 Emoji** 因 CoreGraphics 输出为 sRGB 空间预乘，必须在上传前或 `GlyphPSO` 内先解预乘（`A==0` 清零，`rgb/A`）→ sRGB 解码至线性 → 乘 `A` 得线性预乘，再将 RGBA 四通道同乘节点 `opacity`（完全忽略文字 `color_rgba`，避免发黑暗边与透明字色误隐 Emoji）。
- **管线集**：`UberQuadPSO`（64B 单 Quad 单片元内扣外影，阴影外扩取主体 `±1px` 与平移主体 `±(ceil(3σ)+1)` 非对称并集，`blur==0` 显式走 `smoothstep(-0.5,0.5,sd)` 避开 MSL UB，含 `outline` 复用）、`GlyphPSO`（采样 R8 灰度与 BGRA8 彩色双图集；Phase 2 单色图标复用双图集并绕开文本对比度曲线）。

### 3.4 `TextLayoutPort` 双实现（宿主整段逻辑 `pt` 排版 + 纯 MoonBit 确定性桩）
- 彻底删除与 Unicode UAX #9 矛盾的“Stage 1 断行前 BiDi 视觉重排”及“Stage 2 纯 MoonBit 自写 CJK 禁则贪心断行”。
- **真机实现（选项 A，macOS CoreText）**：宿主在**逻辑 `pt`（无 `scale`）**下调用 CoreText 完成整段排版，返回视觉行、每行 `ascent/descent/leading`、字形簇↔UTF-16 映射、以及宿主持有的 `shape_id`（缓存键不含 `scale`，Live Resize 中间宽度直排不写缓存）；原生 100% 保障 CJK 禁则、标点挤压与字体回退。Phase 2 代码/日志纵切时仅在 profile 证明整形为热点后，才启用经差分测试验证与 `CTLine` 逐字节一致的宿主透明 ASCII 等宽快路径。
- **CI / Headless / `wasm-gc` 实现**：~150 行纯 MoonBit `DeterministicMetricsShaper`（每用例 `shape_id` 自 `1` 顺序分配；明确标为 Tier 0/1 逻辑近似，不冒充原生排版，其 `dump_tree` 黄金文件与 macOS CoreText 严格隔离），使 `dump_tree` 与 `moon test --target all` 在 Linux 与 `wasm-gc` 上 100% 逐 bit 确定性运行。
- **零裸 UV 出宿主**：双图集（R8 灰度 + BGRA8 彩色）、整数 texel 定位、纵向基线整数吸附、staging blit 上传与 `Submission` 帧围栏驱逐全部封闭在宿主内。

---

## 4. 跨平台后端接入点

核心库包（`element`、`engine`）100% 纯 MoonBit 且零原生依赖，M1.1 起即以 `wasm-gc` 为强制编译门禁锁死零原生泄漏：

| 平台 | Host / Window / IME | Frame Sink（渲染） | Text Engine（文本） | 备注 |
| :--- | :--- | :--- | :--- | :--- |
| **macOS（首发）** | AppKit (`NSWindow` + `NSTextInputClient`) | 纯 Metal（Direct-to-Drawable，W1 抽入 `platform/apple/native/`） | CoreText + CoreGraphics（共享） | 独立 `.a` 开启 `-fobjc-arc`，零三方库 |
| **Windows（P4 Wave 1）** | Win32 STA (`HWND` + `TSF` + `UIA`) | 纯 D3D11（Flip sRGB + WARP 无头 CI；D3D12 门控） | DirectWrite（原生 UTF-16） | NDC Y 翻转留在 HLSL 内；W1 交付单窗工作台 |
| **Web（P4 门控候选）** | DOM + `EditContext`/隐藏 `<textarea>` + 常驻轻量 ARIA | Canvas2D 双图集先行（WebGPU 按瓶颈触发） | 浏览器同步排版 + `font_epoch` 切换 | 独立 `platform/web` 预算；`web_preview` 永锁 `<=98.2KB` |
| **iOS（P4 门控候选）** | UIKit (`UIWindowScene` + `UITextInput` + `UIAccessibility`) | 复用 `platform/apple/native/` Metal（加后台 GPU 闸门） | 复用 CoreText 引擎 | 双 slice 工具链 + Simulator + 真机三证晋级 |
| **Android（P4 Spike / P5）** | 标准 `Activity` + `SurfaceView` + `InputConnection`（拒 `GameActivity`） | 薄原生 Vulkan 1.1（拒 `wgpu`） | Spike 实测对比 JNI `StaticLayout` vs HarfBuzz/FreeType | Phase 4 仅做有界 Spike，生产交付移入 Phase 5 |

---

## 5. 仓库包结构与构建规范

```text
nativebit/
├── moon.mod               # preferred_target = "native"
├── docs/                  # architecture.md、phase1-spec.md、phase2-*.md、phase3-*.md、phase4-spec.md
├── element/               # 泛型前端：Element[Msg]、sealed 封印位、全标量 LayoutStyle、纯值 PaintPatch、lower[Msg]、text_input、virtual_list、replay_script
├── engine/                # 零泛型核心：单 FrameArena、单 Scene(StableId)、Flexbox、TextLayoutPort、TextEditState、StreamGate、encode/decode_event_ring、compile_script、opcode v1、dump_tree
├── base/                  # (Phase 2 第二批+) 纯 MoonBit 薄受控组件助手（Model / update / 原语组合）
├── platform/
│   └── macos/
│       └── native/        # nb_host.h + *.m（经仓库固定构建命令以 -fobjc-arc 编译为 libnb_host_macos.a）
└── examples/
    ├── demo/              # pkgtype(kind: "executable")，仅可执行包声明 cc-link-flags 链接 libnb_host_macos.a 与系统 Framework
    └── workbench/         # pkgtype(kind: "executable")，Phase 2 融合标题栏迷你工作台（10 万行 VirtualList + 中文 IME + StreamGate + --script/--snap）
```

> **MRC 陷阱根治规则（Phase 0 实证驱动）**：库包 `moon.pkg` **禁止声明 `native-stub` 与 `link`**；所有 `.m` 文件由独立构建命令显式带 `-fobjc-arc` 编译为 `libnb_host_macos.a`，冒烟测试强制断言 `nb_host_arc() == 1`。
>
> **跨平台 CI 双 Job 规范**：`supported_targets = "-all+native"` 仅按编译后端过滤而非按 OS 过滤，因此 `.github/workflows/stable_check.yml` 拆分为两个独立 job（禁止对 Linux/Windows 使用 `continue-on-error`）：
> 1. `core-check`（`ubuntu-latest` / `macos-latest` / `windows-latest`）：显式指定纯 MoonBit 包跑 `moon fmt` 校验、`moon check --deny-warn --target all` 与 `moon test --target all [--release]`。
> 2. `macos-host`（仅 `macos-latest`）：构建 `libnb_host_macos.a` 并跑 macOS 宿主、`examples/demo` 与 `examples/workbench` 全部门禁及无头 `--script builtin` 回放验证（遗留 Phase 0 探针 `platform/macos_probe` 与 `cmd/phase0_probe` 已在 Phase 1 完成后移除）。

---

## 6. 已验证实测记录（Phase 0 + 联合探针）

1. **工具链与体积（Apple M5 Max, macOS 27.0.1, `moon 0.1.20261207` / `moonc v1.0.0-rc2`）**：
   - `moon build --target native --release --strip` 产出单二进制 **326 KB**，`otool -L` 仅链接 `libSystem`、`libobjc` 与 Apple 系统 Framework。
   - 库包声明 `link` 会被误当作可执行文件链接 `_main`；可执行包的 `stub-cc-flags: "-fobjc-arc"` 不会传递给依赖库包的 `native-stub`（实测 `objc_arc=false`）。
2. **FFI 与语言运行时核实**：
   - ARM64 反汇编证实 `#borrow` 传入 `FixedArray[Byte]` 与 `String` 零 `incref`/`decref`、零拷贝；`FuncRef` 需用封闭 lambda 字面量构造，底层为零包装裸函数指针直传。
   - `String::length()` 在本机 `native`、`wasm-gc`、`js` 三目标实测均恒等于 UTF-16 码元数（`"abc"=3`、`"你好"=2`、`"🚀"=2`、`"👨‍👩‍👧‍👦"=11`）。
   - `moonbit.h:83-110` 与 `moonbit_runtime.h:33-35` 证实非原子 `int32_t rc` 且 `MOONBIT_TRIAL_DELETION` 默认 `0`；本机 `NSWindow.h:659` 证实 `performWindowDragWithEvent:` 立即返回且可能不发 `mouseUp`。
3. **Element 构建微基准（本机 `native --release`，仅构建与释放，不含 `layout`/`encode`）**：
   - 原草案 1 万行（30,001 节点）：1.77–1.98 ms（3,000 节点 0.19 ms）；全标量 `LayoutStyle` + 内联 `key` + `sealed` 降至 **1.19–1.26 ms（-36%）**；深拷贝 `map` 增耗 +45%~50%；10 万行不虚拟化 21.5 ms vs 60 行视窗 10.5 µs。
4. **Phase 0 探针 Metal/CoreText 基准（注意：基于旧单图集与 `setVertexBytes` 离屏同步 wall time，不含 present，不可直接背书新协议；M1.1 须重测）**：
   - MSL 编译：冷 131.1 ms / 热 2.46 ms；未缓存 CoreText 33 字形 7.0–11.1 ms；1600×1000 离屏同步全量 0.33–0.38 ms。

---

## 7. 分阶段实施路线图（M1.1 → M1.2 → Phase 2 → Phase 3 → Phase 4）

- **Phase 0（已完成并归档移除）**：工具链、FFI 反汇编核实与 macOS 最小竖切片探针（遗留 `platform/macos_probe` 与 `cmd/phase0_probe` 已在 Phase 1 完成后移除）。
- **Phase 1 · M1.1（极简绿灯验证核，已完成）**：
  - 交付：单管线 `frame()` + 单 `FrameArena` → 单 `Scene`（带代际 `StableId`、内部 `down/up/cancel` 捕获、3 条 `.mbti` RC 规则）、全标量 `LayoutStyle` + 封印位 + 非泛型动作表（`Click`）、冻结复合 `HostEvent::Key` 信封形状（宿主输出 `interp_count=0`，暂不消费）、`TextLayoutPort` 双实现（CoreText 逻辑 pt 整段排版 + 纯 MoonBit 桩）、64B 单 Quad（`dx@56..60` 内扣外影）+ 3 槽环 `MTLBuffer` + `Submission` pin + staging blit、`AppContext`/`WindowContext`（单调递增 `window_id`）、滚动惯性（停即停表）、纯函数 `dump_tree`、`wasm-gc` 编译门禁、文档冻结 `UiState/DocState/LiveState + PersistSlice`。
  - **硬退出门禁**（与 `docs/phase1-spec.md` §5 及仓库常驻测试完全对齐）：(1) 链接 `-fobjc-arc` 编译的 `libnb_host_macos.a` 且 `nb_host_arc() == 1`；(2) `element`/`engine` 四目标零警告与 3 条 RC 规则；(3) `demo_wbtest.mbt` 常驻 5,001 保留节点全链路单次调试态采样 `< 2000ms` 且视口裁剪后包长 `< 64KB`；(4) 64B 单 Quad 1x/2x 内扣外影与 `blur=0` 矩阵，及浅/深底 2x CJK 渲染回归（两侧有效墨迹像素 `> 800` 且浅/深墨迹比落在 `(0.65, 1.45)`）；(5) 同一事件流两次 `dump_tree` 逐字节一致与 Demo 交互闭环。
- **Phase 1 · M1.2（交互骨架与 v1 冻结门禁，已完成）**：
  - 交付：纯值 `PaintPatch`（`.state` + 3 项薄语法糖）与瞬时 `StateMask` 祖先链 Hover/Active/FocusVisible/Disabled 通道、`focusable` + 单一 `focused` `StableId` + 非布局 `outline` Quad + Tab 读 `Key.chord`、单所有权 `on_scroll_settled`、32B `PushClip` 预留 `clip_idx : u32 = 0`。
  - **v1 冻结硬门禁**：同一 `AppContext` 1x/2x 双比例 + 128×128 两页小图集强制驱逐 + 穿插 `--snap` 与在途销毁逐像素（`step=1`）0 差异 + 单目标 `NeedFull` 不动共享 `font_epoch`（另于本机验证真实双 `NSWindow` 关窗与单调 `window_id`）。
- **Phase 2 第一批（产品证明纵切 P2.1–P2.4，已完成 — 三平台四路 CI 全绿 + 本机 macOS 前台实窗人工验收通过，详见 `docs/phase2-spec.md`）**：
  - **前置 AppKit 真机实验（已完成，macOS 27.0.1 实测固化）**：已验证 `interpretKeyEvents:` 多回调数组/`noop:` 过滤/`discardMarkedText` 客户端自清/`invalidateCharacterCoordinates`（H1）、`performKeyEquivalent:` 默认返回 NO 与 `NSMenu` 分工（H2）、`NSTrackingInVisibleRect` + `cursorUpdate:` 光标稳定（H3）与融合标题栏 `32.0pt` 动态安全区 + `performWindowDragWithEvent:`（H4）。
  - **迷你工作台纵切（P2.1–P2.4，已完成并收官）**：10 万行固定行高 `VirtualList`（无垫片 `Double` 虚拟原点 + `max_scroll_d`/`child_origin_d` 统一真源 + 电平收敛 + 一次性 `ScrollRequest` + Level 2.5 `Up/Down` 导航）+ 可滚动文本框内**不断连的中文 `NSTextInputClient` IME**（宿主同步 UTF-16 镜像 + 双通道 `edit_seq` 围栏 + `TextOverlay` 零 NBFP 升级绘制）+ 双模式两阶段后台流闸门 `StreamGate`（`Replace`/`Append` 到达序与过期世代丢弃）+ 单写者 `encode_event_ring` 驱动的 `--script` 复现 + `examples/workbench` 融合标题栏工作台（6 元组 `metricsGen` KVO 与 `Accepted` 后安全 `drag_rects`）。
- **Phase 2 第二批（P2.5–P2.11，已完成并全面收官 — 总纲见 `docs/phase2-batch2-spec.md`，Wave 3 详规见 `docs/phase2-p210-spring-spec.md` 与 `docs/phase2-p211-inspector-spec.md`）**：
  - Wave 1（P2.5–P2.6，已完成）：`decode_packet`/`encode_decoded`、6 项物理不变量 `audit()`、确定性 `NBFP → SVG`、有状态 `AgentCursor`/`eval_agent_line` 与 `<100KB wasm-gc` 预览器（零 imports，当前锁定 `97,212 B` / `484` 函数）；
  - Wave 2（P2.7–P2.9b，已完成）：`focus_scope`/`focus_group`/`keymap` 稀疏列与 F1/F3 仲裁、常驻栈根有序 Overlay（废除 6 档 `LayerBand`）+ Theme 热换/`PersistSlice`、`base/` 6 类薄受控原语及工作台接入；
  - Wave 3（P2.10 `41d83a2` + P2.11 `d198b23`，已完成）：闭式解析弹簧（全阻尼域 `Double` 闭式解 + `Affine2D` 呈现变换 + 双 ε `pending_terminal_accept` + 退出动画 `on_exit_done`）、NBFP v1 协商扩展 `submit_ext` / `NBEX` v1（四端同源 opt-in 圆角 SDF 裁剪 + `NbResourceDomain` 隔离的 R8/SF Symbol 图标图集）与非激活 `NSPanel` 只读 UI Inspector（`base/inspector_panel.mbt` + `Cmd+Option+I` + `--script inspector-ext`）；触控板橡皮筋（Opt-1）与 profile 驱动宿主 ASCII 快路径（Opt-2）维持按需门控状态。
- **Phase 3（P3.1–P3.6，已完成并收官 — 详见 `docs/phase3-spec.md`、`docs/phase3-gate-decisions.md` 与 `docs/phase3-benchmark-report.md`）**：
  - Wave 1（P3.1 `ef3443b` + P3.2 `10676ab`）：单前台泵多窗协同（`NativeWindow::open`、`Peer`/`AuxiliaryNonactivating`、共享/隔离 `NbResourceDomain`）、64 位统一有序调度账本 + `ack_barrier`、非模态退出令牌、`Runtime::dispose`、多屏 ProMotion `CADisplayLink`；原生 `NSMenu`（H2 `Cmd+M` 归属、组字保护与右键菜单捕获取消）、非阻塞 `NSOpenPanel`/`NSSavePanel` + `DeterministicDialogPort`、`strip -S` 前置可重现 `scripts/package_macos_app.sh`；
  - Wave 2（P3.3 `59f8769`/`f3c7e5d` + P3.4 `935ac49`）：多行编辑器进阶（`EditOp`/`EditHistory`/`UndoableEditField`、双击选词/三击选段、Tab 缩进、PageUp/PageDown、`Ctrl+Tab`）与可变行高 `VirtualList`（双 Fenwick 树、`VarListEditLog`、前插 0 px 锚点漂移、`encode/decode_vl_anchor_var`）；静态泛型 `SurfacePort`、`NBEX` kind-3 `SurfaceQuad`、`surfacePSO` 与强租约 Metal 3 槽环 + `Runtime::poll_surfaces`；
  - Wave 3（P3.5 `1696478` + P3.6 `4c19927`）：纯 `element/` 按需 `NSAccessibility` 树与 72B `NBAX` v1 协议（不可变宿主值仓库、分块暂存、30-bit 单调版本、30s 滞回与屏障退休、零重入双重校验动作，0 B wasm 增量）；第二活 `Peer` 窗口、Opt-2/Opt-3 硬件仪器、13 条确定性 `--script` 门禁、`bench/run_bench.py` + `bench/electron-baseline/`、M5 Max 上与 `Electron 35.0.0` 的 `W0`–`W7` 同机进程树实测报告（NativeBit 体积小 `91.4×`、冷启快 `1.73×`、`W1` 空闲 CPU `0.0606%` 低 `85×`、5K `W5` GPU p95 `1.767 ms`，Opt-1..4 全部基于实测裁定 NO-GO，`web_preview.wasm` 终态锁定 `97,412 B` / `484` 函数 / `0` imports）。
- **Phase 4（规划已定稿，详见 `docs/phase4-spec.md`）**：
  - Wave 0（P4.0，5 工作日上限）：纯包语义去 macOS 化（NB 虚拟键表 v1 0 B/0 函数、`primary_mod`、`CursorKind` 去重、`HostSession::step()` + `workbench_app`、`HostCommand` 移动扩展）、C ABI 三层拆分（`nb_wire.h` / 极简 `nb_host_core.h` / `nb_host_<os>.h` + 版本握手）、`core-semantic-purity`/`wire-abi-parity` CI 及三线独立并行探针（Windows MSVC+WARP / Web 批量桥+同代夹具 / iOS 双 slice 运行时+Simulator）；
  - Wave 1（P4.1–P4.2，Phase 4 唯一必达首发主线）：Windows x64 单窗旗舰工作台（Win32 STA + Per-Monitor V2 DPI + D3D11/WARP + DirectWrite + TSF + UIA，含发布前实体双屏最小第二 HWND 验焦）+ Apple 纯 ObjC 共享层（`platform/apple/native/` ~5,250 行零 AppKit，含 `ImageIO` 与无锁后台 GPU 闸门，`grep` + `iphonesimulator -Werror` 双锁）；
  - Wave 2/3（P4.3–P4.4，双门控候选按晋级证据排序）：独立预算的生产 Web 宿主（Canvas2D 双图集先行 + 条件 WebGPU + 同步 `TextLayoutPort`/`font_epoch` + `EditContext`/隐藏 `textarea` + 常驻轻量 ARIA）与 iOS/iPadOS 单窗宿主（UIKit + `UITextInput` + `UIAccessibilityContainer`）；
  - Android Spike（P4.5，生产明确延后 Phase 5）：有界验证薄 Vulkan 1.1 + 标准 `Activity`/`SurfaceView`/`InputConnection` + 真机实测对比 JNI `StaticLayout` vs HarfBuzz/FreeType。
