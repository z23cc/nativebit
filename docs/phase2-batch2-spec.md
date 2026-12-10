# NativeBit Phase 2 实施规范（Batch 2：验证金字塔、交互骨架、薄原语与动效/协商渲染，P2.5+ 规划稿）

> **基线与前提**：承接已完成并全面收官的 **Phase 2 Batch 1（P2.1 `df7077e` → P2.2 `070bb45` → P2.3 `98506fe` → P2.4 `5711a01`）**（三平台四路 CI 全绿 Run `48482321555` + macOS 本机 `[manual-foreground]` 前台人工验收通过）。本文综合三路跨模型架构分析（Codex / Claude Opus / Grok）与现有代码基线 `5711a01`，冻结 Phase 2 第二批（P2.5+）的模块边界、不变量、协议兼容性、实施批次与分层门禁。
>
> **核心铁律（与 `docs/architecture.md` 保持一致）**：
> - **RC 三原则（R1/R2/R3）零退让**：`engine` 永远零闭包/零 trait object、零 `Msg` 泛型、仅整数/标量/句柄；`engine/pkg.generated.mbti` 持续作为 CI 门禁。
> - **纯 MoonBit 四后端同构**：`engine`、`element`、`base`（新增）全部零原生依赖、零 `@async`、零 `native-stub`/`cc-link-flags`，在 `ubuntu / macos / windows` × `wasm / wasm-gc / js / native` 全量通过。
> - **NBFP v1 主包零破坏**：`frame_version = 1`、magic `0x5046424E`、opcode `0..3` 与 64B `NbQuad` 保持兼容；现有 Metal 校验器（`nb_metal_renderer.m:350–414`）严查 `total_bytes`、`PushClip.w5 == 0`、未知 tag 与 `quad.reserved == 0`，因此不得向旧 v1 主包塞入非零 `clip_idx` 或尾表。
> - **分波推进、拒绝膨胀**：严格按 **Wave 1（验证金字塔与体积锁 P2.5–P2.6）→ Wave 2（焦点/键位、有序 Overlay、Theme/PersistSlice、`base/` 六原语 P2.7–P2.9）→ Wave 3（闭式弹簧与协商渲染扩展 P2.10–P2.11）** 逐批交付；触控板橡皮筋与 ASCII 快路径列为 **按需门控项（Gate-Driven Optional）**，有实测依据或明确需求才开启。

---

## 1. Wave 1 · Tier 0/1 验证金字塔与 `<100KB wasm-gc` 预览器（P2.5–P2.6）

### 1.1 NBFP v1 解码器（`engine/packet.mbt`）
现有仓库仅有 `PacketEncoder`，无对称解码器。P2.5 首先补充 `decode_packet(Bytes) -> Result[DecodedPacket, PacketDecodeError]`：
- 作为 `PacketEncoder` 的严格逆操作，验证 magic `0x5046424E`、`frame_version == 1`、`total_bytes` 精确匹配、32B 命令对齐、64B Quad 对齐、`quad_offset` 16B 对齐、`aux_offset == 0 && aux_bytes == 0`、保留位与 `PushClip.clip_idx == 0`、Quad/DrawShape 浮点全部有限。
- **往返门禁**：对所有代表性帧执行 `encode → decode → encode`，输出字节逐字节相等，四后端必过；手写篡改包（截断、NaN、非零保留位、越界范围）必须返回对应错误码。

### 1.2 六项物理不变量审计（`engine/audit.mbt`）
零原生、不依赖 `element`，输入 `Scene`（Accepted 快照）与成品 NBFP 字节，输出结构化 `AuditReport`（区分 `Hard` 阻断、`Warn` 告警与 `NotApplicable`）：

