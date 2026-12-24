# NativeBit Phase 1 · 布局、场景与 NBFP v1

本文保留 M1.1 和 M1.2 的 v3 设计与验收条件。主体描述最初的 macOS 实现。现在的 [engine 接口](../packages/nativebit/engine/pkg.generated.mbti)和 [element 接口](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/pkg.generated.mbti)由 MoonBit 生成，字段和调用方式以对应提交为准。

核对帧包时，从 [NBFP 编码器](../packages/nativebit/engine/packet.mbt)和[共享线格式](../platform/common/nb_wire.h)开始。后续的 [NBEX](phase2-p211-inspector-spec.md) 通过扩展包传递额外绘制信息。[代码排版](phase7.md#73-代码排版与-json)通过文本端口交付颜色区间，主包沿用 NBFP v1 的 `DrawShape`。跨平台结构和常量可在仓库根目录运行 `python3 scripts/check_wire_abi_parity.py` 复核。

---

## 1. 全局源头不变量

1. **单一坐标系边界**：`element` 与 `engine` 内部一律使用**逻辑点（`Float`, `pt`）**，原点在左上角、Y 轴向下；物理像素（`px`）换算与边缘一致像素对齐仅在命令流编码器一处完成。
2. **颜色与色彩管线（冻结）**：`Color(UInt)` 统一采用 **sRGB 8-bit 直线 Alpha** 小端编码 `R | (G << 8) | (B << 16) | (A << 24)`。节点 `opacity` 为**线性几何覆盖率**（不做 sRGB 解码）。宿主渲染管线冻结为：**输入 sRGB 直线色 → 解码为线性光并乘 Alpha → 线性空间预乘 source-over 混合 → 编码 sRGB 输出**（可用 sRGB 附件硬件完成）：
   - **`NbQuad`**：编码期将节点有效 `opacity` 仅乘入 `fill_rgba.a`、`border_rgba.a`、`shadow_rgba.a`（`round(a * opacity)`），RGB 保持 sRGB；着色器仅对 RGB 做 sRGB→线性，再乘线性 Alpha。
   - **单色字形（R8 图集）**：采用前景亮度自适应的 Stem Darkening 校准线性混合下的浅底/深底字重对称性：`lin_rgb = srgb2lin(color.rgb)`，`fg_luma = dot(lin_rgb, (0.2126, 0.7152, 0.0722))`，`text_gamma = mix(0.46, 1.0, smoothstep(0.0, 0.5, fg_luma))`，`adj_cov = (cov > 0 && cov < 1) ? pow(cov, text_gamma) : cov`，`out_a = adj_cov * (color.a / 255.0) * node_opacity`，`out_rgb = lin_rgb * out_a`（浅色前景 `fg_luma >= 0.5` 保持 `gamma = 1.0`；端值 `cov = 0 / 1` 零畸变）。
   - **彩色字形 / Emoji（BGRA8 图集）**：CoreGraphics 输出为 **sRGB 空间预乘 BGRA**，直接送线性混合会产生 `srgb2lin(c*a) ≠ srgb2lin(c)*a` 发黑暗边。必须在上传图集前或 `GlyphPSO` 内**先解预乘（`A==0` 清零，`rgb/A`）→ sRGB 解码至线性 → 乘 `A` 得线性预乘，再将 RGBA 四通道同乘 `DrawShape.opacity_unorm16`**（完全忽略文字 `color_rgba`，避免透明字色误隐 Emoji）。
3. **单线程与 3 条 `.mbti` 可机械检查 RC 规则**：受 native 非原子 `int32_t rc` 与默认 `MOONBIT_TRIAL_DELETION = 0`（不回收环）约束，核心全在主线程运行，且保留层（`Scene`、布局缓存、文本缓存）严格遵守：
   - **(R1)** 类型定义中不出现函数类型字段，也不出现 trait object 字段；
   - **(R2)** 不出现用户泛型参数（`engine` 包零 `Msg` 泛型）；
   - **(R3)** 保留对象间的交叉引用一律用整数 ID（`StableId`、槽位号），禁止引用类型可变反向指针。
   - 所有用户事件闭包仅存于每状态帧整表替换的回调表内。
4. **UTF-16 文本下标不变量**：本机实测证实 `String::length()` 在 `native`、`wasm-gc`、`js` 三目标下均恒等于 UTF-16 码元数。一切对外文本区间以 **UTF-16 码元偏移**计量，合法光标位必须落在字形簇边界上。
5. **确定性事件信封与禁止同步重入**：核心禁止读系统时钟；所有输入、时间（`now_ns`）、窗口指标与按键统一经携带 `window_id` 的二进制事件环进入；宿主回调一律只入队、禁止同步重入（唯一受控例外：macOS 模态拖边 Live Resize 期间，`NSEventTrackingRunLoopMode` 阻塞在 `poll_events` 内部的 `[NSApp sendEvent:]` 栈帧中，宿主允许调用方仅在 `poll_events` 生命周期内按 `AppContext` 句柄主动注册受主线程全局守卫保护的非重入帧回调，在 CoreAnimation 事务提交前合并排空事件并提交单帧，回调期间严禁二次泵取 `NSApp`）。布局输出端过滤 `NaN`/`Inf` 为 `0.0`；Scissor 坐标在编码端与宿主端双重钳位至视口范围，且若 `PushClip` 与栈顶求交为空（`w <= 0 || h <= 0`），**必须压入空裁剪条目并跳过其后绘制直至对应 `PopClip`**（禁止丢弃或报错跳过 `PushClip`，防止漏裁或裁剪栈失衡）。
6. **App 与 Window 双层隔离**：禁止单窗口全局静态单例（废除 Phase 0 `g_engine`）。全局共享 **`AppContext`**（GPU 设备、命令队列、PSO、共享双图集、字体表、无 `scale` 排版缓存）由单一宿主执行器管理；单窗独立 **`WindowContext`** 在 Phase 1 按严格单调递增不复用的 `window_id` 索引，GPU 命令缓冲完成回调仅校验 `fontEpoch` 并释放上传槽/图集 pin，不解引用 `WindowContext`。
7. **状态三分契约（M1.1 文档冻结，零运行时开销）**：业务状态明确区分为 `UiState`（窗口几何/焦点/滚动/展开，纯值可恢复）、`DocState`（文档路径/修订号/光标选区，大缓冲不进内存快照）与 `LiveState`（PTY fd / socket / LSP / 子进程句柄，永不序列化）。开发期恢复仅针对 `UiState` 与用户显式标注的 `PersistSlice`，绝不承诺 `AppState` 全量无损热重启。

---

## 2. `Element`、`FrameArena` 与 `Scene` 规范（`element` + `engine`）

### 2.1 包边界、应用入口与零泛型规则
- **应用入口契约**：统一为 `App { update : (State, Msg) -> State, view : (State) -> Element[Msg], on_host : (HostSignal) -> Msg? }`。`Theme` 作为普通纯值数据置于 `State` 内；`AppearanceChanged`、窗口关闭请求等无目标节点的系统信号经 `on_host` 映射为可选 `Msg` 进入 `update`。
- **`element` 包**：承载泛型 `Element[Msg]`、流式构造器、纯值 `PaintPatch`、`lower[Msg]` 与根事件分发。
- **`engine` 包**：承载非泛型单复用 `FrameArena`、单保留 `Scene`、Flexbox、`TextLayoutPort`（含纯 MoonBit 确定性桩）、命令流编码器与纯函数 `dump_tree`。**硬规则：`engine` 包内任何类型与函数均不带 `Msg` 泛型参数，且零原生依赖**（`--snap` 离屏 PNG 属于宿主能力，不在 `engine` 内）。

### 2.2 `Element[Msg]`、封印位与全标量 `LayoutStyle`（M1.1 精简无空占位）

```moonbit
pub(all) struct Color(UInt)
pub(all) struct Size { w : Float; h : Float }
pub(all) struct Rect { x : Float; y : Float; w : Float; h : Float }
pub(all) struct Corners { tl : Float; tr : Float; br : Float; bl : Float }

pub struct Element[Msg] {
  priv kind : NodeKind[Msg]       // M1.1: Box(Array[Element[Msg]]) | Text(String, TextStyle) | Lifted(...)
  priv mut sealed : Bool          // 运行时封印位，根除别名污染
  priv mut key : UInt64           // 0 = 无 key；key_str 当场哈希（调试模式旁存原串查冲突）
  priv mut layout : LayoutStyle   // 全标量，零子引用；border_width 为全系统唯一数据源
  priv mut paint : PaintStyle?    // 无背景/边框/阴影的纯容器为 None
  priv mut action : ActionEntry[Msg]? // 可扩展枚举，M1.1 仅 Click(Msg)
}
```

#### 封印不变量（M1.1 强制）
- **S1**：节点被 `.child` / `.children` / `.child_opt` 挂接、被 `view` 返回、或被 `.map` 包装，任一发生即置 `sealed = true`。
- **S2**：对已封印节点调用任何 builder 方法立即 `abort`（debug 与 release 均保留）。
- **S3**：已封印节点可合法共享；`.children(xs)` 拷贝元素指针至内部数组；Reconciler 绝不向 `Element` 写回 retained 数据。

#### 全标量 `LayoutStyle` 与 `PaintStyle`
- `LayoutStyle` 所有 `Dim` 拆为 `Float` + 2-bit 类型打包进 `dim_kinds : UInt`；`padding` / `margin` 内联为 8 个 `Float`；**`border_width : Float` 仅存于 `LayoutStyle`（全系统唯一数据源）**。
- `PaintStyle`（M1.1 最小集）仅含 `bg : UInt`（alpha=0 无填充）、`border_color : UInt`、`radius : Corners`、`shadow_color : UInt`、`shadow_blur : Float`、`shadow_offset_x : Float`、`shadow_offset_y : Float`、`opacity : Float`（Phase 1 为逐图元 Alpha；不含 `outline_*`，`outline_*` 归属 M1.2 `PaintPatch` 与解析后 `PaintProps`）。

### 2.3 M1.2 增量扩展：纯值 `PaintPatch`、瞬时 `StateMask` 与非布局 `outline`

M1.2 在不破坏 M1.1 `lower()` 签名的前提下，于 `element`/`engine` 增量加入：
1. **表层纯值 API（4B 定案，零闭包分配）**：
   - 统一原语：`.state(mask : StateMask, patch : PaintPatch)`（例如 `.state(Hover, patch().bg(c))` 或直接共享 `Theme` 常量 `theme.btn_hover`；`lower` 内部按结构哈希与地址快路径去重进 `StyleTable`，**`StyleTable` 统一采用纯结构哈希表 + 按 `Scene` 槽引用计数回收**，`engine` 彻底无视 `Theme` 换代，不设 `theme_epoch`）。
   - 3 项薄语法糖（直接转成 `StateDelta`）：`.hover_bg(c)`、`.active_bg(c)`、`.focus_outline(w, c)`。
   - **优先级与门控**：同一节点多条 `StateDelta` 按声明顺序**首个命中生效**；`ControlFlags::DISABLED`（M1.2 加入）为唯一行为门控，禁用时 `scene` 不置 `HOVER`/`ACTIVE` 位且禁分发事件。
2. **非布局焦点环 `outline`**：彻底废除 `focus_border_width`。`outline_width`、`outline_color`、`outline_offset` 仅存在于 M1.2 `PaintPatch` 与解析后的 `PaintProps` 中；焦点环作为不参与布局与命中的纯绘制 `outline`（编码器按 `outline_offset` 外扩并额外发一张 `fill.a==0 && shadow.a==0` 的普通描边 Quad，受父级裁剪栈约束）。
3. **单一属性通道（M1.2 瞬时跳变，Phase 2 接弹簧）**：`scene` 维护 `(StableId, Prop)` 通道，唯一解析函数 `resolve()` 决定当前值（首个命中 `StateDelta` → 手势覆写 → `base`）；M1.2 仅做瞬时跳变（`spec_idx = -1`），Phase 2 无缝接入闭式解析弹簧（在 `now_ns - t0_ns` 处求值，禁止按 `dt` 积分，并定义逐属性收敛 ε）。
4. **焦点与滚动**：M1.2 引入 `focusable` 稀疏列 + 窗口单一 `focused : StableId` + Tab 按树序消费 `HostEvent::Key.chord`；删除 Phase 1 受控滚动，仅提供非受控滚动 + 可选 `on_scroll_settled(Float, Float) -> Msg`。

> **架构前瞻（Phase 2 落点，不在 M1.1/M1.2 预埋空代码）**：`focus_scope` / `focus_group` / `keymap` 全部作为 `engine` 内部 `Frame` 稀疏列由 `scene` 执行，`base/` 仅作薄受控 `Model`/`update` 助手；废除 6 档 `LayerBand` 枚举，Phase 2 改为**主树之外的有序 Overlay 栈**（按打开序入栈，带 `flags { modal_inert_below, dismiss_on_outside, topmost }`，顺序绘制、逆序命中；UI Inspector 走独立调试通道绘制，不污染主树、`--snap` 与命中测试）。

### 2.4 单管线、`SubmitResult` 状态机、`StableId` 与二进制事件环（M1.1 冻结）

1. **单管线按脏位跳过与 `SubmitResult` 回滚状态机（废除窗口帧与 `Frame_prev`）**：
   ```text
   fn frame(events):
     apply events (基于最近一次 Accepted 的几何快照做命中测试;
                   分发过任意 Msg 或 on_host 返回 Some(msg) 即置 DIRTY_VIEW)
     if DIRTY_VIEW:
       DIRTY_LAYOUT |= true; DIRTY_PAINT |= true   // 必须级联；reconcile 若证实几何未变可收窄
       view(state) -> lower into single reusable FrameArena -> reconcile into single Scene
     if DIRTY_LAYOUT: layout(Scene)
     if DIRTY_LAYOUT || DIRTY_SCROLL || pointer moved:
       refresh hit-test (惯性滚动期抑制 hover)
       [M1.2] if StateMask changed: resolve(Scene); DIRTY_PAINT |= true
     if DIRTY_PAINT || DIRTY_SCROLL:
       encode(Scene) (每次编码递增单调 frame_id) -> res = submit_frame(win_id, packet)
       match res:
         Accepted    => 清除本次 DIRTY_PAINT / DIRTY_SCROLL；发布新 hit-test、标题栏拖拽区与 IME 快照
         Retry       => 保留脏位，不重跑 view/layout，不释放已 pin 槽；资源就绪或下次 vsync 从 Scene 重编码
                        (借用 packet 不可重发；窗口被遮挡时由宿主遮挡事件停表防空转)
         NeedFull    => 刷新单窗 viewport/scale，绝不重跑 view；仅 scale 变保 DIRTY_PAINT 重编码(不废 pt 排版)，
                        逻辑 pt 尺寸变再置 DIRTY_LAYOUT | DIRTY_PAINT
         NeedReshape => font_epoch++，通知共享旧代的全部窗口作废所有 shape_id (禁调 release_shape)，
                        文本节点置 DIRTY_LAYOUT | DIRTY_PAINT，重跑 TextLayoutPort+layout+encode(不跑 view、不重放事件)
   ```
   - **防双倍滚动惯性硬规则**：有 OS 原生 momentum 的平台（如 macOS 触控板 `momentum_phase != None`）只对 OS 滚轮事件直接积分，**禁止引擎叠加二次模拟惯性**；仅对无 OS momentum 的离散滚轮或非触控平台启用引擎惯性衰减，速度归零即停 DisplayLink（无常驻空转 Tick）。
2. **唯一瞬态身份 `StableId(idx : Int, gen : UInt)`**：
   - Reconciler 对齐 `FrameArena` 与单一保留 `Scene` 时产出带代际的 `StableId`，配合 `Scene.slot_gen` 做 O(1) 代际校验。Hover / Active / Focus / Scroll 全以 `StableId` 索引（M1.1 不引入 `GlobalKey` 与 `child_opt` 空槽补丁；有 key 按 key 匹配，无 key 按无 key 序列号匹配，滚动容器强制显式 key）。
   - M1.1 引擎内部即实现 `PointerDown / Move / Up / Cancel` 与按 `StableId` 的指针捕获，确保后台流触发状态帧时不丢失点击。
3. **C→MoonBit 二进制事件环记录格式（Little-Endian，M1.1 冻结，零空占位）**：
   每条记录为固定 **16 字节记录头** + 变长载荷（按 4 字节对齐）：
   - **记录头（16B）**：`0..2 u16 kind`，`2..4 u16 byte_len`（含头总字节长），`4..8 u32 window_id`，`8..16 u64 now_ns`。
   - **共用位表**：`modifiers : u16`（`bit0=Shift, bit1=Ctrl, bit2=Alt/Option, bit3=Meta/Cmd`）；UTF-16 区间中 `-1` 表示 `NSNotFound`。
   - **`kind = 1` (`Pointer`)**：`u32 seq_id`（供 `Cancel` 精确匹配捕获序列）、`u8 phase`（`0=Down, 1=Move, 2=Up, 3=Cancel`）、`u8 button`（`0=Primary, 1=Secondary, 2=Aux, 3=Back, 4=Forward`）、`u16 modifiers`、`f32 x_pt`、`f32 y_pt`。
   - **`kind = 2` (`Scroll`)**：`u8 phase`（`0=None, 1=Began, 2=Changed, 3=Ended, 4=Cancelled`）、`u8 momentum_phase`（`0=None, 1=Began, 2=Changed, 3=Ended`）、`u8 precise`（`0=Discrete, 1=Trackpad/Precise`）、`u8 reserved(0)`、`u16 modifiers`、`u16 pad(0)`、`f32 x_pt`、`f32 y_pt`、`f32 dx_pt`、`f32 dy_pt`。
   - **`kind = 3` (`Key`，M1.1 定形不消费、M1.2 消费 `chord`，根除 `bridge.m` 双派发)**：
     - 固定载荷：`u32 keycode`、`u16 modifiers`、`u8 phase`（`0=Down, 1=Up, 2=Repeat`）、`u8 flags`（`bit0 = composing_before`）、`u16 unmod_utf16_len`（不含修饰键的逻辑键码 UTF-16 码元数，与 `keycode`+`modifiers` 构成唯一 `chord`，无重复 `chars`/`phase`）、`u16 interp_count`。
     - 紧跟 `unmod_utf16_len × u16` 码元（对齐到 4B），再跟 `interp_count` 条变长 `KeyInterp` 子记录（每条以 `u16 tag, u16 sub_len` 开头）：
       - `tag = 0` (`InsertText`)：`i32 repl_start, i32 repl_len, u16 utf16_len, u16 pad(0)` + `u16[utf16_len]`。
       - `tag = 1` (`Selector`)：`u32 selector_id`（冻结码表：`1=MoveLeft, 2=MoveRight, 3=MoveUp, 4=MoveDown, 5=DeleteBackward, 6=DeleteForward, 7=InsertNewline, 8=InsertTab, 9=InsertBacktab, 10=CancelOperation, 11=MoveToBeginningOfLine, 12=MoveToEndOfLine`）。
       - `tag = 2` (`SetMarkedText`)：`i32 repl_start, i32 repl_len, i32 sel_start, i32 sel_len, u16 utf16_len, u16 clause_count` + `u16[utf16_len]`（对齐 4B）+ `clause_count × {u32 start, u32 len, u32 style}`。
       - `tag = 3` (`UnmarkText`)：无额外载荷。
     - Phase 1（M1.1/M1.2）冻结完整 `kind=3` 线缆信封与 `packages/nativebit/engine/events.mbt` 全量 `KeyInterp` 解码器，宿主 `keyDown:` 在 M1.1/M1.2 输出 `interp_count = 0`（供 M1.2 消费 `chord`）；Phase 2 接入 `TextInput` 与 `NSTextInputClient` 时在 `keyDown:` 内经 `interpretKeyEvents:` 捕获全部 IME 回调并打包进同一条 `kind=3` 记录，严禁拆发 `insertText` 与原始键。
   - **`kind = 4` (`HostSignal`)**：`u32 signal_kind`（`0=AppearanceChanged, 1=CloseRequested, 2=WindowOccluded, 3=WindowExposed, 4=ViewportChanged`）、`u32 arg0`、`f32 arg1`、`f32 arg2`。

---

## 3. Flexbox 布局模型与 `TextLayoutPort` 规范（`engine`）

### 3.1 Flexbox（M1.1 精简可验证子集）
- 统一 **`border-box`** 盒模型；M1.1 覆盖单行 `NoWrap`、`FlexDirection(Row|Column)`、`AlignItems(Start|Center|End|Stretch)`、`JustifyContent(Start|Center|End|SpaceBetween)`、`gap`、`padding`、`margin`、`border_width`、`Overflow(Visible|Clip)`（滚动作为带偏移的 Clip）。`SpaceAround`/`SpaceEvenly`、`Absolute`、`Baseline` 按需后续增量补齐。
- **坐标不变量**：`LayoutRect` 仅存相对坐标 `(x, y, w, h)` 与内容尺寸 `(content_w, content_h)`，不缓存展开绝对坐标；绝对坐标一律沿祖先链扣除滚动偏移现算，保证渲染、命中与后续 IME 共享唯一滚动真相源。
- **测量缓存**：M1.1 先采用量化 `(avail_w_q, avail_h_q)` 测量缓存（1/64 pt 量化），经 M1.1 5,000 节点全链路 P99 基准与深嵌套压测计数器实测后再决定槽数扩容（如 4-Slot）与尺寸边界剪枝投入，避免超前于测量调缓存。
- **边缘一致像素对齐**：编码期统一 `px0 = round(abs_x * scale)`、`px1 = round((abs_x + w) * scale)`、`pw = px1 - px0`。

### 3.2 `TextLayoutPort` 双实现（替代旧三段式与断行前 BiDi）
彻底删除不可行的“Stage 1 断行前 BiDi”与自研 CJK 禁则贪心断行，统一为极窄 `TextLayoutPort` 双实现：
1. **macOS 真机实现（选项 A，宿主逻辑 `pt` 整段排版）**：
   - 入参：借用 UTF-16 段落（仅当次调用有效、宿主不得留存）+ 逻辑 `pt` 样式 + `max_w_pt : Float`（**不含 `scale`**）。
   - 宿主以 CoreText（`CTTypesetter` / `CTLine`）完成整段断行与排版，返回宿主持有的 `shape_id`、`font_epoch`、整体尺寸 `(w_pt, h_pt)`、视觉行列表（每行 `ascent/descent/leading`、基线偏移、行范围）及簇↔UTF-16 映射（供 Phase 2 IME 与选区直接复用）。
   - **缓存与 Live Resize**：逻辑排版缓存键不含 `scale`（跨屏零重整形）；Live Resize 拖拽期间的中间宽度直排不写缓存，仅缓存稳定宽度。
   - **透明 ASCII 等宽快路径（严格推迟至 Phase 2）**：M1.1/M1.2 保持单一 CoreText 路径；Phase 2 代码/日志纵切时仅在 profile 证实整形为热点后启用，强制守卫水平 LTR、可打印 ASCII (`0x20..0x7E`)、单解析字体覆盖全部 95 字符、显式关闭 `liga`/`calt`、零字距、键含 `(resolved_font, size_pt, traits/变体轴, font_epoch)`，并以差分测试强制断言与 `CTLine` 逐字节一致。
2. **纯 MoonBit 确定性桩（`DeterministicMetricsShaper`，M1.1 内置 ~150 行）**：
   - 服务 `moon test --target all`（含 `wasm-gc`）与 Linux CI 的 `dump_tree` 布局回归；每独立用例 `shape_id` 从 `1` 顺序分配；明确标为 Tier 0/1 逻辑近似，不冒充原生 CoreText 排版，且 **macOS CoreText `dump_tree` 黄金文件与 Linux/`wasm-gc` 确定性桩黄金文件严格隔离，禁止跨引擎逐 bit 比对 rect**。
3. **宿主封闭双图集（R8 灰度 + BGRA8 彩色）**：
   - 零裸 UV 出宿主；`shape_id` 在布局强持有期禁止压力淘汰，仅在核心显式 `release_shape`、`font_epoch` 变更或宿主整表重置（经 `NeedReshape`）时失效，禁止静默复用旧 ID。

---

## 4. 保画序命令流 v1 与 GPU 资源所有权（`engine` ↔ `platform/macos`）

### 4.1 Direct-to-Drawable 基线与 `Submission` 查槽即 Pin
- **默认基线**：Direct-to-Drawable 保画序整帧回放；提交返回 `SubmitResult(Accepted | Retry | NeedFull | NeedReshape)`。
- **上传与资源寿命硬不变量**：
  - 废除 `bridge.m` 的 `setVertexBytes`（规避 Metal 4KB / 64 Quad 上限），改用按命令缓冲完成回收的 `MTLBuffer` 上传槽（3 槽环为默认策略，满槽返回 `Retry`）。
  - 每次绘制与同进程 `--snap` 创建宿主私有 **`Submission`**，对目标纹理、上传槽及所有引用的图集页/槽**从查槽命中或分配起即 pin**，编码放弃立即解 pin，commit 后在 CB 完成回调释放；新增图集像素经有序 staging blit 在 draw 前写入（禁止对活跃图集用无 CB 保护的 `replaceRegion`）；单窗跨屏目标参数失配仅令该窗返回 `NeedFull`，绝不清共享字体页。
  - 严禁主线程逐帧 `waitUntilCompleted`（仅在 macOS Live Resize 启用 `CAMetalLayer.presentsWithTransaction` 期间，允许在释放宿主锁后调用非 GPU 阻塞的 `waitUntilScheduled` + `[drawable present]` 以与 CoreAnimation 窗口帧事务原子同步）；被遮挡窗口取 drawable 先于进入共享图集临界区。

### 4.2 命令流 v1 二进制布局（Little-Endian，Version = 1）

```text
+-------------------------------------------------------------------+
| FrameHeader (64 bytes, Little-Endian, cache-line aligned)         |
+-------------------------------------------------------------------+
| CommandStream: Fixed 32-byte Ordered Opcodes                      |
|   PushClip / PopClip / DrawQuadRange / DrawShape                  |
+-------------------------------------------------------------------+
| (Padding to 16-byte alignment)                                    |
+-------------------------------------------------------------------+
| QuadPayload: NbQuad[] (64 bytes × quad_count)                     |
+-------------------------------------------------------------------+
| [Phase 2 Optional] AuxPayload (aux_offset, aux_bytes; v1 = 0)     |
+-------------------------------------------------------------------+
```

#### ① `FrameHeader`（64 字节，缓存行对齐）
| 偏移 | 类型 | 字段 | 说明 |
| :--- | :--- | :--- | :--- |
| `0..4` | `u32` | `magic` | **`0x5046424E`**（小端线上字节 `"NBFP"`） |
| `4..6` | `u16` | `version` | `1` |
| `6..8` | `u16` | `flags` | `bit0 = FULL_CLEAR`；`bit1 = COLOR_SPACE_P3`（Phase 1 固定 `0` = sRGB） |
| `8..12` | `u32` | `frame_id` | 每次编码单调递增帧号 |
| `12..16` | `u32` | `clear_rgba` | 背景清屏色（sRGB 直线 RGBA8） |
| `16..24` | `u32, u32` | `viewport_w_px`, `viewport_h_px` | 物理分辨率 |
| `24..28` | `f32` | `scale_factor` | Backing scale（如 `2.0`） |
| `28..32` | `u32` | `cmd_count` | 有序 opcode 条数 |
| `32..36` | `u32` | `quad_count` | `NbQuad` 实例总数 |
| `36..40` | `u32` | `cmd_offset` | 命令流字节偏移（`64`） |
| `40..44` | `u32` | `quad_offset` | 16 字节对齐的 `NbQuad` 偏移 |
| `44..48` | `u32` | `total_bytes` | 全包总字节长（后端强校验防截断） |
| `48..52` | `u32` | `aux_offset` | 辅助数据段偏移（v1 固定 `0`；Phase 2 承接多 Span 颜色表等，免升主版本） |
| `52..56` | `u32` | `aux_bytes` | 辅助数据段字节长（v1 固定 `0`） |
| `56..64` | `u8[8]` | `reserved` | 必须清零 |

#### ② 严格保画序 Opcode（每条定长 32 字节，Little-Endian，未用字节严格清零）
统一 `0..4 : u32 tag`：

| `tag` | 名称 | 精确字节偏移（`4..32`） | 语义与硬约束 |
| :--- | :--- | :--- | :--- |
| `0` | `PushClip` | `4..8 i32 x_px`, `8..12 i32 y_px`, `12..16 i32 w_px`, `16..20 i32 h_px`, `20..24 u32 clip_idx`, `24..32 zero` | 压入轴对齐屏幕像素裁剪矩形并与栈顶求交（滚动偏移已烘焙）；`clip_idx` 在 v1 固定 `0`（Phase 2 圆角预留）。**空交集（`w<=0 \|\| h<=0`）必须压入空裁剪条目并跳过绘制直至对应 `PopClip`**，严禁丢弃；栈溢出显式报错。 |
| `1` | `PopClip` | `4..32 zero` | 弹出栈顶裁剪矩形（对 Quad 与文字同栈生效）。 |
| `2` | `DrawQuadRange` | `4..8 u32 first_quad`, `8..12 u32 quad_count`, `12..32 zero` | 按顺序绘制 `QuadPayload[first_quad .. first_quad + quad_count]`。 |
| `3` | `DrawShape` | `4..8 u32 shape_id`, `8..12 u32 line_start`, `12..16 u32 line_count`, `16..20 f32 origin_x_px`, `20..24 f32 origin_y_px`, `24..28 u32 color_rgba`, `28..30 u16 opacity_unorm16`, `30..32 u16 zoom_f16` | 按视觉行切片绘制宿主缓存的文字（原点独立于 shape，滚动仅改 `origin`）。`opacity_unorm16`（`65535=1.0`）独立承载节点线性不透明度；`zoom_f16` 是在 `scale_factor` 之上再乘的文字缩放，正的规格化 binary16，`0` 表示 `1`，其余取值拒收。缩放只改字形和基线的像素大小，不重新整形，需要对齐的矩形按 `shape_zoom` 返回的值缩放。**M1.1 单色每行一次 `DrawShape`，颜色永不进入 shape 键**；Phase 2 多 Span 富文本通过 `FrameHeader.aux_offset`/`aux_bytes`（或 `op4 DrawShapeSpans`）传递 UTF-16 簇→颜色表，绝不按 span 切碎重整形以保护跨色连字。 |

#### ③ `NbQuad`（64 字节统一单 Quad，零扩容解决半透明外影透底）
| 偏移 | 类型 | 字段 | 说明 |
| :--- | :--- | :--- | :--- |
| `0..16` | `f32 × 4` | `x, y, w, h` | **原始主体**物理像素矩形（严禁预先平移，保留完整遮挡几何） |
| `16..32` | `f32 × 4` | `r_tl, r_tr, r_br, r_bl` | 物理像素四角半径 |
| `32..40` | `u32, u32` | `fill_rgba`, `border_rgba` | sRGB 直线 RGBA8（编码期已将节点线性 `opacity` 乘入 A 通道） |
| `40..48` | `f32, f32` | `border_width`, `shadow_blur` | 物理像素描边宽 / 外阴影高斯标准差 **`σ`（px）**（`σ=0` 支持锐利偏移影） |
| `48..52` | `u32` | `shadow_rgba` | 外阴影颜色（编码期已乘节点线性 `opacity`；`alpha == 0` 时跳过二次 SDF） |
| `52..56` | `f32` | `shadow_offset_y` (`dy`) | 外阴影物理像素纵向偏移 |
| `56..60` | `f32` | `shadow_offset_x` (`dx`) | 外阴影物理像素横向偏移 |
| `60..64` | `u32` | `reserved` | **保留置 `0`**（无需 `SHADOW_ONLY` 位：`fill.a==0 && border.a==0` 自然等价纯画内扣外影） |

- **非对称顶点包围盒与 `blur==0` 防护（CPU/GPU 同源公式，严禁改写主体 `rect`）**：
  - 顶点展开矩形 = 主体 `rect ± 1px` 与平移主体 `(rect + (dx, dy)) ± pad` 的**非对称并集**：
    - `shadow_rgba.a == 0`：仅主体外扩 `1px`，片元跳过阴影 SDF；
    - `shadow_rgba.a > 0 && σ == 0`（锐影）：`pad = 1px`，片元着色器**禁止调用 `smoothstep(0.0, 0.0, sd)`（MSL 未定义行为）**，必须显式分支走 `smoothstep(-0.5, 0.5, sd)`；
    - `shadow_rgba.a > 0 && σ > 0`：取 **`pad = ceil(3.0 * σ) + 1`**，阴影高斯衰减核支撑域须与此一致（避免 `2.5σ` 处约 `4.4%` 残余在浅底形成可见裁边）。
  - `engine` 计算绘制/脏区边界必须使用上述同一物理像素公式；CPU 剔除全透明 Quad 时**必须豁免 `shadow_rgba.a > 0` 的纯影 Quad**。
- **单片元混合语义**：按主体圆角几何覆盖 `body_cov` 分割预乘贡献——外影仅在主体外部按 `(1 - body_cov)` 生效并与主体在同一次片元混合内合成，彻底消除半透明卡片透影与双次 AA 衰减；双层 macOS 阴影时主 key 影放主体 Quad，极淡宽模糊 ambient 次影可选底层额外发一张 `fill.a==0 && border.a==0` Quad；焦点 `outline` 直接发一张已外扩且 `fill.a==0 && shadow.a==0` 的普通描边 Quad（按内外覆盖差绘制）。

---

## 5. 分里程碑验收门禁（M1.1 → M1.2）

### M1.1 退出门禁（极简绿灯验证核，2~3 周）
1. **ARC 静态库门禁**：可执行包 `cc-link-flags` 链接独立 `-fobjc-arc` 编译的 `libnb_host_macos.a`，冒烟测试断言 `nb_host_arc() == 1`。
2. **双目标零警告门禁**：`element` 与 `engine` 通过 `moon check --deny-warn` 与 `moon test --target all`（含 `wasm-gc`），并通过 `.mbti` 核对 3 条 RC 规则。
3. **5,001 节点全链路回归门禁**：`packages/nativebit/platform/macos/metal_tests/host_gates_wbtest.mbt` 常驻遍历保留场景树断言节点总数为 `5001`、完整 `view → lower → reconcile → layout → encode` 热更新单次调试态采样耗时 `< 2000ms`，且视口裁剪后单帧命令包字节长严格落在 `(64, 65536)` 区间（注：开发期本机 `--release` P99 与独立基准非仓库常驻 CI 门禁）。
4. **图形与文本质量验收**：64B 单 Quad 测 1x/2x、透明/半透明/不透明主体、正负 `dx/dy` 与 `blur=0`（中心像素等于无影参照、外侧有影）；`packages/nativebit/platform/macos/metal_tests/host_gates_wbtest.mbt` 常驻断言线性色彩管线下浅底（`#F1F5F9` + 深色墨迹，Stem Darkening）与深底（`#0F172A` + 浅色墨迹）2x CJK 实际 Metal 渲染有效墨迹像素均 `> 800` 且浅/深墨迹比落在 `(0.65, 1.45)`（注：与 AppKit 的人工视觉对照非仓库常驻 CI 门禁）。
5. **纯逻辑确定性**：同一组 `HostEvent` 两次运行 `dump_tree` 输出逐字节相同；Demo 展示可滚动卡片列表、中英 Emoji 与点击状态切换，无 `waitUntilCompleted` 阻塞、无非受控回调同步重入。

### M1.2 退出门禁（交互骨架与 v1 冻结，2~3 周）
1. **交互核验证**：纯值 `PaintPatch`（`.state` + 3 项语法糖）驱动瞬时 `StateMask`（Hover 祖先链 / Active / FocusVisible / Disabled 优先级与门控，零 `view` 重跑）、单一 `focused` `StableId` + 非布局 `outline` Quad、Tab 消费复合 `HostEvent::Key.chord`、可选 `on_scroll_settled`。
2. **v1 协议冻结硬门禁（双比例 1x/2x + 强制驱逐）**：`packages/nativebit/platform/macos/metal_tests/host_gates_wbtest.mbt` 常驻验证同一共享 `AppContext` 下并发 1x/2x 双离屏目标（带中英/Emoji 文字与焦点环），在 128×128 两页小图集强制 LRU 驱逐并穿插同进程 `--snap` 离屏目标与在途销毁，经单次 Blit 全帧读回逐像素（100% `step=1`）验证与独立基线 0 差异、单目标 `NeedFull` 不递增共享 `font_epoch` 且不清共享字体页（无头 CI 覆盖离屏双比例与 `MTL_DEBUG_LAYER=1` 校验；真实双 `NSWindow` 关窗交互为人工验证项，不在仓库常驻测试内）。
