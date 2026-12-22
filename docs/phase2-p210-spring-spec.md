# NativeBit Phase 2 · P2.10 闭式解析弹簧

本文展开[第二批规范](phase2-batch2-spec.md) §3.1，保留 `02a6513` 基线上的 v3 数学模型和逐帧约束。实现分为[解析求解器](../packages/nativebit/engine/spring.mbt)、[通道与目标同步](../packages/nativebit/engine/spring_channels.mbt)、[逐帧求值](../packages/nativebit/engine/spring_evaluate.mbt)、[绘制与光标编码](../packages/nativebit/engine/spring_encode.mbt)、[提交与快照](../packages/nativebit/engine/spring_submit.mbt)和[命中与退出](../packages/nativebit/engine/spring_interaction.mbt)。在仓库根目录运行以下命令可分别复核数值和运行时行为。

```sh
moon test --target all packages/nativebit/engine/p210_spring_test.mbt packages/nativebit/signal/ext_parity_test.mbt
```

拖动开始时使用已接受帧的命中矩形，指针捕获的取消与重试另见[拖动实现](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/drag.mbt)。下方记录的预览大小属于弹簧落地时的版本。用 [`release-check`](phase7.md#合入前的-web-预览检查) 可重建当前预览器，核对体积并验证滚轮惯性最终停止请求帧。弹簧的数值验证仍用上面的两组测试。

> **实施状态**：**已完成并合入 `main`（`41d83a2`）** — 经跨模型代码评审全员 `PASS+NOTES`，四后端测试、`MTL_DEBUG_LAYER=1`、workbench `--script spring-motion` 与 `web_preview.wasm`（`97,019 B` / `484` 函数 / `0` imports）全部通过。后续 P2.11 亦已于 `d198b23` 落盘。

---

## 1. 硬性约束、DCE 边界与诚实渲染契约

1. **RC 三原则（R1/R2/R3）零退让**：
   - `packages/nativebit/engine/spring.mbt` 中所有类型与函数零闭包、零 trait object、零用户泛型、仅标量与完整代际句柄 `pack_stable_id(id) : UInt64`（杜绝反向指针成环与槽位复用串台）。
   - `overlay_exit_done : Msg?` 仅存在于 `element::ActionEntry[Msg]` 每帧替换的回调表内（并在 `Element::map` 中同步映射），绝不进入 `engine`。
2. **`examples/web_preview.wasm` 零运行时代码 DCE 隔离（硬锁 `< 102,400 B` 与 0 imports）**：
   - **热路径结构零改动**：`PaintStyle`（`packages/nativebit/engine/types.mbt:242`）、`PaintPatch` / `PaintProps` / `StyleTable`（`packages/nativebit/engine/style_patch.mbt`）、`FrameArena` 热字段与 `push_box`/`push_text`、`Scene::free_subtree`、`Scene::encode`、`AcceptedHitEntry`、`PointerOutcome` **全部保持原样**，避免 `examples/web_preview` 静态触及任何新增函数或冷路径逻辑。
   - **全量下沉冷侧表**：`TransformStyle`、`TransformDelta` 与 `SpringSpec` 全部存入 `ArenaColdData.spring_data : ArenaSpringData?`，经 Runtime 独占入口 `Scene::sync_springs_after_reconcile` 同步至 `SceneColdState.springs : SpringState?`；死槽清理与 `exit_done_dispatched` 回收均在 Runtime 路径完成，`free_subtree` 永不触碰 `self.cold`。
   - `packages/nativebit/engine/moon.pkg` 引入标准纯 MoonBit 库 `moonbitlang/core/math`（`exp`/`expm1`/`cos`/`sin`/`pow`），仅由 `packages/nativebit/engine/spring.mbt` 引用，在 `examples/web_preview.wasm` 中被完整 DCE（实测函数数保持 `484` 零增加、`0` imports；体积由 `95,563 B` 变为 `97,019 B`（`+1,456 B`，实测段变化为 Type `+649 B`、Code `+818 B`、Global `-11 B`），距 `102,400 B` 硬限仍有 `5,381 B` 余量）。
3. **NBFP v1 零改动与诚实 1.0x 文本空间契约**：
   - 不改动 NBFP v1 帧头、opcode `0..3`、`NbQuad`（64B）与 Metal 校验器。
   - **文本空间四端统一（实证驱动）**：Metal 渲染器（`nb_metal_renderer.m:718,780`）对 `DrawShape` 以 `origin_x + glyph_pos * window_scale` 绘制 `1.0x` 逻辑字号位图，无每节点缩放矩阵。因此当节点或祖先存在 `scale != 1.0` 时，**全部 4 个文本消费端统一运行在「变换后文本锚点 `M(text_origin)` + `1.0x` 字形局部偏移」空间**：
     1. `DrawShape` 锚点经 `M` 变换，行剔除使用变换后锚点 + `1.0x` 字形 ink 包围盒（绝不乘 `M.sx/M.sy` 误剔可见字形）；
     2. `TextOverlay`（选区、下划线、光标）相对于变换后锚点使用 `1.0x` 局部偏移；
     3. `hit_test_text_input` 逆映射为 `(px - origin_x', py - origin_y')`（无 `text_scale` 除数，点击精确落回真实字形；拖选 `captured_text_origin_x/y` 沿用 P2.2 在 Pointer Down 时冻结的既有语义并明示限制）；
     4. `CaretGeometry.rect_pt` 原点按 `M(text_anchor) + local_caret.origin` 计算（严禁对已加偏移的 `cg.rect_pt.origin` 再乘 `M.s`），宽高保持 `1.0x`，`visible` 经呈现态祖先裁剪框重算。
   - **层级透明与非目标**：`encode_presented` 支持容器 `Opacity` 沿子树向下相乘（显式升级 Phase 1 单图元语义为逐图元层级透明乘法，非离屏组合成，重叠子图元各自独立混合；`Scene::encode` 快速路径仍保持原样）；本阶段不做 2D 旋转、不做布局尺寸弹簧、不做触控板橡皮筋（Opt-1）。

---

## 2. 无奇点闭式解析数学模型（`packages/nativebit/engine/spring.mbt`）

### 2.1 参数边界与净化

```moonbit
#derive(Eq, Debug)
pub(all) struct SpringConfig {
  stiffness : Double // 净化后 ∈ [1e-2, 1e6]，默认 300.0
  damping : Double   // 净化后保证 ζ >= 0.05 且 c <= 1e6，默认 30.0
  mass : Double      // 净化后 ∈ [1e-2, 1e4]，默认 1.0
  eps_pos : Double   // <= 0 或非有限时按属性单位取默认容差
  eps_vel : Double   // <= 0 或非有限时按属性单位取默认容差
}
```

- 预置档位：`SpringConfig::snappy()`（`k=420, c=34, m=1`）、`SpringConfig::gentle()`（`k=180, c=24, m=1`）、`SpringConfig::bouncy()`（`k=320, c=20, m=1`）、`SpringConfig::critical(stiffness)`（`c = 2 * sqrt(k * m)`）。
- **`SpringConfig::sanitize()` 强边界**：
  - 非有限或 `<= 0` 的 `stiffness`/`damping`/`mass` 回退默认值；
  - 钳位 `stiffness ∈ [1e-2, 1e6]`、`mass ∈ [1e-2, 1e4]`，保证 $\omega_0 = \sqrt{k/m} \in [10^{-3}, 10^{4}]$ 永不溢出；
  - 阻尼下界强制 $c \ge 0.1 \sqrt{k m}$（即阻尼比 $\zeta \ge 0.05$，杜绝 `c=1e-4` 导致 42 小时不收敛并饿死 `on_exit_done`），上界 `c <= 1e6`；
  - `eps_pos` 与 `eps_vel` **各自独立**校验：任一字段 `<= 0.0` 或非有限时独立回退为对应属性单位默认值，合法正值原样保留。
- **硬超时兜底**：若单次轨道 `t >= 30.0` s（30 秒仍因极端初速未达双 `ε`），直接吸附终态并进入 `TerminalAwaitingAccept`，保证有限时间终止。

### 2.2 按属性单位校准的双 `ε` 默认容差

| 属性分组 | 包含 `SpringProp` | 默认 `eps_pos` | 默认 `eps_vel` |
| :--- | :--- | :--- | :--- |
| **逻辑点 (`Pt`)** | `TranslateX`, `TranslateY`, `ShadowBlur`, `ShadowOffsetX`, `ShadowOffsetY`, `OutlineWidth`, `OutlineOffset` | `0.05` pt | `0.5` pt/s |
| **归一化标量 (`Opacity`)** | `Opacity` | `0.001` | `0.01` /s |
| **缩放 (`Scale`)** | `ScaleX`, `ScaleY` | `0.0005` | `0.005` /s |
| **线性预乘颜色 (`Color4`)** | `Bg`, `BorderColor`, `TextColor`, `OutlineColor`, `ShadowColor` | `0.001`（4 分量同判） | `0.01` /s |

### 2.3 全阻尼域判别式精确分流闭式解（纯 `Double`，零切换死区）

给定单调时间差 `dt_ns = if now_ns >= t0_ns { now_ns - t0_ns } else { 0UL }`：
- **$t = 0$ 精确直返**：若 `dt_ns == 0UL`，直接返回原始 `(x0, v0)`（绝不经 `target + (x0 - target)` 引入舍入误差）。
- 否则令 $t = \text{dt\_ns} \times 10^{-9}$、$d_0 = x_0 - x_{\text{target}}$、$\omega_0^2 = k/m$、$\omega_0 = \sqrt{\omega_0^2}$、$\gamma = c / (2m)$、判别式 $\Delta = \gamma^2 - \omega_0^2$（按实际符号分流，**仅当 $\Delta == 0.0$ 走重根临界式，消除人为切换带误差**）：

1. **欠阻尼（$\Delta < 0.0$）**：
   - 若 $\gamma t > 700.0$：直接返回 `(target, 0.0)`；
   - 否则 $\omega_d = \sqrt{-\Delta} > 0$，$u = \omega_d t$；
   - 定义平滑 $\text{sinc}(u)$：$|u| < 10^{-4}$ 用泰勒多项式 $1 - u^2/6 + u^4/120$，否则 $\sin(u)/u$；
   - 令 $C = \cos(u)$，$S = t \cdot \text{sinc}(u)$，$e = \exp(-\gamma t)$：
     $$d(t) = e \cdot \big(d_0 C + (v_0 + \gamma d_0) S\big), \qquad v(t) = e \cdot \big(v_0 C - (\gamma v_0 + \omega_0^2 d_0) S\big)$$
2. **精确临界阻尼（$\Delta == 0.0$）**：
   - 若 $\gamma t > 700.0$：直接返回 `(target, 0.0)`；
   - 否则 $e = \exp(-\gamma t)$：
     $$d(t) = e \cdot \big(d_0 + (v_0 + \gamma d_0) t\big), \qquad v(t) = e \cdot \big(v_0 - (\gamma v_0 + \omega_0^2 d_0) t\big)$$
3. **过阻尼（$\Delta > 0.0$，基于 `@math.expm1` 消除一切相消误差）**：
   - $s = \sqrt{\Delta} > 0$，快根 $r_2 = -(\gamma + s)$，防相消慢根 $r_1 = -\omega_0^2 / (\gamma + s)$（满足 $r_1 - r_2 = 2s$、$r_1 r_2 = \omega_0^2$、$2s + r_2 = r_1$）；
   - 若 $(-r_1) t > 700.0$：直接返回 `(target, 0.0)`；
   - $e_1 = \exp(r_1 t)$，令 $u = 2 s t$：
     - 当 $u > 700.0$（快模态完全衰减，$E = 1/(2s)$）：直接用 $2s + r_2 = r_1$ 消去速度相消：
       $$d(t) = e_1 \cdot \left(d_0 + \frac{v_0 - r_1 d_0}{2s}\right), \qquad v(t) = e_1 \cdot \frac{r_1 v_0 - \omega_0^2 d_0}{2s}$$
     - 当 $u \le 700.0$：令 $E = t \cdot (1 - u/2 + u^2/6)$（若 $u < 10^{-7}$）否则 $-\text{expm1}(-u) / (2s)$：
       $$d(t) = e_1 \cdot \big(d_0 + (v_0 - r_1 d_0) E\big), \qquad v(t) = e_1 \cdot \big(v_0 + (r_2 v_0 - \omega_0^2 d_0) E\big)$$
4. **极端非有限兜底**：若结果任一分量非有限，立即返回 `(target, 0.0)`。
5. **跨后端数值契约**：`moonbitlang/core/math` 在 `js` 委托宿主 `Math.*`、在 `native` 对 `sin`/`cos` 绑定 C `libm`、在 `wasm`/`wasm-gc` 走纯 MoonBit 实现；单后端两次运行逐 bit 确定；有界数学真值夹具（30s 硬超时前）采用混合容差 `|err| <= 1e-9 || |err| <= 1e-9 * |ref|` 验收，端点（`t=0` 与收敛终态）四后端逐 bit 一致。

### 2.4 线性预乘色彩插值与精确端点保留

- **输入编码**：`a = a_u8 / 255.0`，`c_pm = srgb_to_linear(c_u8 / 255.0) * a`（4 个 `Double` 分量）。
- **中间帧解码（保色相过冲）**：
  - 若原始 `a <= 1e-6`：返回 `Color::transparent()`；
  - 否则先用**未钳位的原始正 `a`** 解预乘 `c_lin = clamp(c_pm / a, 0.0, 1.0)`（保证 `a > 1.0` 过冲时不偏色），再将 `a` 钳位至 `[0.0, 1.0]`，经 Linear→sRGB 量化回 `u8`。
- **端点逐 bit 一致**：每个颜色通道保留原始打包的 `initial_color : @nb.Color` 与 `target_color : @nb.Color`；在 `t == 0` 直返 `initial_color`，在收敛吸附（`TerminalAwaitingAccept`）直返精确逻辑 `target_color`（保留 `rgba(r,g,b,0)` 的隐藏 RGB 位，且不受跨后端 `pow` 1-LSB 影响）。

---

## 3. 全冷侧数据结构与单写者所有权

### 3.1 独立表现层 `TransformStyle` / `TransformPatch`（不修改热 `PaintStyle`/`PaintPatch`）

```moonbit
#derive(Eq, Debug)
pub(all) struct TransformStyle {
  translate_x_pt : Float // 默认 0.0
  translate_y_pt : Float // 默认 0.0
  scale_x : Float        // 默认 1.0，净化钳位 >= 0.001
  scale_y : Float        // 默认 1.0，净化钳位 >= 0.001
  pivot_x : Float        // 默认 0.5，钳位 [0.0, 1.0]（仅基础层，禁止 StateDelta 改 pivot 防跳变）
  pivot_y : Float        // 默认 0.5，钳位 [0.0, 1.0]
}

#derive(Eq, Debug)
pub(all) struct TransformPatch {
  fields : UInt32        // bit0=tx, bit1=ty, bit2=sx, bit3=sy
  translate_x_pt : Float
  translate_y_pt : Float
  scale_x : Float
  scale_y : Float
}

#derive(Eq, Debug)
pub(all) struct TransformDelta {
  mask : StateMask
  patch : TransformPatch
}
```

- `Element[Msg]` 新增薄链式 API（并在 `Element::map` 中完整复制）：
  - `.translate(dx_pt, dy_pt)` / `.scale(sx, sy)` / `.scale_uniform(s)` / `.pivot(px, py)`
  - `.state_transform(mask, transform_patch)`（支持 `.state_transform(Hover, transform_patch().translate(0.0, -4.0).scale(1.02, 1.02))`）
  - `.spring(prop, config, initial?=None)`
- `FrameArena` 通过既有冷扩展 `ArenaColdData`（`focus_scope.mbt:61-70`）暴露：
  - `FrameArena::set_transform(node_idx, style, deltas)`
  - `FrameArena::set_springs(node_idx, specs)`
  - 未调用上述接口时（如 `examples/web_preview`），`ArenaColdData` 与 `SceneColdState` 零分配、零引用。

### 3.2 `SpringProp`、`SpringInitial`、`SpringSpec` 与去重规则

- `SpringProp` 覆盖 15 个可插值属性：`Bg`, `BorderColor`, `TextColor`, `OutlineColor`, `ShadowColor`, `Opacity`, `ShadowBlur`, `ShadowOffsetX`, `ShadowOffsetY`, `OutlineWidth`, `OutlineOffset`, `TranslateX`, `TranslateY`, `ScaleX`, `ScaleY`。
- `SpringInitial`：`None | Scalar(Double) | Color(@nb.Color)`。
- **边界规则（冻结）**：
  1. 同一节点重复声明同一 `SpringProp` 时 **last-wins** 去重；
  2. `SpringInitial` 类型与 `SpringProp` 不匹配或非有限时静默视为 `None`；`ScaleX`/`ScaleY` 的初始值钳位 `>= 0.001`；若净化后的 `initial` 与当前逻辑目标已满足双 `ε` 收敛，不生成活跃通道；
  3. 仅对**首次挂载**节点生效 `SpringInitial`：由 `SceneColdState.last_seen_gen : Array[UInt32]` 精确判定（**即使 `springs == None` 也在每帧最终同步时全量刷写所有存活槽位代次**，当某槽位在本帧最终同步时 `slot >= last_seen_gen.length() || last_seen_gen[slot] != self.slot_gen[slot]` 即为首次挂载；跨多次同帧 `reconcile` 仅在最终 `sync_spring_targets` 结束时刷写 `last_seen_gen`，绝不丢入场动画，也确保长期存活节点后来动态加 `.spring(..., initial=...)` 时从当前有效逻辑值起跳、不重播 `initial`）；
  4. 移除某节点的 `.spring(prop, ...)` 时，对应旧通道立即销毁并回归当前逻辑目标。

### 3.3 `SceneColdState` 弹簧与变换状态（全部 `pack_stable_id` 建键）

在 `SceneColdState` 中新增：
- `last_seen_gen : Array[UInt32]`（每帧最终同步全量维护，精确追踪首次挂载，0 字节进 `web_preview.wasm`）
- `exit_done_dispatched : Map[UInt64, Bool]`（直接挂在 `SceneColdState`，确保**零弹簧** `Exiting` 层同样精确派发一次 `on_exit_done`；**每次 `sync_cold_after_reconcile` 无论 `springs` 是否为 `None` 均无条件清扫已失效或不再带 `layer_flag_exiting` 的键**，杜绝无弹簧层反复开关内存泄漏）
- `mut hover_latched_owner : StableId` 与 `mut hover_latched_region : @nb.Rect?`（供 Runtime 独占悬停迟滞使用，热 `Scene::refresh_hover()` 永不触碰）
- `mut springs : SpringState?`（仅在节点声明过变换或弹簧时懒分配）

```moonbit
priv enum SpringPhase {
  Running
  TerminalAwaitingAccept
}

priv struct SpringChannel {
  id : StableId           // 完整 (idx, gen)
  prop : SpringProp
  mut config : SpringConfig
  is_color : Bool
  // 扁平 20-slot FixedArray[Double]：[0..4)=x0, [4..8)=v0, [8..12)=target, [12..16)=cur_x, [16..20)=cur_v
  buf : FixedArray[Double]
  mut initial_color : @nb.Color
  mut target_color : @nb.Color
  mut t0_ns : UInt64
  mut phase : SpringPhase
}

priv struct SpringState {
  // 节点声明（由 sync_cold_after_reconcile 从 ArenaColdData 重建）
  base_xforms : Map[UInt64, TransformStyle]
  xform_deltas : Map[UInt64, Array[TransformDelta]]
  specs : Map[UInt64, Array[SpringSpec]]
  // 每个挂弹簧节点的逻辑目标基线（有效逻辑值：含 TextStyle.color 回退）
  prev_logical_paint : Map[UInt64, PaintProps]
  prev_logical_xform : Map[UInt64, TransformStyle]
  // 稠密活跃通道表（含 Running 与 TerminalAwaitingAccept）+ O(1) 索引
  channels : Array[SpringChannel]
  channel_index : Map[(UInt64, Int32), Int32]
  // 稀疏呈现态覆盖（绝不写回 Scene.resolved_paints！）
  candidate_paints : Map[UInt64, PaintProps]
  candidate_local_xforms : Map[UInt64, TransformStyle]
  accepted_local_xforms : Map[UInt64, TransformStyle]
  // Accepted 帧中存在未收敛 Running 变换弹簧的完整节点集合（供 audit #2/#4 豁免）
  accepted_animating_xform_ids : Map[UInt64, Bool]
  // 本次提交候选帧中已进入 TerminalAwaitingAccept 的通道键，仅在对应 Accepted 时退休
  submitted_terminal_keys : Array[(UInt64, Int32)]
}
```

- **单写者与防污染铁律**：
  - `Scene.resolved_paints[slot]` **永远只存逻辑解析值**（由 `sync_slot_state_and_resolve` 独占维护），`evaluate_springs` 绝不写回 `Scene.resolved_paints[slot]`、`paints[slot]` 或 `StyleTable`。
  - 有效逻辑目标计算：`effective_logical_paint(slot)` 读取 `self.resolved_paints[slot]`，且对 `Text` 节点在 `!has_text_color` 时以 `self.text_styles[slot].color` 补全 `text_color`；按每个 `SpringProp` 独立比对变更（改 `Bg` 绝不重设未变的 `Opacity` 通道）。
  - 呈现态标志：`candidate_paints[pk]` 在存在任一活跃 Quad 属性通道（`Bg`/`BorderColor`/`Shadow*`）时强制 `has_quad = true`，存在活跃 `TextColor` 通道时强制 `has_text_color = true`；收敛吸附并移除通道后自动恢复精确逻辑标志。

---

## 4. 统一 2D 表现层仿射变换与几何消费边界

### 4.1 唯一变换合成函数（局部存储 + 双坐标递归，经三模型验证零重复计入）

```moonbit
#derive(Eq, Debug)
pub(all) struct Affine2D {
  tx : Double
  ty : Double
  sx : Double // 严格正有限（单节点局部缩放投影 >= 0.001；多层嵌套乘积保持正有限）
  sy : Double // 严格正有限
}
```

- 仅存节点局部 `TransformStyle`（不在 Map 里为 5,000 个未变换子孙建条目）；**每次求值写入 `candidate_local_xforms` 时，对局部呈现缩放执行 `max(0.001, raw_scale)` 投影**（内部解析轨道 `cur_x/cur_v` 保持未钳位连续，防 `bouncy` 负过冲反转矩形或掏空裁剪，同时保 $C^1$ 重设精度）。
- 全部 DFS 遍历均同时携带 **未变换布局原点 `(layout_ox, layout_oy)`** 与 **父级累积变换 `P : Affine2D`**（绝不将 `M(origin)` 传作子节点的布局原点！）。
- 对节点 `slot`（布局矩形 `(r.x, r.y, r.w, r.h)`，布局原点 `ox = layout_ox + r.x`, `oy = layout_oy + r.y`）：
  - 若节点在 `local_xforms` 中无条目或为单位变换：`M = P`；
  - 否则取局部 `(dx, dy, lsx, lsy, piv_x, piv_y)`（`lsx, lsy >= 0.001`），计算枢轴 $p_x = o_x + \text{piv}_x \cdot r.w$、$p_y = o_y + \text{piv}_y \cdot r.h$，局部仿射 $L = (p_x + dx - l_{sx} p_x,\; p_y + dy - l_{sy} p_y,\; l_{sx},\; l_{sy})$，与父级复合 $M = P \circ L$：
    $$M.s_x = P.s_x \cdot L.s_x, \quad M.s_y = P.s_y \cdot L.s_y, \quad M.t_x = P.t_x + P.s_x L.t_x, \quad M.t_y = P.t_y + P.s_y L.t_y$$
  - 若复合结果出现非有限值则安全回退为 `parent`（保留父级坐标系）。
  - 子节点布局原点继续由既有 `self.child_origin_d(slot, ox, oy)`（含普通滚动与 `VirtualList` `Double` 虚拟原点）得出，变换参数传入 `M`。

### 4.2 全仓 6 处 `child_origin_d` / 几何消费端逻辑 vs 呈现归属总表

| 消费端 | 坐标系 | 说明与保护措施 |
| :--- | :--- | :--- |
| **`Scene::encode_presented`** | **呈现 (`M` + 层级 `eff_opacity`)** | 仅当存在非单位 `candidate_local_xforms`、非空 `candidate_paints` 或任一容器 `opacity < 1.0` 时调用；否则走零改动快速 `Scene::encode`。`NbQuad`/outline/`Clip` 经 `M` 映射；`DrawShape` 与 `TextOverlay` 用变换后锚点 + `1.0x` 偏移；`eff_opacity <= 0.0` 跳过绘制。 |
| **`accepted_hits` / `hit_test_accepted`** | **呈现 (`accepted_local_xforms`)** | 严格在 `Accepted` 提升 `accepted_local_xforms` **之后**发布一次；`AcceptedHitEntry.rect` 为 `M(node_rect)`、`clip` 为父呈现裁剪、`inner_clip` 为本节点 `M` 裁剪；`has_style_deltas` 设为 `self.style_ids[slot] >= 0 || has_xform_deltas(pk)`（确保仅有 `.state_transform(Hover, ...)` 的无动作 `div` 在初始单位变换下也可命中）；`text_origin_x/y` 为内部 `text_slot` 经其自身 `M` 映射后的锚点。 |
| **悬停准入区锁存（限定变换驱动节点，防振荡且不卡普通布局位移）** | **呈现准入 + 事件路径与 Accepted 双钩子锁存** | 仅对自身或祖先存在 `Hover` `transform_deltas` 或活跃变换弹簧的节点启用锁存（普通无变换节点/应用不启用锁存，布局位移后悬停行为与基线 100% 一致），且绝不修改热 `Scene::refresh_hover()`。首次准入悬停时同时记录上一 `Accepted` 帧裁剪准入区 `hover_latched_region` 与未变换逻辑矩形 `hover_latched_logical_rect`；仅当节点存活可交互、未受滚动/惰性屏蔽、**未变换逻辑矩形未发生布局位移**、指针位于 `union(锁存区, 当前呈现裁剪区)` 且按精确 DFS/层序无更高层可交互节点遮挡（支持节点被自身悬停变换移出裁剪框而不失活振荡）时保持权威悬停态；一旦逻辑布局位移、滚轮/惰性屏蔽、更高层遮挡或离开锁存并集即刻释放锁存并重新探测。点击/焦点/滚轮仍严格查呈现矩形。 |
| **`OutsideClick`（`AcceptedLayerEntry` 独立冻结裁剪区）** | **逐裁剪区精确并集（免受 `accepted_hits` 压缩移位）** | `AcceptedLayerEntry` 在 `Accepted` 时直接冻结独立 `clipped_regions : Array[Rect]`（每个为 `e.rect ∩ e.clip`，不再持有指向 `accepted_hits` 的易失下标区间，彻底免受 `Open -> Exiting` 压缩 `accepted_hits` 后 `Retry` 帧下标错位），并分别冻结经祖先裁剪后的逻辑/呈现锚点可见区（`anchor_rect ∩ anc_clip`），绝不让被 `Overflow::Clip` 裁掉的不可见锚点或子区域误吞外部点击（`place()` 仍使用未裁剪原始锚点）。 |
| **`CaretGeometry` / `sync_ime_geometry`** | **呈现（`M(text_anchor) + local_caret`）** | 在所有可变阶段与 `evaluate_springs_and_xforms` 之后，以纯只读后处理重新读取最终 `ime_owner` 的内部 `text_slot`、其组合 `M`、逻辑文本锚点 `text_anchor` 与字形局部光标 `local_caret`，计算 **`M(text_anchor) + local_caret.origin`**，宽高保 `1.0x`，用呈现态祖先裁剪重算 `visible`，并在 `Accepted` 后当 `(session, utf16, rect_pt, visible)` 任一变化时发布。 |
| **`audit_scene` #2 重叠 & #4 聚焦离屏** | **呈现 + 活跃弹簧豁免** | #2 重叠按对豁免（`a` 或 `b` 或任一祖先位于 `accepted_animating_xform_ids` 则跳过）；#4 离屏 Warn 改查 `Accepted` 冻结的 `presented_rect(focused)`（缺省回退 `abs_rect`），若聚焦节点或祖先在 `accepted_animating_xform_ids` 则豁免 Warn；#1/#4 Hard/#5/#6 永不豁免。 |
| **`place()` / `abs_rect()` / `collect_focusable_slots` / `audit #2 零尺寸` & `#3 文字溢出` / `dump_tree()` / `PersistSlice`** | **纯逻辑布局（不变）** | 防止锚点定位与弹簧互相反馈振荡；保持 `dump_tree` 黄金文件与 `PersistSlice`（不含任何瞬态 `SpringState`）零破坏。新增只读 `Scene::presented_rect(id) -> @nb.Rect?` 严格读取最近一次 `Accepted` 发布冻结的呈现矩形（优先查 `accepted_hits` 冻结槽位，并对 `focused_node` 与活跃锚点在发布时一并冻结至 `accepted_extra_presented_rects` 以覆盖裁出视口情形；未发布 ID 返回 `None`，绝不读取同代 `Retry` 后的实时 `rects`/滚动）。 |

---

## 5. 帧管线时序、状态机与退出层闭环

### 5.1 `Runtime::frame_with_host(events, now_ns, ...)` 严格顺序

1. **全部可变逻辑阶段（严格在弹簧求值之前完成，杜绝布局/滚动反覆写）**：
   - 事件消费（Pointer 后紧跟 Runtime 独占的 `sync_hover_latch_after_pointer` 锁存上一 `Accepted` 准入区并恢复权威悬停态 / Scroll 释放悬停锁存 / Key / Signal）→ 惯性步进 → 后台流排空 → `reconcile_and_check_ime` → `publish_ime_model_channel` / `sync_cursor` → `font_epoch` 同步 → `run_layout` → `PersistSlice`/ScrollRequests → VL 桶收敛 → `place_overlays_with_anchor_lost` → `settle_focus_scopes` → **`apply_text_edit_overlay`（含 `auto_reveal` 滚动与后续 `place_overlays_with_anchor_lost`）**。
2. **逻辑目标同步 `scene.sync_spring_targets(now_ns)`（在遮挡判断之前运行）**：
   - 清理失效槽位（`!self.is_valid(id)`）与被移除的 `.spring(prop)`；
   - 对比每声明节点的有效逻辑目标（Paint + Transform）与 `prev_logical_*`：
     - **首次挂载**（`last_seen_gen` 判定）：若有合法 `initial` 且未收敛，创建 `Running` 通道 `(x0 = initial, v0 = 0, t0_ns = now_ns, target = logical)`；
     - **目标变更**：
       - 若通道处于 `Running`：在 `now_ns` 采样原曲线 `(x_cur, v_cur)`，重锚 `(x0 = x_cur, v0 = v_cur, t0_ns = now_ns, target = new_target)`（严格 $C^1$ 连续）；
       - 若通道处于 `TerminalAwaitingAccept`（例如终帧 `Retry` 或遮挡期间收到新目标 `B -> C`）：切回 `Running`，以 `(x0 = old_target, v0 = 0, t0_ns = now_ns, target = new_target)` 启动新轨迹，绝不被下一次 `Accepted` 误删；
       - 若无通道：从 `(x0 = prev_logical, v0 = 0, t0_ns = now_ns, target = new_target)` 启动 `Running` 通道；
     - **仅 `SpringConfig` 变更（目标未变且 `Running`）**：在 `now_ns` 采样 `(x_cur, v_cur)` 并以新 `config` 重锚，避免跳变；
     - **`Retry` 帧目标未变**：不改 `t0_ns`、不重锚。
   - 刷新 `last_seen_gen`（全量覆盖所有存活槽位，即使 `springs == None`）并更新 `prev_logical_*`；同时若 `sync_cold_after_reconcile` 未清扫，补充确保 `exit_done_dispatched` 无残留失效键。
3. **遮挡闸门 `if self.occluded { return None }`**：
   - 遮挡期不推进呈现求值、不提交、不清除 `TerminalAwaitingAccept`、不派发 `on_exit_done`；`needs_tick()` 返回 `false`（0 CPU 唤醒）。曝光（`WindowExposed`）恢复后以新 `now_ns` 一步重算。
4. **候选求值 `scene.evaluate_springs_and_xforms(now_ns)`**：
   - 遍历 `channels`：
     - `Running` 通道在 `now_ns` 闭式求值 `(x, v)`；若全部分量同时满足双 `ε`（或 `t >= 30.0` s），吸附至精确逻辑 `target` 并置 `phase = TerminalAwaitingAccept`；
     - `TerminalAwaitingAccept` 通道直接输出精确逻辑 `target`（速度 `0.0`）并记入 `submitted_terminal_keys`；
   - 生成稀疏 `candidate_paints` 与 `candidate_local_xforms`（含静态非单位变换与动画变换，局部呈现缩放投影 `max(0.001, raw)`）；
   - **关键提交门禁**：只要存在任一 `Running` 或 `TerminalAwaitingAccept` 通道，必须调用 `self.scene.mark_dirty(@engine.dirty_paint)`（彻底根除第 $k+1$ 帧因 `dirty == 0` 停顿活锁！）。
5. **空闲早退检查**：`if (dirty & (dirty_paint | dirty_scroll)) == 0U { return None }`。
6. **只读呈现态 IME 光标物化**：若 `self.ime_owner.is_present()`，重新基于最终存活的 `ime_owner`、其内部 `text_slot`、当前 `shaped`、逻辑文本锚点 `text_anchor` 与字形局部光标 `local_caret`，计算 `M(text_anchor) + local_caret.origin`（保持 `1.0x` 宽高）并按呈现态祖先裁剪重算 `cg.visible`。
7. **编码与提交**：若 `scene.needs_presented_encode()` 为真则调用 `scene.encode_presented(...)`，否则调用原零改动 `scene.encode(...)` → `submit(pkt)`。
8. **提交后单次原子结算**：
   - **`Accepted`**：
     1. 提升 `accepted_actions = pending_actions`、`last_accepted_packet = Some(pkt_snapshot)`；
     2. **先**提交弹簧状态 `scene.commit_springs_accepted()`：无条件将 `candidate_local_xforms` 提升到 `accepted_local_xforms`（即使为空也清空旧变换！），仅退休 `submitted_terminal_keys` 中仍处于 `TerminalAwaitingAccept` 的通道，重建 `accepted_animating_xform_ids`；
     3. **单次发布命中与悬停**：调用 `scene.on_submit_result_presented(Accepted, ...)`（或无 layer_stack 且无变换/弹簧时走原 `on_submit_result`），确保在最终层过滤 + `accepted_local_xforms` 下**恰好发布 1 次** `accepted_hits`、`accepted_layers` 与 `accepted_keymap`，再经 `refresh_hover_presented()` 执行**恰好 1 次**带准入区锁存的悬停刷新（若产生新悬停目标，仅保留 `dirty_paint` 留待下帧触发弹簧）；
     4. 发布 `sync_ime_geometry`（比较 `(session, utf16, rect_pt, visible)`，支持仅可见性变化同步）；
     5. **`Exiting` 层 `on_exit_done` 精确一次单帧单派发**：按稳定层序扫描 `accepted_layers` 中带 `layer_flag_exiting` 的层；仅当其物理子树（`is_slot_in_subtree(ch.id.idx, layer.id.idx)`）下剩余 `Running`/`TerminalAwaitingAccept` 通道数为 `0`（逻辑子菜单各层独立判定自身物理子树）、`!exit_done_dispatched[layer_pk]` **且 `accepted_actions.dispatch_overlay_exit_done(scope, slot)` 返回 `Some(msg)`** 时，置 `exit_done_dispatched[layer_pk] = true`、调用 `dispatch_msg(msg)` 并**立即结束本帧退出派发**（若前层回调为 `None` 则跳过继续扫描，绝不饿死后续带回调的退出层；每 `Accepted` 帧至多实际派发 1 条退出完成消息，`dispatch_msg` 保证 `dirty_view` 与下一帧重算，彻底消除跨层脏状态竞态）。
   - **`Retry` / `NeedFull` / `NeedReshape`**：
     - 保留 `TerminalAwaitingAccept` 与 `t0_ns`，清空 `submitted_terminal_keys`，绝不提升 `accepted_local_xforms`，绝不发布 `sync_ime_geometry`，绝不派发 `on_exit_done`；沿用现有 `on_submit_result` 脏位与字形失效分支。
   - **同 key 退出中途重开（`Exiting -> Open`）**：
     - 业务切回 `Open` 后，`reconcile` 复用 `StableId` 清除 `layer_flag_exiting` 与 `exit_done_dispatched[layer_pk]`；
     - 立即恢复实时 `inert_floor` 与候选 AutoFocus（`accepted_hits`/`accepted_keymap` 严格在下一 `Accepted` 帧生效，绝不在 `Retry` 帧提前开放）；
     - 退出中的通道在 `sync_spring_targets` 检测到目标切回打开态，$C^1$ 速度连续反向追回，待发 `on_exit_done` 彻底取消。

### 5.2 `Runtime::needs_tick()` 精确增量修改（`element/runtime.mbt:253-263`）

严格保留现有全部 6 项唤醒条件，仅追加 `|| self.scene.has_active_springs()`：

```moonbit
pub fn[State, Msg] Runtime::needs_tick(self : Runtime[State, Msg]) -> Bool {
  !self.occluded &&
  (
    self.scene.dirty_flags() != 0U ||
    self.scene.has_active_scroll_inertia() ||
    self.scene.has_pending_scroll_settle() ||
    !self.pending_scroll_requests.is_empty() ||
    self.has_pending_streams() ||
    self.pending_overlay_recheck ||
    self.scene.has_active_springs()
  )
}
```

---

## 6. `ActionEntry` 与 `element/overlay.mbt` 接线清单

1. `element/element.mbt`：
   - `ActionEntry[Msg]` 新增 `overlay_exit_done : Msg?`；
   - `ActionTable::dispatch_overlay_exit_done(scope, slot) -> Msg?`；
   - `Element::map` 同步复制 `springs`/`transform`/`transform_deltas` 并映射 `overlay_exit_done`。
2. `element/overlay.mbt:221`：
   - 当 `is_exiting == true` 且 `entry.on_exit_done is Some(_)` 时，构建 `Some({ ..ActionEntry::empty(), overlay_exit_done: entry.on_exit_done })`（`lower_node` 自动标为 `ctrl_scroll_only`，`scope_flags` 恒为 `0U`，`republish_layer_hits` 跳过 `layer_flag_exiting`，零命中/零键位/零 `audit#5` 泄漏）。

---

## 7. P2.10 退出门禁清单

| 维度 | 验证场景与硬标准 |
| :--- | :--- |
| **数学与全阻尼精度** | 欠阻尼、临界、近临界（含极端 `k=1e6, m=0.01, c=200.00000000010002` 与 $\zeta = 1 \pm 10^{-6}$）、过阻尼（$\zeta = 50$ 与 $u > 700$）、$t=0$ 精确直返、极大 $t$（$10^{10}$ s）与极端输入 `k=1e308, m=1e-4, c=1e-4` 净化、`now_ns < t0_ns` 钳位：四后端全绿，有界真值夹具（30s 前）满足 `|err| <= 1e-9 || |err| <= 1e-9 * |ref|`，零 `NaN`/`Inf`，30s 硬超时必收敛；`bouncy` `scale 10→1` 负过冲投影 `>= 0.001` 不翻转矩形。 |
| **速度连续与状态机** | (a) 运行中多轮反向重设与 `SpringConfig` 切换：切点 `|Δx| < 1e-9 && |Δv| < 1e-9`；(b) `A→B` 达标吸附 → `Retry` → `WindowOccluded`（`needs_tick()==false`）→ 遮挡期间目标改为 `C` → `WindowExposed` → `Accepted`（`C` 轨迹不被误删，直到 `C` 收敛 `Accepted` 后 `needs_tick()==false`）；(c) 纯弹簧唤醒连跑至收敛（验证第 $k+1$ 帧不因 `dirty==0` 卡死）。 |
| **色彩与层级透明** | (a) 线性预乘透明→白无黑边、过冲保色相、端点含 `rgba(255,255,255,0)` 逐 bit 相等；(b) `paint=None` + `.hover_bg` 离焦平滑淡出（`has_quad` 保持至收敛）；(c) `TextColor` 未覆写时从 `text_styles.color` 起跳并平滑回退；(d) 父容器 `Opacity` 弹簧同步淡入淡出所有子节点。 |
| **Hover 锁存与无动作变换** | (a) 仅有 `.state_transform(Hover, ...)` 的无动作 `div` 在初始单位变换下可命中并触发动画；(b) 按钮 `.state_transform(Hover, translate(0, -4))` 与「未悬停 `+100` → 悬停 `0`」在静止指针与微移指针下均稳定收敛、**零振荡**，终帧 `Accepted` 后 `needs_tick()==false`。 |
| **变换与文本 1.0x 同源** | (a) 静态 `.translate(12, 0)`（无 `.spring`）正确走 `encode_presented` 与呈现态命中；(b) 嵌套滚动 + `VirtualList` + `scale` 下 `encode_presented`、`accepted_hits`、`OutsideClick` 逐裁剪区精确并集（空白间隙正确关闭）、1.0x 文本命中与 `M(text_anchor) + local_caret`（含滚出裁剪 `visible=false` 同步）严格对齐；(c) 同代重布局 + `Retry` 绝不污染 `presented_rect`、`accepted_hits` 与 IME 几何；(d) 终帧回归单位变换时清空 `accepted_local_xforms`。 |
| **退出层契约与零泄漏** | (a) `Exiting` 层退场动画期间零命中/零键位/零 `audit#5`，终帧 `Accepted` 单帧至多实际派发 1 次 `Some(msg)` `on_exit_done`（两层同帧完成且 A 重开 B 时 B 不被误删；前层回调为 `None` 时不饿死后层 `Some(msg)`）；(b) 零弹簧 `Exiting` 层反复挂载/退出/删除 50 次，`exit_done_dispatched` 长度归零零泄漏；(c) 同 key `Exiting -> Open` 中途重开取消 `on_exit_done` 并速度连续反向追回。 |
| **`audit_scene` 与槽回收** | (a) 变换弹簧运动中豁免 #2 重叠与 #4 离屏 Warn（Hard 永不豁免），终帧 `Accepted` 后恢复全检（含静态 `translate` 移出视口检出 #4 Warn）；(b) 动画中途销毁子树并复用槽位零串台；(c) 100 次 Hover/Theme 动画循环后 `style_table_live_count` 零增长、活跃通道数归 0。 |
| **体积、RC 与 CI 红线** | `examples/web_preview.wasm`（release `--strip`）硬锁 `< 102,400 B`、零导入、新增函数数为 `0`（实测 `97,019 B`，函数数保持 `484` 零增加，`+1,456 B` 段分布：Type `+649 B` / Code `+818 B` / Global `-11 B`）；`packages/nativebit/engine/pkg.generated.mbti` 符合 R1/R2/R3；四后端 Debug/Release + `MTL_DEBUG_LAYER=1` + CI Python 护栏全绿；`apps/workbench` 接入弹簧动效并新增毫秒步进 `--script` 确定性回放门禁。 |