| # | 检查项 | 级别 | 冻结规则 |
|---|---|---|---|
| 1 | 裁剪栈完整性 | Hard | 解码后 `PushClip`/`PopClip` 严格平衡、深度 `<= max_clip_depth (64)`；空裁剪区间（交集宽或高 `<= 0`）内不得出现 `DrawQuadRange` 或 `DrawShape`。 |
| 2 | 零尺寸可点与同层重叠 | Hard / Warn | 带 `ctrl_focusable` 或点击动作且 `w <= 0 || h <= 0` 报 **Hard**；父子包含不算重叠，仅互不为祖先的两个可交互节点矩形相交报 **Warn**。 |
| 3 | 文字溢出 | Warn | 仅在 `Overflow::Visible` 且确定性 `TextLayoutPort` 排版宽超出内容盒时报告；CoreText 字体度量不进跨平台黄金文件。 |
| 4 | 焦点有效性 | Hard | `focused_id` 对应槽位代际失效（孤儿焦点），或 Accepted 布局后焦点 `abs_rect` 与视口不相交，均报 **Hard**。 |
| 5 | Overlay 穿透 | NotApplicable → Hard | **P2.5–P2.7 必须固定返回 `NotApplicable`**（测试锁死，禁止在 Overlay 未落地前伪造通过）；**P2.8 有序 Overlay 落地后切换为真实 Hard 检查**（modal 存在时下层节点不得出现在 `accepted_hits`）。 |
| 6 | NaN / Inf / 包结构合法性 | Hard | 复用 `decode_packet` 全部结构与有限浮点校验；手写坏包必败，正常编码帧零告警。 |

### 1.3 零 GPU 确定性 SVG 导出（`engine/svg.mbt`）
- 纯函数 `nbfp_to_svg(Bytes) -> String`，仅依赖 `decode_packet` 结果，零原生依赖。
- 映射规则：`PushClip`/`PopClip` → 嵌套 `<clipPath>`；`DrawQuadRange` → 四角同半径输出 `<rect rx=...>`，非对称圆角输出确定性 `<path>`；`DrawShape` → 输出带 `data-shape` / `data-line` / 边界框的逻辑占位元素（SVG 是架构与几何逻辑图，不是 CoreText 光栅金图）。
- **跨后端浮点确定性**：不依赖未证明跨后端一致的 `Float::to_string`，使用统一自研定点格式化（例如 0.01pt 量化定点整数拼串或精确十进制格式），保证 `wasm / wasm-gc / js / native` 四后端输出的 SVG 字符串哈希逐字节一致。

### 1.4 无状态协议行求值（`--agent-stdio` 核心，`element/agent_stdio.mbt`）
由于 `moonbitlang/core` 无同步 `read_line`（`stdin` 仅暴露 `@async` 且 `fd()` 在 `wasm-gc`/`js` 不可用），且 `engine` 遵循 R2 禁止持有 `Runtime[State, Msg]`：
- 协议核心实现为 `element` 中的纯函数 `eval_agent_line(rt, line) -> String`，**不碰 JSON、不引入 `@async`、不触碰 OS stdin**。
- 行语法完全复用 `compile_script`（`frame` / `ptr` / `key` / `scroll` / `paste` / `scroll_to` / `stream_*`），额外支持 3 条查询指令：`query dump`、`query audit`、`query svg`。回复严格单行（多行内容沿用 `dump_tree` 的 `\n` 转义）。
- 四后端测试直接向 `eval_agent_line` 喂入字符串数组验证；若 native 可执行程序（如 `examples/workbench`）需要阻塞 stdin REPL，仅在可执行包内挂极薄的 C `fgets` 壳，绝不进入 `engine` / `element` / `platform/macos`。

### 1.5 `<100KB wasm-gc` 浏览器预览器（`examples/web_preview`，P2.6）
- **最小依赖约束**：独立包 `examples/web_preview`，`supported_targets` 包含 `wasm-gc`；`import` **仅允许根包与 `engine`**，严禁导入 `element`、`base`、`platform/macos` 或 `@async`（避免把泛型 `Runtime`、IME、VL、脚本解析链进预览器体积）。
- **浏览器壳**：同目录零 CDN 单文件 HTML，通过 Canvas2D 解释 NBFP v1 tag `0..3`，将浏览器 Pointer/Scroll/Key 编码回事件环字节喂给 wasm 导出的单帧函数，支持最小交互（如切色/滚动）。
- **硬体积门禁**：**未压缩** `.wasm` 产物严格 `< 102400` 字节（100 KiB，不以 gzip 替代）。
  - *待实测说明*：当前尚未编译最小 `examples/web_preview` 产物，首次在 P2.6 实测；若超出 100 KiB 必须裁剪示例场景或排查无用依赖，**禁止放宽 100 KiB 预算或反向引入 `element`**。
