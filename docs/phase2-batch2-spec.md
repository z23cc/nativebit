# NativeBit Phase 2 · 组件、动画与渲染扩展

本文保留 P2.5–P2.11 的 v2 设计。基线为[第一批](phase2-spec.md)的 `5711a01` 和 macOS 27.0.1 上的 F3 探针 `7222004`。各波次的函数数和体积记录对应当时的构建。现行[预览器预算](../README.mbt.md#web-size-budgets)同时限制未压缩字节数、定义函数数和导入数。

查找可用控件时，请对照 [base 公共接口](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/pkg.generated.mbti)、[Gallery 键盘交互](../README.mbt.md#component-gallery)、[Phase 6 组件表](phase6.md#60-组件)和 [Phase 7 主题与控件](phase7.md#72-主题与控件)。编辑器的等宽样式、UTF-16 着色区间和 JSON 诊断见[代码排版](phase7.md#73-代码排版与-json)。

> **核心铁律（与 `docs/architecture.md` 保持一致）**：
> - **RC 三原则（R1/R2/R3）零退让**：`engine` 永远零闭包/零 trait object、零 `Msg` 泛型、仅整数/标量/句柄；`packages/nativebit/engine/pkg.generated.mbti` 持续作为 CI 门禁。
> - **纯 MoonBit 四后端同构**：`engine`、`element`、`base`（新增）全部零原生依赖、零 `@async`、零 `native-stub`/`cc-link-flags`/`cc-flags`/`stub-cc-flags`，在 `ubuntu / macos / windows` × `wasm / wasm-gc / js / native` 全量通过。
> - **NBFP v1 主包零破坏**：`frame_version = 1`、magic `0x5046424E`、opcode `0..3` 与 64B `NbQuad` stride 保持兼容；现有 Metal 校验器（`nb_metal_renderer.m:337–414`）严查 `flags`/`cmd_offset`/`quad_offset`/`total_bytes`、`PushClip.w5 == 0`、未用命令字为 0、未知 tag 与 `quad.reserved == 0`，因此不得向旧 v1 主包塞入非零 `clip_idx` 或尾表。
> - **分波推进、拒绝膨胀**：严格按 **Wave 1（验证金字塔与体积锁 P2.5–P2.6）→ Wave 2（焦点/键位、有序 Overlay、Theme/PersistSlice、`base/` 六原语 P2.7–P2.9）→ Wave 3（闭式弹簧与协商渲染扩展 P2.10–P2.11）** 逐批交付；触控板橡皮筋与 ASCII 快路径列为 **按需门控项（Gate-Driven Optional）**，有实测依据或明确需求才开启。

---

## 1. Wave 1 · Tier 0/1 验证金字塔与 `<100KB wasm-gc` 预览器（P2.5–P2.6）

### 1.1 NBFP v1 对称编解码（`packages/nativebit/engine/packet.mbt`）
现有仓库仅有 `PacketEncoder`，无对称解码器。P2.5 补充 `decode_packet(Bytes) -> Result[DecodedPacket, PacketDecodeError]` 与原样写回函数 `encode_decoded(DecodedPacket) -> Bytes`：
- **精确布局等式（与 `PacketEncoder::finish()` `packages/nativebit/engine/packet.mbt:347-376` 及 `nb_metal_renderer.m:337-414` 对齐）**：
  - `magic == 0x5046424E`、`version == 1`、`flags <= 1`（`PacketEncoder::finish()` 产出 `flags == 1`，`DecodedPacket` 保留该值以便 `encode_decoded` 原样写回）。
  - `cmd_offset == 64`；每条命令 32B；**`quad_offset == (64 + cmd_count * 32 + 15) & ~15`**（16B 对齐；例如奇数条命令 `cmd_count = 1` 时 `quad_offset = 96`）；每个 `NbQuad` stride 为 **64B**（非 `quad_offset` 64B 对齐）；`total_bytes == quad_offset + quad_count * 64 == bytes.length()`；所有偏移与乘法使用宽整数防溢出。
  - `aux_offset == 0`、`aux_bytes == 0`、Header `reserved[56..64]` 与任何间隙填充字节全为 0。
  - 命令校验：`PushClip` 要求 `w5(clip_idx) == 0 && w6 == 0 && w7 == 0`；`PopClip` 要求 `w1..w7 == 0`；`DrawQuadRange` 要求 `w3..w7 == 0` 且所有 `DrawQuadRange` 按序、互不重叠、恰好覆盖 `[0, quad_count)`；`DrawShape`（`w4=origin_x, w5=origin_y, w6=color, w7=opacity_u16 | (zoom_f16 << 16)`）要求高 16 位的文字缩放为 `0` 或正的规格化 binary16，且 `origin_x/origin_y` 有限。
  - Quad 校验：每个 `NbQuad` 所有 `f32` 字段严格 `is_finite()`（比 Metal 仅查 reserved/origin 更严是有意收紧），`reserved == 0`。
- **无损往返门禁（保留 `-0.0` 符号位）**：
  - `encode_decoded` 直接按 `DecodedPacket` 字段序列化，**不得**重走 `PacketEncoder::push_quad/push_clip`（避免重跑 sanitize/opacity/clip-intersect/合批掩盖解码差异），并逐 bit 保留 `-0.0` 符号位（不折叠负零）。
  - 对代表性帧与带 `-0.0` 边界帧执行 `encode → decode_packet → encode_decoded`，输出字节逐字节相等，四后端必过；手写篡改包（截断、空洞 `quad_offset`、非零保留字、NaN/Inf、错序/重叠 `DrawQuadRange`）必须返回对应错误码。

### 1.2 六项物理不变量审计（`packages/nativebit/engine/audit.mbt`）
零原生、不依赖 `element`。
- **同帧 `Accepted` 强绑定**：`element::Runtime` 在帧 `Accepted` 时持有不可别名修改的私有快照 `last_accepted_packet`；`Scene` 记录 `accepted_frame_id` 及「自上次 Accepted 后是否发生几何/焦点/字形失效变更」标记（`reconcile`/`layout`/`set_layout_rect`/实际滚动/`set_focused` 换焦/`NeedReshape`）。`audit()` 先验证 `packet.header.frame_id == scene.accepted_frame_id` 且 `Scene` 未在 Accepted 后被改写，否则返回 `NotApplicable(Stale)`——绝不拿 Retry 后的候选 `Scene` 与旧包混拼。
- 输出结构化 `AuditReport`（区分 `Hard` 阻断、`Warn` 告警与 `NotApplicable`）：

| # | 检查项 | 级别 | 冻结规则 |
|---|---|---|---|
| 1 | 裁剪栈完整性 | Hard | 解码端对外来/成品字节的独立护栏（即使编码器自身已用 `empty_clip_depth` 抑制）：独立重算裁剪栈交集，验证 `PushClip`/`PopClip` 严格平衡、深度 `<= max_clip_depth (64)`、空裁剪交集内无 `DrawQuadRange` 或 `DrawShape`；负样本由手写篡改包验证。 |
| 2 | 零尺寸可点与同层重叠 | Warn / Hard | 交互节点（排除 `disabled` 与纯滚动容器）若 `w <= 0 || h <= 0` 报 **Warn**，仅当该节点同时为 `focused_id` 时升级为 **Hard**。重叠检查仅对比 `accepted_hits` 内**同一 layer** 中互不为祖先的节点、且使用裁剪后 `rect ∩ clip` 严格正面积交集（避免可滚容器内行与容器外兄弟误报），相交报 **Warn**（条目 `> 2000` 时切扫描线）。 |
| 3 | 文字溢出 | Warn | 仅查 `Overflow::Visible` 文本节点，直接读取 layout 已写出的 `content_w > w + ε || content_h > h + ε`（覆盖横/纵溢出，绝不用确定性 shaper 重排 CoreText 节点）；排除 `ctrl_editable_text`（单行可滚输入框本就横向溢出），跳过 `font_epoch` 不一致节点；**仅当溢出区域与继承裁剪矩形交集面积为正时**报 **Warn**（避免被 Clip 祖先故意截断的文字误报）。 |
| 4 | 焦点有效性 | Hard / Warn | `focused_id` 槽位代际失效、已被禁用或不再可聚焦报 **Hard**；合法聚焦节点的布局 `abs_rect`（非 caret）与视口不相交（如被滚轮滚出可滚容器或缩窗）报 **Warn**。 |
| 5 | Overlay 穿透 | NotApplicable → Hard | **P2.5–P2.7 固定返回 `NotApplicable`**（由专用回归测试 `audit_overlay_not_applicable_before_p28` 锁死，严禁伪造通过）；**P2.8 落地后切换为双路真实 Hard 检查**（均排除 `Exiting` 层）：(a) 按 layer 标志独立重算 `inert_floor` 并断言 `accepted_hits` 中无 `idx < inert_floor` 条目；(b) 若存在活跃 modal 且 `focused_id` 存在，断言 `focused_id` 位于最顶层活跃 modal 的子树内（封堵键盘穿透）。 |
| 6 | NaN / Inf / 包结构合法性 | Hard | 复用 `decode_packet` 全量结构与有限浮点校验；纯 MoonBit 下 `shape_id` 是否存于宿主图集显式记为 `NotApplicable`。 |

*(P2.10 联动约束：存在活跃弹簧通道的节点在动画期间跳过几何/重叠误报校验，待收敛帧 `Accepted` 后恢复全检。)*

### 1.3 零 GPU 确定性 SVG 导出（`packages/nativebit/engine/svg.mbt`）
- 纯函数 `nbfp_to_svg(Bytes) -> String`，仅依赖 `decode_packet` 结果，零原生依赖。
- **物理像素与 `DrawShape` 事实**：NBFP v1 字节流中的坐标为**物理像素 `f32`**（非 pt），且 `DrawShape`（`packages/nativebit/engine/packet.mbt:396`）仅携带 `(shape_id, origin_x, origin_y, color, first_line, line_count)`、**不含 bounding box**。因此仅凭 `Bytes` 时 `DrawShape` 导出为带 `data-shape`、`data-first-line`、`data-line-count` 及 `(origin_x, origin_y)` 锚点的逻辑占位元素（需要显示包围盒时另由可选同帧布局元数据辅助，不改变 `nbfp_to_svg(Bytes)` 签名）。
- **单一确定性跨后端格式（冻结唯一算法，零 `Float::to_string` 依赖）**：
  - 所有几何坐标通过纯整数位解析自 `f32.reinterpret_as_uint()` 生成规范数值字符串，并在每个图元附带 8 位小写十六进制 IEEE-754 位型摘要（如 `-0.0` 恒为 `80000000`），避免大坐标/负零/平台浮点格式化漂移。
  - 映射规则：`PushClip`/`PopClip` → 嵌套 `<clipPath>`；`DrawQuadRange` → 四角同半径输出 `<rect rx=...>`，非对称圆角固定采用顺时针绝对命令模板 `M x0+r0,y0 L x1-r1,y0 A r1,r1 0 0 1 x1,y0+r1 L x1,y1-r2 A r2,r2 0 0 1 x1-r2,y1 L x0+r3,y1 A r3,r3 0 0 1 x0,y1-r3 L x0,y0+r0 A r0,r0 0 0 1 x0+r0,y0 Z`。
  - 四后端（`wasm`/`wasm-gc`/`js`/`native`）对同一 NBFP 字节输出的 SVG 字符串哈希逐字节一致。

### 1.4 交互式行协议求值器（`--agent-stdio` 核心，`element/agent_stdio.mbt`）
由于 `moonbitlang/core` 无同步 `read_line`（`stdin` 仅暴露 `@async` 且 `fd()` 在 `wasm-gc`/`js` 不可用），且 `engine` 遵循 R2 禁止持有 `Runtime[State, Msg]`：
- 在 `element` 中提供**有状态、纯数据**的 `AgentCursor`（零闭包，不进 `engine`），保存当前未提交帧的 `has_open_frame`、`now_ns`、待执行 `ops`、待发 `events`、`has_paste`、`has_in_ring`，以及求值函数 `eval_agent_line(rt, cursor, line) -> String`（不碰 JSON、不引入 `@async`、不触碰 OS stdin）。
- **与 `compile_script` 严格一致的攒帧语义**：
  - 非查询行沿用 `compile_script` 语法与校验（含 `OutOfBandAfterInRing`）：遇到新 `frame <ns>` 先把上一未提交帧按「先 ops、再一次 `frame_with_host`」冲刷提交，再开启新帧；事件/操作行追加到当前帧并返回单行 `ok`。
  - 新增 `commit` / `flush` 显式冲刷当前未提交帧；`query dump` / `query audit` / `query svg` 先自动冲刷未提交帧（等价 EOF），再读取**最近一次 `Accepted` 帧**（绑定 `last_accepted_packet`）返回单行结果（多行沿用 `dump_tree` 的 `\n` 转义）。
  - 所有错误统一返回单行 `err <reason>`，且不破坏之前已 `Accepted` 的帧状态。
- 四后端测试直接向 `eval_agent_line` 喂入字符串数组验证；native 可执行程序若需阻塞 REPL，仅在可执行包内挂薄 `fgets` 壳，绝不进入 `engine` / `element` / `platform/macos`。

### 1.5 `<100KB wasm-gc` 浏览器预览器（`examples/web_preview`，P2.6）
- **最小依赖约束**：独立包 `examples/web_preview`，`supported_targets` 包含 `wasm-gc`；`import` **仅允许根包（`z23cc/nativebit`）与 `engine`（`z23cc/nativebit/engine`）**，严禁导入 `element`、`base`、`platform/macos` 或 `@async`。
- **单写者事件环（严禁在 JS 重写第二套编码器）**：同目录零 CDN 单文件 HTML 通过 Canvas2D 解释 NBFP v1 tag `0..3`；浏览器收到 Pointer/Scroll/Key 后**仅向 wasm 导出函数传入标量参数**（如 `nb_web_push_pointer(x, y, phase, btn)` / `nb_web_push_scroll(...)` / `nb_web_push_key(...)` / `nb_web_frame(now_ns, vw, vh, scale)`），由 wasm 侧调用唯一真源 `engine::encode_event_ring` 组装事件环并推进 `Scene`。内嵌 JS 胶水不计入 `.wasm` 体积。
- **硬体积门禁**：**未压缩** `.wasm` 产物严格 `< 102400` 字节（100 KiB，不以 gzip 替代）。
  - *待实测说明*：当前尚未编译最小 `examples/web_preview` 产物，首次在 P2.6 实测；若超出 100 KiB 必须裁剪示例场景或排查无用依赖，**禁止放宽预算或反向引入 `element`**。
- **CI 增量（`core-check` 仅 `matrix.os == 'ubuntu-latest'`）**：
  1. `moon build --target wasm-gc --release --strip examples/web_preview` 并校验未压缩 `.wasm < 102400` 字节；
  2. 解析 `examples/web_preview/moon.pkg` 的 `import` 块（跳过 `//` 注释），严格白名单仅允许根包与 `engine`；
  3. 解析 `packages/nativebit/engine/moon.pkg`、`element/moon.pkg`（以及 P2.9 后的 `base/moon.pkg`），跳过 `//` 注释后禁止出现 `native-stub`、`cc-link-flags`、`cc-flags`、`stub-cc-flags`。

---

## 2. Wave 2 · 焦点/键位、有序 Overlay 栈、Theme/PersistSlice 与 `base/`（P2.7–P2.9）

### 2.1 编码前现状事实与源头修法（基线 `7222004`）
| 编号 | 代码事实 / 实测结论 | 影响与源头修法 |
|---|---|---|
| **F1** | `element/runtime.mbt:1188-1194`（仅在 **`interps` 非空**分支执行）：`!tab_passthrough` 导致 `text_edit` 返回 `false`（未消费）的 selector（如无选区时的 `sel_cancel_operation`，见 `text_edit.mbt:983-987`）仍被强制标记 `consumed = true`。 | 文本框聚焦且无选区时 Esc/`Cmd+.` 无法冒泡至 Overlay Dismiss。**源头修法**：在 `interps` 非空分支，仅当同时满足「全部 `interps` 均为 selector 且均未被 `text_edit` 消费、无 IME 变更、非 synthetic、键前非 `composing_before`、键后无 marked 文本」时放行冒泡；其余保持 consumed。 |
| **F2** | `packages/nativebit/engine/text_edit.mbt:983-988, 1001-1019` 单行输入框把 `moveUp:`/`moveDown:` 消费为行首/行尾移动。 | Command Palette / Combobox 无法用 Up/Down 或 `Ctrl+N/P` 切换候选项。**源头修法**：在 L1 内部引入 **L1a** 分流（见 §2.2）。 |
| **F3** | **已实测（macOS 27.0.1 AppKit + Carbon TIS 探针）**，对应 **`interps` 为空**分支（`element/runtime.mbt:1195-1244`）：① 所有字母/数字/Return/Esc 的 `Cmd+*` 键及西里尔 `Cmd+с/л` 经 `interpretKeyEvents:` 仅触发 `noop:`，`nb_window_macos.m` 输出 `interps == []`；② 例外：`Cmd+.` 触发 `cancelOperation:`（code 10），`Cmd+Left/Right/Backspace` 触发 `Sel(11/12/19)`，`Opt+字母` 触发 `insertText`（`Opt+A → "å"`），`Ctrl+N/P` 触发 `Sel(4/3)`，`PageUp/PageDown` 映射到 `0`（`interps == []`）；③ `NSEvent.charactersIgnoringModifiers` 会应用 Shift（`Cmd+Shift+1 → "!"`）且忽略 Command（`Greek`/`Hebrew` `vk=12(Q)` 为 ASCII `";"`/`"/"`，`DVORAK-QWERTYCMD` 为 `"'"`）；而 macOS 原生 `uchr` 在 `cmdKey` 层已将 `Russian`/`RussianWin`/`Greek`/`Hebrew`/`Arabic`/`DVORAK-QWERTYCMD` 全部映射为拉丁 ASCII；④ `NSEvent.h:366-371` 明示 `charactersByApplyingModifiers:` 依当前输入源与 `keyCode` 重译、不改变 dead-key 状态且**可返回 `nil`**。 | **P2.7 冻结源头修法（分离 `wireChars` 回退与关闭授权）**：① 新增单一辅助函数 `nb_key_base_chars(event, mods, &translatedCommandQ)`，每个真实 `keyDown:`/`Repeat`/`keyUp:` 仅调用一次 `[event charactersByApplyingModifiers:(mods & 8U) ? NSEventModifierFlagCommand : 0]`（IME `interpretKeyEvents:` 始终使用原 `NSEvent`）；② `wireChars` 取「非空重译 → `charactersIgnoringModifiers` → `@""`」，并统一裁成 **1024 UTF-16 代理对安全前缀** 复用于预算、inline/spill、无 IME 分支与 `keyUp:`（合成 IME-only 保持 `@""`）；③ `translatedCommandQ` **仅**在 `(mods & 8U) != 0` 且原始未截断重译串恰好为单字符 ASCII `'q'`/`'Q'` 时为真（绝不从 fallback 或物理 `keyCode == 12` 推断），`keyDown:` 仅在 `mods == 8U && translatedCommandQ` 时非 repeat 发 `CloseRequested`、repeat 消费不重发；④ 符号快捷键以布局基键 + 独立 Shift 位表达（`nil` 回退时 `Cmd+Shift+.` 降级为 `'>'`，仍不冒充 `Cmd+.`），宿主改动必须与 `normalize_chord` 同批合入。 |
| **F4** | `packages/nativebit/engine/frame_arena.mbt:968-978` reconcile 将新旧树 root 槽位直接对齐。 | 若仅在打开 Overlay 时才包装 root，主树会整棵重挂，丢失 `StableId`/IME/滚动。**源头修法**：常驻栈根 `layer_stack(main, layers)`。 |

### 2.2 `focus_scope` / `focus_group` / `keymap` 稀疏列与仲裁链（P2.7，三模型评审冻结版）
- **`engine` 严格纯整数扩展与 `<100KB wasm-gc` DCE 护栏（守死 R1/R2/R3）**：
  - 平行整数稀疏列（零 `Map`、零闭包、零 `Msg`）：`focus_scope_flags`（`Trap` / `Restore` / `AutoFocus` / `Dismissible`）、`focus_group_mode / axis / last`（Roving 组上次停靠点）、`keymap_start / keymap_len` 指向连续 `(chord : UInt32, command_id : UInt32)` 池。
  - **两级 `accepted_keymap` 快照**（不复用裁剪空子树的 `accepted_hits`）：
    - `AcceptedKeymapNode { id, parent_entry, action_scope, action_slot, scope_flags, bind_start, bind_len }` + 扁平深拷贝 `acc_binds : Array[(UInt32, UInt32)]` + 槽位索引表 `acc_entry_of_slot` / `acc_gen_of_slot`（支持从 `focused_node` 做 `O(1)` 代次查找，并让无绑定但带 Trap/Dismissible 标志的容器参与冒泡）。
    - **wasm-gc DCE 硬隔离**：`Scene::publish_accepted_keymap()`、`Scene::apply_tab_in_scope()`、`Scene::apply_roving_arrow()`、`Scene::settle_focus_scopes()` 与独立 `normalize_chord()` 放在 `packages/nativebit/engine/focus_scope.mbt`，**仅由 `element::Runtime` 调用**；不进入 `examples/web_preview` 强引用的 `publish_accepted_snapshot` / `apply_key` 热路径，保证 `web_preview.wasm` 持续 `< 102400B`。
  - **`ActionEntry` 与点击隔离（`element/element.mbt`）**：`ActionEntry.command : ((UInt32) -> Msg)?` 与 `ActionEntry.dismiss : Msg?` 严格留在 `element` 的每帧 `ActionTable`；`lower_node` 改为 **`click is None && text_input is None` 即置 `ctrl_scroll_only`**，确保仅挂 keymap / focus_scope 的容器绝不吞掉点击与悬停。
  - **冻结 `normalize_chord(keycode, mods, unmod_chars) -> UInt32` 位布局**：
    - `bits 0..3 = mods & 0xFU`；`bits 4..7 = tag (0 NONE / 1 CHAR / 2 KEY)`；`bits 8..31 = payload`；`0U` 永不匹配。
    - 分类顺序：① 合成键 `0xFFFFFFFFU → 0U`；② 功能键白名单（`Esc 53, Tab 48, Return 36/76→36, Delete 51, FwdDel 117, Left/Right/Down/Up 123..126, Home 115, End 119, PageUp 116, PageDown 121, F1..F12`）→ `KEY`；③ 单 UTF-16 码元且 `0x21..0x7E` → `CHAR`（ASCII `A-Z` 折小写 `+32`）；④ 其余（非拉丁/空/多码元）→ `KEY(keycode)`。L2 剪贴板与 L3 keymap 绑定均经同一分类器构造；拒绝绑定 `Tab`。
- **AutoFocus / Restore 与 Trap 边界**：
  - `reconcile` 期间只登记挂载/卸载意图（新挂载节点 rect 尚为 0），`layout` 之后、`encode` 之前由 `element::Runtime` 统一调用 `scene.settle_focus_scopes(vw, vh)` 结算（AutoFocus 优先于 Restore），随后同步 `sync_ime_owner_change`。
  - Trap 内可聚焦列表为空时消费 Tab 且保持焦点不逃逸；焦点无效或在 Trap 外时取 DFS 最后一个有效 Trap 作为活跃 Trap 与 L3 冒泡起点。
- **泛化 `ActiveDescendantAction`**：替代 `VirtualListNavAction`，新增 `target_key : UInt64`（`0` 表示自身，非 `0` 经 `find_by_key(target_key)` 定位 Combobox 列表目标），`list_active_work` 按目标 ID 建键，继续读 `pending_actions` 并在 `reconcile` 后清空。
- **冻结键盘仲裁链（单一仲裁归属：保留合法顺序编辑回调，至多派发 1 次非编辑命令）**：
  - **L0** 窗口/活跃状态闸门 →
  - **L1a（位于 `interps` 空/非空分支之前的独立预扫描）**：独立 `pre_has_ime_mutation` 扫描整条 `interps`（不破坏 `[Sel(7), InsertText]` 顺序语义）；仅当无 IME 变更、非组字、非 synthetic、`Down | Repeat` 且 owner 绑定 AD 时，对 `interps == [Selector(c)]`（`c ∈ {3 (Up), 4 (Down)}` 兼容 `Ctrl+N/P`；`c == 7 (Return)` 要求 `!multiline && active >= 0` 且 `on_activate` 存在，仅派 `on_activate` 不重派 `on_submit`）或空 `interps` 的 `PageUp(116)`/`PageDown(121)` 分流至 AD（绝不拦截 Shift 选区 `{15, 16}`）→
  - **L1** IME（组字期间或 synthetic 无论 `interps` 是否为空一律 `consumed = true`，彻底阻断 `Cmd+K` 等在组字期泄漏；非组字非空 `interps` 执行 F1 放行条件）→
  - **L2** 剪贴板（复用 `normalize_chord`）→
  - **L2.5** 焦点节点导航（AD、Roving 方向键默认首尾循环并记忆上次停靠项、Space 激活 click；Return 留给 keymap 绑定默认按钮）→
  - **L3** `keymap` 沿两级 `accepted_keymap` 从 `focused_node`（或活跃 Trap）向上冒泡至最近活跃 Trap/modal 根即停；**Cancel 意图严格只认 chord**（无修饰 `KEY(53)` 或精确 `meta` `CHAR('.')`，不含 `Cmd+Shift+.` / `Shift+Esc`；`Sel(10)` 仅作文本框 F1 放行闸门），命中 `scope_dismissible` 时派发 `ActionEntry.dismiss` →
  - **L4** Tab / Shift+Tab（`apply_tab_in_scope`，受活跃 Trap 约束，Roving 组仅占 1 个 Tab 停靠点）。
- **明确边界**：文本框有选区时首次 Esc/`Cmd+.` 只收起选区；Cocoa `Ctrl+A/E/N/P`、`Cmd+←/→/⌫` 在文本框内不被 keymap 抢占；`Opt+字母` 不作文本框活跃快捷键；`Cmd+Q` 保留给宿主；**组字期间 L1a/L2.5/L3/L4 派发次数恒为 0、`discard_ime` 恒为 0**。

### 2.3 有序 Overlay 栈与纯函数定位（P2.8）
彻底废除旧 6 档 `LayerBand`，改为显式有序 Overlay 栈：
- **常驻栈根与尺寸语义**：`App::render` 固定输出 `layer_stack(main, layers)`；**栈根自身固定为视口尺寸，第 0 个子节点（`main`）原样沿用现有根布局算法**（Auto 时取测量尺寸夹到视口，`layout.mbt:624-638`）；每个 layer 必须携带稳定 key（如 `hash(layer_id)`），确保开关弹窗时主树 `StableId`、IME 会话与滚动零重挂。`topmost` 层在 lower 时稳定排到栈尾。深度优先遍历统一绘制顺序、发布顺序与 `dump_tree` 顺序（一次性更新 `dump_tree` golden）。
- **受控退出生命周期（为 P2.10 弹簧预留，消除幽灵子树冲突）**：`OverlayEntry` 在 P2.8 即定义受控字段 `phase : Open | Exiting`（P2.8 关闭时由业务直接删除；P2.10 启用退出动画时业务先切 `Exiting`，等终帧 `Accepted` 回调 `on_exit_done` 后再删）。**`Exiting` 层立即移出交互**：不参与 `inert_floor`、不发布进 `accepted_hits`、不锁焦点、不进 `accepted_keymap` 冒泡、并排除在 `audit()` #5 之外。
- **惰性屏蔽（`modal_inert_below`）**：计算最高活跃（`Open`）modal 层索引 `inert_floor`，`publish_hits` 仅遍历 `idx >= inert_floor` 的非 `Exiting` 层（点击/焦点/hover/滚轮/光标 5 条路径与无 Accepted 帧 Tab 兜底同步受控）；modal 挂载同帧通过 `AutoFocus` 移交焦点并触发 `sync_ime_owner_change`，键盘冒泡停在 modal 根。**此时 `audit()` #5 激活为双路 Hard 检查**。
- **Key 作用域与去重**：`anchor_key` 严格只在当前层以下的下层子树解析；`request_scroll(ByKey)` 与 `PersistSlice` 要求业务 key 全局唯一（重复时调试断言、`audit()` 报 Warn）。
- **外部点击与关闭（`dismiss_on_outside` / `Dismiss` / `Drag`）**：
  - 按 `accepted_layers` 自顶向下检查：指针 Down 不在该层、不在其子孙层、**也不在其锚点矩形内**时消费该 Down 并派发 `Dismiss(OutsideClick)`；Cancel 意图经 L3 一次仅关闭最顶层；`Dismiss` 只派发 `Msg`，由业务状态删除或切 `Exiting`。
  - `Drag` 上报相对 Down 点的绝对位移，偏移存业务状态，由 `place` 夹回视口内。
- **纯函数锚点定位**：`place(anchor, size, vp, placement, gap, margin)` 顺序执行「首选边 → 对边空间更大则翻边 → 交叉轴 shift 夹回视口 → 仍放不下返回 `max_main`」，每层每帧最多再排一次（总计 `<= 2` 次），结果直接写入 `rects[slot]`。锚点使用当帧主树已布局坐标（含滚动，零滞后）；锚点消失时可关闭层派发 `Dismiss(AnchorLost)`。

### 2.4 Theme 数据热换与 `PersistSlice` 热重启（P2.8）
- **Theme 热换**：Theme 为纯值 token 结构体，存放在 `UiState` 中，view 不做跨帧缓存；`AppearanceChanged` 映射为切换 Theme 的 `Msg`。
  - **硬门禁**：纯换色时 `layout_runs` 增量 `== 0`、`discard_ime == 0`、焦点与滚动偏移不变；连续切换 Theme 100 次后 `style_table_live_count` 零增长。
- **`PersistSlice` 与 `export_ui_slice`**：
  - `element::App` 增加可选 `persist` / `restore` 函数字段（与 `update`/`view`/`on_host` 同级，绝不进 `engine`）。
  - `engine::export_ui_slice()` **仅返回纯标量数据**：`focused_key`（无 key 焦点不导出/不恢复）与带 key 容器的滚动状态（普通容器导出 `Double` 偏移；**`VirtualList` 持久化为行锚点 `(first_row, offset_in_row)`**，防止换字号改 `row_h` 错位）。`engine` 不导出窗口屏幕坐标（窗口位置由宿主 `NativeWindow` 独立持久化）。
  - 恢复逻辑放在 `element/persist.mbt`（不进 `base/`）：版本号不符直接丢弃；IME 组字态与 `LiveState` 永不持久化；缺失 key 跳过并计数，重复 key 跳过并报 Warn；VL 恢复请求挂起到 `total_rows > 0`（设最大等待帧数上限）后再消费，避免异步数据未加载时被夹到 0。
  - **硬门禁**：10 万行 `VirtualList` 行锚点与 `sy == 1_999_000.1` 等效位姿序列化往返逐位相等；在不含 `LiveState` 的确定性夹具及相同视口下恢复后 `dump_tree` 完全一致。

### 2.5 纯 MoonBit `base/` 六类薄受控原语（P2.9）
- 独立包 `base/`，仅依赖根包、`engine`、`element` 与 `moonbitlang/core/json`（`engine`/`element` 严禁引入 `json`，保证 `examples/web_preview.wasm` 零字节增量），加入四后端 `core-check` 矩阵。
- **CI 护栏**：按 MoonBit 词法（`//` 注释、字符串含 `\{...}` 插值、`#|` 与 `$|` 块字符串）扫描 `base/**/*.mbt`（排除 `*_test.mbt`/`*_wbtest.mbt`），禁止引用 `Runtime` 或调用 `request_scroll`（滚入视口一律经 `ActiveDescendant` 的 `RevealActive`）；`moon.pkg` 导入扫描采用字符串感知的大括号平衡解析，锁死 `base/moon.pkg` 白名单、零 `supported_targets`/原生键、禁引 `platform/macos` 与 `async`。
- **统一纯值形态（含冻结细化 D1–D3）**：
  - `Model` 零闭包，全量 `#derive(Eq, Debug, ToJson, FromJson)`；含文本框的 Model 经自有 `EditField` 包装 `@engine.TextEditState`（`ToJson` 仅序列化 `committed_text()`，`FromJson` 重建无 marked 文本、光标归尾状态，满足 `from_json(to_json(m)) == normalize(m)`，**D3**）；`update(model, ev) -> (Model, Outcome)`（禁止原地修改 `Model` 内数组）+ `view(model, lift, theme, ...props)`。
  - **D2**：`Focus` 与 `Keymap` 不另建 `Model`（避免与引擎侧焦点/Roving 记忆重复状态），仅提供修饰器与纯函数。
- **六类范围（保持极薄受控）**：
  1. `Focus`（Scope / Roving 修饰器）；
  2. `Keymap`（chord 解析/格式化与作用域挂载修饰器）；
  3. `Menu / Popover`（子菜单链 `levels`、AD 导航、根层 `dismiss_on_outside=true` / 子层 `false` + `logical_parent_id`、Cancel 逐级关闭、锚点翻边）；
  4. `Command Palette`（输入框 + L1a + modal `OverlayEntry` + 纯整数子序列模糊匹配仅读 `committed_text()` + 查询变化以 `list_key = hash(palette_id, committed_query)` 复位滚动；**D1**：统一采用 `virtual_list`，`n <= 200` 设 `overscan = n` 全量渲染、`n > 200` 设 `overscan = 8` 虚拟化，跨阈值零重挂）；
  5. `VirtualList`（在 `element::virtual_list` 之上的键盘/选中薄助手）；
  6. `TextInput`（在 `element::text_input` 之上的标签/错误/清除薄助手，组字期清除为 no-op 防 `discard_ime`）。
- **旗舰集成验证**（拆独立提交 P2.9b）：在 `apps/workbench` 接入 `Cmd+K` Command Palette（支持搜索框内不断连中文 IME 组字 + Up/Down/`Ctrl+N/P` 导航）与嵌套菜单，并新增 4 条 `--script` 回放门禁（聚焦/菜单/命令面板/热切换）。

---

## 3. Wave 3 · 闭式解析弹簧与能力协商渲染扩展（P2.10–P2.11）

### 3.1 闭式解析弹簧通道（`packages/nativebit/engine/spring.mbt`，P2.10）
- **状态分离与数据结构**：`StyleTable` 始终保存逻辑目标样式；表现层插值存放在独立稠密活跃通道表，键为 `(full StableId, Prop)`（含代际，槽位回收立即清除），单写者仅在样式解析阶段更新目标值。弹簧参数（刚度/阻尼/质量）校验为有限正数。transform（offset/scale）统一定义 pivot 与合成顺序，绘制、命中与 IME 几何复用同一变换。
- **时间与数学模型**：
  - 使用精确整数差 `dt_ns = now_ns - t0_ns`（单调非负）再转秒 `t`；途中改目标沿解析时间轴先求 `(x(t), v(t))` 再重置 `t0_ns = now_ns`，不回滚时钟、严格保持速度连续。
  - 覆盖欠阻尼、临界阻尼与过阻尼三分支闭式解；过阻尼慢根采用 `r1 = -ω² / (a + sqrt(a² - ω²))` 避免相消误差，近临界与长空档数值稳定。
  - **双 ε 收敛与终帧待接受标志**：所有分量同时满足 `|x - target| <= eps_pos && |v| <= eps_vel` 时吸附至 `target` 并移除计算通道，但同时置位 `pending_terminal_accept` 标志——仅当该吸附终帧获得 `Accepted` 后才清除标志并允许返回 `wait_ms = -1` 休眠（防止终帧遭遇 `Retry` 或遮挡时提前休眠漏绘终态）。
- **遮挡、Retry 与退出层契约**：
  - 动画只推进候选帧，`Accepted` 后更新命中与 IME 几何；`Retry` 绝不篡改 `t0_ns`。
  - 窗口遮挡（occluded）期间暂停帧唤醒，恢复曝光后按绝对单调时钟 `now_ns` 一步重算当前态。
  - 退出中 Overlay（`phase == Exiting`）在终帧 `Accepted` 后派发 `on_exit_done` 由业务删除；新增门禁覆盖「终帧 `Retry` → 遮挡 → 曝光」与「同 key 退出中途立即重开」。

### 3.2 NBFP v1 能力协商扩展 `submit_ext` 与独立 UI Inspector（P2.11）
针对 `nb_metal_renderer.m:337–414` 严校验旧 v1 主包的事实：
- **协商提交协议 `submit_ext(base_v1_bytes, sidecar_bytes)`**：
  - `base_v1_bytes` 保持 100% 合法 NBFP v1（老宿主、SVG、`wasm-gc` 预览器零改动可读）。
  - `sidecar_bytes` 显式包含：版本号、总字节数、必需能力位掩码（`required_caps`）、按**剔除后最终 `commandOrdinal`** 索引的条目（校验 ordinal 类型匹配且唯一，不允许重复附加）。
  - **能力降级与不可重试错误**：旧宿主显式走 base-only 降级（矩形裁剪/占位）；若 sidecar 声明了宿主不支持的必需能力，直接返回独立状态码 **`UnsupportedFeature`**（绝不返回 `Retry` 导致死循环）。
  - **前置预检与事务回滚**：sidecar 结构、图标 ID、font/atlas epoch 全部在任何图集 mutation 之前预检，校验失败或拒帧保证零 page pin 与游标泄漏（对齐 `nb_metal_renderer.m:371, 581, 1020, 1051`）。
  - **命中与验证同源**：协商生效后的实际裁剪几何同时喂给 `Accepted` 命中、`audit()` 与可选 SVG 导出——base-only 矩形降级路径四角可点，完整圆角扩展路径四角不可点，避免视觉与命中分裂。
- **两项扩展能力**：
  1. **opt-in 圆角裁剪**：sidecar 为指定 `PushClip` 关联原始未求交圆角矩形、物理像素半径与明确的最大嵌套 SDF 深度（超限行为确定性定义）；Metal 端采用 fast scissor + 有界嵌套圆角 SDF 栈，与文字/图标/阴影共享裁剪掩码。
  2. **R8 Mask 图标图集（含 SF Symbol）**：编码器在每个图标 Quad **前后显式 flush 合批**（避免与普通 Quad 合并进同一 `DrawQuadRange`，见 `packages/nativebit/engine/packet.mbt:188, 292`），sidecar 指向该单项 `DrawQuadRange` 的独立图标命名空间 R8 覆盖率纹理，使用独立覆盖率着色器**绕开文本 stem darkening 曲线**并共享页 pin/回滚。
- **独立调试通道 UI Inspector**：
  - 绑定最近 `Accepted` 帧序的只读快照，渲染在独立调试通道/辅助窗口，严格排除在命中测试与指针捕获之外；开关 Inspector 前后主包字节、主屏截图与命中结果必须同值。

---

## 4. 按需门控项（Gate-Driven Optional，不阻塞 P2.5–P2.11）

以下两项仅在满足前置触发条件后单独立项，不进入默认排期：
1. **Opt-1 · 触控板橡皮筋回弹（Elastic Overscroll，opt-in）**：
   - 逻辑 `scroll_x/y` 永远钳位在合法范围；仅当所有可滚动祖先均无法消费精确手势增量时，才向单个 axis owner 累积视觉超滚偏移；`Ended` 后先等待 OS momentum 判定（与原生惯性互斥并支持取消），确认无接续后以闭式弹簧回弹归零，归零且终帧 `Accepted` 后以逻辑偏移触发一次 `on_scroll_settled`；新输入、`request_scroll` 或节点销毁立即打断。
2. **Opt-2 · Profile 驱动宿主 ASCII 等宽快路径**：
   - **前置门槛**：先以真实工作台 profile 证明 CoreText shaping 占帧时间达到显著比例才立项。
   - **约束与门禁**：绑定解析后字体句柄/变体轴/特性/font_epoch；严格守卫可打印 ASCII、LTR、单字体、无 `liga`/`calt`/`kern`；在同机同字体下与 `CTLine` 做逐字形 ID、坐标、前进宽、run、UTF-16 映射、`caret_x`/`utf16_for_x`、折行及光栅像素 100% 差分对齐——任一不符或端到端无实测加速即保留 CoreText。

---

## 5. 批次排期与分层退出门禁总表

| 批次 | 主题 | 主要目标文件 / 目录 | 退出门禁（全部必须通过） |
|---|---|---|---|
| **P2.5** | Tier 0/1 验证金字塔 | `packages/nativebit/engine/packet.mbt`（`decode_packet` + `encode_decoded`）、`packages/nativebit/engine/audit.mbt`、`packages/nativebit/engine/svg.mbt`、`element/agent_stdio.mbt`（`AgentCursor` + `eval_agent_line`）、`element/runtime.mbt`（`last_accepted_packet`） | `[core-check]` 四后端 `encode→decode_packet→encode_decoded` 逐字节相等（含 `-0.0` 与奇数 cmd `quad_offset=96`）；手写坏包必败；6 项不变量正反例（含同帧 `Stale` 检出与 `audit_overlay_not_applicable_before_p28` 锁死 #5）；SVG 物理像素确定性哈希四后端一致；`AgentCursor` 攒帧/`commit`/`query` 四后端通过；`packages/nativebit/engine/pkg.generated.mbti` 符合 RC。 |
| **P2.6** | `<100KB wasm-gc` 预览器与包护栏 | `examples/web_preview/*`、`.github/workflows/stable_check.yml` | `[wasm-gc-size]` `ubuntu-latest` CI 未压缩 `.wasm < 102400B`；JS 仅传标量、wasm 调唯一 `encode_event_ring`；CI 跳过注释校验 `web_preview` 仅导入根包+`engine`，且 `engine`/`element` 零原生键。 |
| **P2.7** | 焦点/键位仲裁骨架 | `platform/macos/native/nb_window_macos.m`（`nb_key_base_chars`）、`packages/nativebit/engine/focus_scope.mbt`、`element/element.mbt`、`element/runtime.mbt`（F1/F3/L1a–L4/AD） | `[core-check]` 单一仲裁归属（保留顺序编辑回调，至多 1 次非编辑命令）；组字期 L1a–L4 派发=0 & `discard_ime=0`；两级纯整数 `accepted_keymap` 与 `accepted_actions` 同帧一致；keymap-only 容器不吞点击；AutoFocus/Restore layout 后结算；Cancel 仅认 chord；`[wasm-gc-size]` `web_preview.wasm < 102400B`；`[macos-host]` 可控事件替身/真实 `keyDown`+`keyUp`/Carbon `uchr` 验证 `nb_key_base_chars` 与 `Cmd+Q`。 |
| **P2.8** | 有序 Overlay 栈 + Theme + `PersistSlice` | `element/overlay.mbt`、`packages/nativebit/engine/layout.mbt`、`packages/nativebit/engine/audit.mbt`（激活 #5 双路）、`element/persist.mbt` | `[core-check]` 常驻栈根不改主树根尺寸/IME/滚动；`OverlayEntry.phase (Open \| Exiting)` 生效；modal 下层命中与键盘派发=0 且 `audit()` #5 双路激活为 Hard；`place` 恒在视口内且每层 `<= 2` 次布局；Theme 100 次切换 `layout_runs` 增量 0、`style_table_live_count` 零增；VL 行锚点 `PersistSlice` 往返与无 `LiveState` 夹具 `dump_tree` 一致。 |
| **P2.9** | `base/` 六类薄原语与工作台升级 | `base/*`、`apps/workbench/*` | `[core-check]` `base/` 四后端全绿且跳过注释静态禁 `Runtime`/`request_scroll`/原生键；Model 全部 `Eq/Debug/ToJson/FromJson`；`[macos-host]` `MTL_DEBUG_LAYER=1` + 4 条新 `--script`（含 `Cmd+K` 中文 IME 过滤与嵌套菜单）；`[manual-foreground]` 前台实窗体验。 |
| **P2.10** | 闭式解析弹簧 | `packages/nativebit/engine/spring.mbt`、`element/runtime.mbt` | `[core-check]` 三阻尼闭式解与慢根精度、途中改目标速度连续、双 ε + `pending_terminal_accept`（终帧 `Retry`→遮挡→曝光）、同 key 退出重开、退出动画层不入命中快照全绿。 |
| **P2.11** | `submit_ext` 协商渲染与 UI Inspector | [Metal 渲染和图集](architecture.md#31-窗口与生命周期)、[扩展包](../packages/nativebit/engine/packet_ext.mbt) | `[core-check]` 主包 v1 兼容性、base-only 降级与 `UnsupportedFeature` 不可重试契约；`[macos-host]` `MTL_DEBUG_LAYER=1` 圆角 SDF 裁剪 + 前后 flush 的 R8 图标图集（前置预检零泄漏）+ 只读 Inspector 零主包/截图/命中干扰。 |

---

## 6. 实施收官状态与未验证项清单（透明登记）
1. **Wave 1–3（P2.5–P2.11）已全部实施合入 `main`**：
   - Wave 1（P2.5–P2.6 `768476d`）：NBFP v1 对称编解码、6 项不变量审计、确定性 SVG、`AgentCursor` 与 `<100KB wasm-gc` 预览器；
   - Wave 2（P2.7 `87a40d4` → P2.8 `e91e8ad` → P2.9a `a20153c` → P2.9b `02a6513`）：焦点作用域与 L0–L4 仲裁、F3 键位回归门禁、有序 `layer_stack`、Theme 热换/`PersistSlice`、`base/` 薄原语与工作台升级；
   - Wave 3（P2.10 `41d83a2` → P2.11 `d198b23`）：闭式解析弹簧与 `Affine2D` 呈现变换（详规 [docs/phase2-p210-spring-spec.md](phase2-p210-spring-spec.md)）、`submit_ext` / `NBEX` v1 协商渲染、圆角 SDF 裁剪、R8/SF Symbol 图标图集与非激活 `NSPanel` 只读 UI Inspector（详规 [docs/phase2-p211-inspector-spec.md](phase2-p211-inspector-spec.md)），跨模型代码评审全员 **PASS**。
2. **`examples/web_preview.wasm` 体积演进与硬锁**：P2.6 首次实测 `95,974 B` → P2.8 隔离冷表 `97,211 B` → 热路径侵入式链表优化 `95,563 B` → P2.10 `97,019 B` → P2.11 终态 **`97,212 B`**（`< 102,400 B`，余量 `5,188 B`、`484` 个定义函数零新增、`WebAssembly.Module.imports` 为空），CI `ubuntu-latest` 同步锁定体积、函数数与导入白名单。
3. **透明保留的未人工实操项**：
   - F3 探针已在 macOS 27.0.1 实测并固化 `platform/macos/native/tests/test_f3_key_norm.m`（9/9）进 `macos-host` CI，当前仍**未**切换本机全局输入法在真实前台窗口物理敲击非拉丁键盘；
   - P2.11 非激活 `NSPanel` 与独立 `NbResourceDomain` 已由 `MTL_DEBUG_LAYER=1` 离屏像素零干扰测试与原生探针验证，当前仍**未**执行人工物理鼠标/键盘交互式前台窗口实操，且 `d198b23` 的远端 Linux/Windows CI runner 尚待 GitHub Actions 触发运行（本地已跑完等价四后端与 Python/Node 护栏）。