- **CI 增量**：在 `core-check` 仅 `matrix.os == 'ubuntu-latest'` 分支增加两步：
  1. `moon build --target wasm-gc --release --strip examples/web_preview` 并校验未压缩 `.wasm` `< 102400` 字节；
  2. 静态扫描 `engine/moon.pkg`、`element/moon.pkg`（以及 P2.9 后的 `base/moon.pkg`）禁止出现 `native-stub` 或 `cc-link-flags`。

---

## 2. Wave 2 · 焦点/键位、有序 Overlay 栈、Theme/PersistSlice 与 `base/`（P2.7–P2.9）

### 2.1 编码前现状事实与必须先修正的约束（基线 `5711a01`）
| 编号 | 代码事实 / 待实测项 | 影响与源头修法 |
|---|---|---|
| **F1** | `element/runtime.mbt:1188-1194` 只要按键带 `interps` 且非 Tab，Level 1 一律 `consumed = true`。 | 文本框聚焦时 Esc/Return/Up/Down 无法冒泡至 Overlay 或列表导航。**源头修法**：仅当同时满足「所有 `interps` 均为 selector 且均未被 `text_edit` 消费、无 IME 变更、非 synthetic、键前非 `composing_before`、键后无 marked 文本」时放行冒泡；其余保持 consumed。 |
| **F2** | `engine/text_edit.mbt:983-988, 1001-1019` 单行输入框把 Up/Down 消费为行首/行尾移动。 | Command Palette / Combobox 无法用 Up/Down 切换候选项。**源头修法**：在 L1 内部引入 **L1a** 分流——当 owner 文本框绑定了 `ActiveDescendant` 且当前不在组字时，Up/Down/Return/PageUp/PageDown 先于 `text_edit` 交由 AD 处理。 |
| **F3** | **已实测（macOS 27.0.1 AppKit + Carbon TIS 探针）**：① 所有字母/数字/Return/Esc 的 `Cmd+*` 键（`Cmd+K/P/Shift+P/A/C/V/X/Z/W/Return/Esc` 及西里尔 `Cmd+с/л`）经 `interpretKeyEvents:` 仅触发 `noop:`，`nb_window_macos.m` 输出 `interps == []`；② 例外：`Cmd+.` 触发 `cancelOperation:`（code 10），`Cmd+Left/Right/Backspace` 触发 `Sel(11/12/19)`，`Opt+字母` 触发 `insertText`（如 `Opt+A → "å"`），`Ctrl+N/P` 触发 `Sel(4/3)`，`PageUp/PageDown` 映射到 `0`（`interps == []`）；③ `NSEvent.charactersIgnoringModifiers` **会应用 Shift 且忽略 Command**，导致 `Cmd+Shift+1` 输出 `"!"`，且 `Greek`/`Hebrew` 布局下 `vk=12(Q)` 的无修饰字符为 ASCII `";"`/`"/"`（`nb_window_macos.m:1047` 的 `first_ch >= 0x80` 回退失效），`DVORAK-QWERTYCMD` 下为 `"'"`；而 macOS 原生 `uchr` 在 `cmdKey` 层已把 `Russian`/`RussianWin`/`Greek`/`Hebrew`/`Arabic`/`DVORAK-QWERTYCMD` 全部映射到拉丁 ASCII（`a/c/v/x/k/q`），纯 `Dvorak` 则保留 `Dvorak` 字母。 | **P2.7 源头修法**：① 宿主层当 `mods` 含 Command 时优先用 `[event charactersByApplyingModifiers:NSEventModifierFlagCommand]` 填充键位匹配基准（无 Command 时用 `charactersByApplyingModifiers:0` 规避 Shift 改写数字键符号），同步修复 `nb_window_macos.m:1044` 的 `Cmd+Q` 希腊/希伯来/`DVORAK-QWERTYCMD` 漏判；② 核内单一 `normalize_chord` 统一服务 L2 与 keymap，并明确不绑定 `Opt+字母` 作为文本框活跃时的快捷键。 |
| **F4** | `engine/frame_arena.mbt:968-978` reconcile 将新旧树 root 槽位直接对齐。 | 若仅在打开 Overlay 时切换 root 包装，主树会整棵重挂，丢失 `StableId`/IME 会话/滚动。**源头修法**：常驻栈根 `layer_stack(main, layers)`。 |

### 2.2 `focus_scope` / `focus_group` / `keymap` 稀疏列与仲裁链（P2.7）
- **`engine` 纯整数扩展（零闭包、零 Msg）**：
  - `focus_scope_flags` 稀疏列：`Trap` / `Restore` / `AutoFocus` 位标志；
  - `focus_group_mode / axis` 稀疏列 + `focus_group_last`（仅 Roving 组需要 engine 记忆上次停靠点）；
  - `keymap_range` 稀疏列，指向 arena 内连续 `(KeyChord : UInt32, command_id : UInt32)` 池；
  - 统一 `normalize_chord`：功能键按 keycode；ASCII 字符小写归一化；非拉丁/无字符回退 ANSI 物理 keycode；Shift 占独立位。L2 剪贴板与 keymap 共用此函数。
- **`accepted_keymap` 独立快照（禁止复用 `accepted_hits`）**：`accepted_hits` 无父链且会剔除裁剪为空的子树（`runtime.mbt:426/494`）。Accepted 时与 `accepted_actions` 同帧发布整树 `accepted_keymap`（每条含 `parent_entry`），从 `focused_node` 沿父链冒泡至最近 modal 根即停；派发通过 `ActionEntry.command : ((UInt32) -> Msg)?` 完成。
- **泛化 `ActiveDescendant`**：将现有 `list_nav` + Level 2.5 + `RevealActive` 泛化为 `element` 侧 `ActiveDescendantAction`（同时服务独立 VirtualList 与绑定输入框的 Combobox/Command Palette）。
- **冻结键盘仲裁链（每条 Key 最多派发 1 个 Msg）**：
  - **L0** 窗口/活跃状态闸门 →
  - **L1** IME（含 **L1a** 非组字 AD 分流）→
  - **L2** 剪贴板（复用 `normalize_chord`）→
  - **L2.5** 焦点节点导航（AD、Roving 方向键、Return/Space 激活 click）→
  - **L3** `keymap` 沿 `accepted_keymap` 向上冒泡（遇 modal 根即停；到可关闭 layer 根且按键为 Esc 则触发 `Dismiss`）→
  - **L4** Tab / Shift+Tab（受最近 `Trap` 边界约束，Roving 组仅占 1 个 Tab 停靠点）。
- **明确边界**：文本框有选区时首次 Esc 只收起选区；Cocoa 映射为 selector 的 `Ctrl+A/E/N/P`、`Cmd+←/→/⌫` 在文本框内不被 keymap 抢占；`Cmd+.` 经 Cocoa 映射为 `cancelOperation:`（code 10），在 F1 修正后与 Esc 保持一致语义；`Opt+字母` 在文本框聚焦时由 IME 产出重音字符（如 `å`），不作为冲突快捷键绑定；`Cmd+Q` 保留给宿主；**组字期间 L1a/L2.5/L3/L4 派发次数恒为 0、`discard_ime` 恒为 0**。

### 2.3 有序 Overlay 栈与纯函数定位（P2.8）
彻底废除旧 6 档 `LayerBand`，改为显式有序 Overlay 栈：
- **常驻栈根**：`App::render` 固定输出 `layer_stack(main, layers)`，主树恒为第 0 子节点，每个 layer 必须携带稳定 key（如 `hash(layer_id)`），确保开关弹窗时主树 `StableId`、IME 会话与滚动零重挂。`topmost` 层在 lower 时稳定排到栈尾。深度优先遍历自然统一绘制顺序、发布顺序与 `dump_tree` 顺序（一次性刷新 `dump_tree` golden）。
- **惰性屏蔽（`modal_inert_below`）**：计算最高 modal 层索引 `inert_floor`，`publish_hits` 仅遍历 `idx >= inert_floor` 的层（点击/焦点/hover/滚轮/光标 5 条路径与无 Accepted 帧时的 Tab 兜底同步受控，无需复制判断逻辑）；modal 挂载同帧通过 `AutoFocus` 移交焦点并触发 `sync_ime_owner_change`，键盘冒泡停在 modal 根。**此时 `audit()` #5 切换为真实 Hard 校验**。
- **外部点击与关闭（`dismiss_on_outside` / `Dismiss` / `Drag`）**：
  - 按 `accepted_layers` 自顶向下检查：指针 Down 不在该层、不在其子孙层、**也不在其锚点矩形内**（防止“刚点按钮关闭又立即重开”）时消费该 Down 并派发 `Dismiss(OutsideClick)`；Esc 经 L3 一次仅关闭最顶层；`Dismiss` 只派发 `Msg`，由业务状态删除该层。
  - `Drag` 上报相对 Down 点的绝对位移，偏移存业务状态，由 `place` 夹回视口内。
- **纯函数锚点定位**：`place(anchor, size, vp, placement, gap, margin)` 顺序执行「首选边 → 对边空间更大则翻边 → 交叉轴 shift 夹回视口 → 仍放不下返回 `max_main`」，每层每帧最多再排一次（总计 `<= 2` 次），结果直接写入 `rects[slot]`。锚点使用当帧主树已布局坐标（含滚动，零滞后）；锚点消失时可关闭层派发 `Dismiss(AnchorLost)`。

### 2.4 Theme 数据热换与 `PersistSlice` 热重启（P2.8）
- **Theme 热换**：Theme 为纯值 token 结构体，存放在 `UiState` 中，view 不做跨帧缓存；`AppearanceChanged` 映射为切换 Theme 的 `Msg`。
  - **硬门禁**：纯换色时 `layout_runs` 增量 `== 0`、`discard_ime == 0`、焦点与滚动偏移不变；连续切换 Theme 100 次后 `style_table_live_count` 零增长。
- **`PersistSlice` 与 `export_ui_slice`**：三分状态（`UiState` / `DocState` / `LiveState`）由应用组织，框架在 `App` 上提供可选 `persist` / `restore` 钩子，并由 `engine` 暴露 `export_ui_slice()` 导出 `focused_key`、带 key 容器的 `Double` 滚动偏移与窗口位置（恢复时复用 `request_scroll`）。版本号不符直接丢弃（不做跨版本迁移）；IME 组字态与 `LiveState` 永不持久化。
  - **硬门禁**：含 10 万行 `VirtualList` 的 `sy == 1_999_000.1` 序列化往返逐位相等，恢复后 `dump_tree` 完全一致。

### 2.5 纯 MoonBit `base/` 六类薄受控原语（P2.9）
- 独立包 `base/`，仅依赖 `element` 与 `engine` 的值类型，加入四后端 `core-check` 矩阵。
- **CI 护栏**：静态检查 `base/` 源码禁止出现 `Runtime`、`request_scroll`、`native-stub`、`cc-link-flags`（滚入视口一律经 `ActiveDescendant` 的 `RevealActive`）。
- **统一纯值形态**：`Model` 零闭包，全量 `derive(Eq, Debug, ToJson, FromJson)`；`update(model, ev) -> (Model, Outcome)` + `view(model, lift, theme)`。
- **六类范围（避免重复造轮子）**：
  1. `Focus`（Scope / Roving 修饰器）；
  2. `Keymap`（chord 解析/格式化与作用域挂载修饰器）；
  3. `Menu / Popover`（新逻辑核心：子菜单链、AD 导航、Esc 逐级关闭、锚点翻边）；
  4. `Command Palette`（新逻辑核心：输入框 + L1a + modal Overlay + 纯函数子序列模糊匹配，结果 `> 200` 条时自动切 `VirtualList`）；
  5. `VirtualList`（在 `element::virtual_list` 之上薄封装键盘/选中辅助）；
  6. `TextInput`（在 `element::text_input` 之上薄封装样式/错误/清除辅助）。
- **旗舰集成验证**：在 `examples/workbench` 接入 `Cmd+K` Command Palette（支持搜索框内不断连中文 IME 组字 + Up/Down 导航）与右键/标题栏嵌套菜单，并新增 4 条 `--script` 回放门禁（聚焦/菜单/命令面板/热切换）。

---

## 3. Wave 3 · 闭式解析弹簧与能力协商渲染扩展（P2.10–P2.11）

### 3.1 闭式解析弹簧通道（`engine/spring.mbt`，P2.10）
- **数据结构**：稠密活跃通道表，键为 `(full StableId, Prop)`（含代际，槽位回收立即移除），单写者——仅在样式解析阶段更新目标值，绝不绕过样式系统直接改绘。
- **时间与数学模型**：
  - 使用精确整数差 `dt_ns = now_ns - t0_ns`（单调非负，防浮点大时间戳精度损失），再换算为秒 `t`。
  - 途中改目标（re-targeting）先按当前 `t` 闭式求值 `(x(t), v(t))`，以之作为新初态并重置 `t0_ns = now_ns`，严格保持速度连续。
  - 完整覆盖欠阻尼（underdamped）、临界阻尼（critically damped）与过阻尼（overdamped）三分支解析解；过阻尼慢根采用数值稳定公式 `r1 = -ω² / (a + sqrt(a² - ω²))` 避免相消误差。
  - **双 ε 收敛**：所有分量（例如 RGBA / XYWH）同时满足 `|x - target| <= eps_pos && |v| <= eps_vel` 时，精确吸附至 `target` 并从活跃表移除。
- **渲染与休眠契约**：
  - 动画只推进候选帧，`Accepted` 后才更新命中与 IME 几何；`Retry` 绝不篡改 `t0_ns` 或丢弃通道。
  - 窗口遮挡（occluded）期间暂停帧唤醒，恢复曝光后按绝对单调时钟 `now_ns` 一步重算当前态（无追帧卡顿）。
  - 最终吸附帧必须获得 `Accepted` 后才允许回到 `wait_ms = -1` 零耗电休眠。
  - **Overlay 联动约束**：正在播放退出动画的 Overlay 层不可交互、不锁焦点、不发布进命中快照。

### 3.2 NBFP v1 能力协商扩展 `submit_ext` 与独立 UI Inspector（P2.11）
针对 Codex 核实 `nb_metal_renderer.m:350–414` 严校验旧 v1 主包的事实：
- **协商提交协议 `submit_ext(base_v1_bytes, sidecar_bytes)`**：
  - `base_v1_bytes` 保持 100% 合法 NBFP v1（所有老消费者、SVG 导出、`wasm-gc` 预览器零改动可读）。
  - 版本化 `sidecar_bytes` 按主包 `commandOrdinal` 附加可选扩展元数据，与主包共处同一事务校验、页 pin 与 `Retry` 回滚边界；不支持扩展的宿主按能力位确定性降级（矩形裁剪 / 占位）或显式拒绝声明为必需的扩展。
- **两项扩展能力**：
  1. **opt-in 圆角裁剪**：sidecar 为指定 `PushClip` 关联圆角矩形与半径；Metal 端采用 fast scissor + 有界嵌套圆角 SDF 栈，与文字/图标/阴影共享裁剪掩码，单 shape 命中复用同一 `Accepted` 圆角裁剪区域。
  2. **R8 Mask 图标图集（含 SF Symbol）**：sidecar 装饰单项 `DrawQuadRange` 指向独立图标命名空间的 R8 覆盖率纹理，使用独立覆盖率着色器**绕开文本 stem darkening 曲线**，并共享图集页 pin 与拒帧事务回滚。
- **独立调试通道 UI Inspector**：
  - 绑定最近 `Accepted` 帧序的只读快照，渲染在独立调试通道/辅助窗口，严格排除在命中测试与指针捕获之外。

---

## 4. 按需门控项（Gate-Driven Optional，不阻塞 P2.5–P2.11）

以下两项仅在满足前置触发条件后单独立项，不进入默认排期：
1. **Opt-1 · 触控板橡皮筋回弹（Elastic Overscroll，opt-in）**：
   - 逻辑 `scroll_x/y` 永远钳位在合法范围；仅当所有可滚动祖先均无法消费精确手势增量时，才向单个 axis owner 累积视觉超滚偏移；与 OS 原生惯性（momentum）互斥；仅在最终手势结束后以闭式弹簧回弹归零，归零后以逻辑偏移触发一次 `on_scroll_settled`；新输入、`request_scroll` 或节点销毁立即打断。
2. **Opt-2 · Profile 驱动宿主 ASCII 等宽快路径**：
   - **前置门槛**：先以真实工作台 profile 证明 CoreText shaping 占帧时间达到显著比例才立项。
   - **约束与门禁**：绑定解析后字体句柄/变体轴/特性/font_epoch；严格守卫可打印 ASCII、LTR、单字体、无 `liga`/`calt`/`kern`；与 `CTLine` 做逐字形 ID、坐标、前进宽、run、UTF-16 映射、`caret_x`/`utf16_for_x`、折行及光栅像素 100% 差分对齐——任一不符或端到端无实测加速即保留 CoreText。

---

## 5. 批次排期与分层退出门禁总表

| 批次 | 主题 | 主要目标文件 / 目录 | 退出门禁（全部必须通过） |
|---|---|---|---|
| **P2.5** | Tier 0/1 验证金字塔 | `engine/packet.mbt`（`decode_packet`）、`engine/audit.mbt`、`engine/svg.mbt`、`element/agent_stdio.mbt` | `[core-check]` 四后端 `encode→decode→encode` 字节一致；6 项不变量正反例（#5 锁死 `NotApplicable`）；SVG 哈希四后端一致；`eval_agent_line` 四后端通过；`engine/pkg.generated.mbti` 符合 RC。 |
| **P2.6** | `<100KB wasm-gc` 预览器与包护栏 | `examples/web_preview/*`、`.github/workflows/stable_check.yml` | `[wasm-gc-size]` `ubuntu-latest` CI 未压缩 `.wasm < 102400B`；`web_preview` 零 `element`/`@async` 依赖；静态扫描 `engine`/`element` 零 `native-stub`/`cc-link-flags`。 |
| **P2.7** | 焦点/键位仲裁骨架 | `platform/macos/native/nb_window_macos.m`（`charactersByApplyingModifiers:`）、`engine/focus_scope.mbt`（稀疏列）、`engine/events.mbt`（`normalize_chord`）、`element/runtime.mbt`（F1/L1a/L3/AD） | `[core-check]` 每键最多 1 Msg；组字期 L1a/L2.5/L3/L4 派发=0 & `discard_ime=0`；`accepted_keymap` 与 `accepted_actions` 同帧一致；Trap/Restore/AutoFocus/Roving/AD 回归全绿；`[macos-host]` 验证 `Cmd+Q`/非拉丁/Shift+数字键归一化。 |
| **P2.8** | 有序 Overlay 栈 + Theme + `PersistSlice` | `element/overlay.mbt`、`engine/layout.mbt`、`engine/audit.mbt`（激活 #5）、`element/persist.mbt` | `[core-check]` 开关 Overlay 主树 `StableId`/IME/滚动零重挂；modal 下层命中与输入派发=0 且 `audit()` #5 激活为 Hard；`place` 恒在视口内且每层 `<= 2` 次布局；Theme 100 次切换 `layout_runs` 增量 0、`style_table_live_count` 零增；VL `sy=1_999_000.1` `PersistSlice` 往返逐位一致。 |
| **P2.9** | `base/` 六类薄原语与工作台升级 | `base/*`、`examples/workbench/*` | `[core-check]` `base/` 四后端全绿且静态禁 `Runtime`/`request_scroll`；Model 全部 `Eq/Debug/ToJson/FromJson`；`[macos-host]` `MTL_DEBUG_LAYER=1` + 4 条新 `--script`（含 `Cmd+K` 中文 IME 过滤与嵌套菜单）；`[manual-foreground]` 前台实窗体验。 |
| **P2.10** | 闭式解析弹簧 | `engine/spring.mbt`、`element/runtime.mbt` | `[core-check]` 三阻尼闭式解与慢根精度、途中改目标速度连续、双 ε 吸附、`Retry`/遮挡/`wait_ms=-1` 契约、退出动画层不入命中快照全绿。 |
| **P2.11** | `submit_ext` 协商渲染与 UI Inspector | `platform/macos/native/nb_metal_renderer.m`、`nb_text_atlas.m`、`engine/packet_ext.mbt` | `[core-check]` 主包 v1 兼容性与降级契约；`[macos-host]` `MTL_DEBUG_LAYER=1` 圆角 SDF 裁剪 + R8 图标图集（含拒帧回滚/pin）+ 只读 Inspector 零命中干扰。 |

---

## 6. 当前未验证项清单（开工前透明登记）
1. `examples/web_preview` 最小预览器的实际未压缩 `.wasm` 字节数尚未实测（将在 P2.6 首次编译验证并强制满足 `< 102400B`）。
2. F3 探针已于 macOS 27.0.1 实测完成（覆盖 `interpretKeyEvents:` 全量 38 组组合键与 ABC/US/Dvorak/DVORAK-QWERTYCMD/Russian/RussianWin/Greek/Hebrew/Arabic `uchr` 表），但**未**切换本机全局输入法在真实前台窗口物理敲击俄/希/希伯来键盘；P2.7 落地 `charactersByApplyingModifiers:` 后可结合前台实测复验。
3. 尚未运行 P2.5+ 功能代码修改，本文其余条目目前作为冻结规划规范，待按批实施与多模型复审。
