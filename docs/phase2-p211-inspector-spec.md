# NativeBit Phase 2 · P2.11 协商渲染与只读检查器

本文展开[第二批规范](phase2-batch2-spec.md) §3.2，保留 `41d83a2` 基线上的 v3 设计和 macOS 验证记录。现行 [NBEX 帧编码器](../packages/nativebit/engine/packet_ext_encode.mbt)还支持 [Phase 3](phase3-spec.md) 增加的 `SurfaceQuad`。应用可通过 [Image](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/image.mbt) 显示自己管理的表面。只读检查器属于 macOS 工作台。后续的[代码文本着色](phase7.md#73-代码排版与-json)由平台排版与普通 `DrawShape` 路径完成，无须新增 NBEX 能力位。

在仓库根目录运行 `moon test --target all packages/nativebit/signal/ext_parity_test.mbt packages/nativebit/signal/surface_inflight_test.mbt` 可以复核运行时的协商与表面提交。宿主绘制另按 [macOS 命令](../README.mbt.md#macos)验证。

> **实施状态**：**已完成并合入 `main`（`d198b23`）** — Phase A（`engine/`）、Phase B（`platform/macos/`）、Phase C（`element/`、`base/inspector_panel.mbt`、`apps/workbench/` 与 CI 门禁）全部落盘并通过跨模型代码评审（Codex & Claude 均 **PASS**）。实测：四后端 Debug/Release `104/104`（native `101 + 3 unsupported`）、`MTL_DEBUG_LAYER=1` 原生 `23/23`、`test_f3_key_norm` `9/9`、workbench 全部 9 条 `--script`（含 `inspector-ext`）、`examples/web_preview.wasm` 实测 **`97,212 B`**（`484` 定义函数、`0` imports、余量 `5,188 B`）。未实测项：物理鼠标/键盘人工交互会话中的前台 `NSPanel` 实操体验与远端 Linux/Windows CI runner。

---

## 1. 硬性约束、DCE 隔离与向后兼容契约

1. **NBFP v1 主包零破坏**：
   - `base_v1_bytes` 的 64B `NbFrameHeader`、32B `NbCmdWire`（opcode `0..3`）、64B `NbQuad`（`reserved@60 == 0`）与空 sidecar 时的 `nb_validate_packet_v1`（现位于 [Apple 共享渲染器](../platform/apple/native/nb_apple_metal.m)）保持 **100% 原样**。
   - 旧宿主、`decode_packet`、`nbfp_to_svg` 与 `examples/web_preview.wasm` 可无损读取任意 `base_v1_bytes`；当有效协商能力 `effective_caps == 0U` 或场景未使用任何扩展能力时，`sidecar_bytes` 为空（0 字节）。
2. **RC 三原则（R1/R2/R3）**：
   - `packages/nativebit/engine/packet_ext.mbt`、`packages/nativebit/engine/icon_port.mbt` 与 `packages/nativebit/engine/inspector.mbt` 严格遵守零闭包、零 trait object（仅沿用 `TextLayoutPort` 同款泛型约束 trait `IconPort`）、零用户泛型结构、仅标量与代际 `StableId` / `UInt32` 句柄。
3. **`examples/web_preview.wasm` 零热路径污染与体积硬限（基线 `97,019 B` / `484` 函数 / `0` imports，硬锁 `< 102,400 B`，余量 `5,381 B`）**：
   - **热路径结构与函数零改动**：`LayoutStyle`、`PaintStyle`、`PaintPatch`、`PaintProps`、`StyleTable`、`AcceptedHitEntry`、`PointerOutcome`、`FrameArena` 热字段与 `push_box`/`push_text`、`Scene::write_node_fields`、`Scene::free_subtree`、`Scene::encode`、`Scene::apply_pointer`、`Scene::apply_scroll`、`Scene::hit_test_*_accepted`、`Scene::refresh_hover` **全部保持原样、绝不读取 `self.cold`**。
   - **热 `Scene::on_submit_result` 零冷引用**：`packages/nativebit/engine/runtime.mbt:1111-1146` 中对 `UnsupportedFeature` / `NeedIconRefresh` 分支仅操作热字段（绝不调用 `discard_springs_submitted()`）；所有弹簧与扩展状态清理严格留在 Runtime 独占的 `Scene::on_submit_result_presented` 中。
   - **Runtime 独占扩展命中入口**：所有圆角裁剪命中判定全部收敛至 Runtime 独占的 `Scene::apply_pointer_ext`、`Scene::apply_scroll_ext`、`Scene::hit_test_accepted_ext`（共用单一谓词 `Scene::hit_admits_ext`）及 `refresh_hover_presented` / `check_outside_click_accepted`，`examples/web_preview.wasm` 静态不可达，保证 `484` 函数数零增加、`0` imports、体积严格 `< 102,400 B`（实施后以实测字节数为准）。
   - **复用既有字段与冷侧容器类型**：
     - 圆角裁剪 opt-in 复用 `control_flags : UInt32` 第 6 位：`pub let ctrl_clip_rounded : UInt32 = 1U << 6`；
     - 冷侧扩展表复用 `ArenaColdData` / `SceneColdState` 中已存在的 `Map[Int32, UInt32]`、`Map[UInt64, UInt32]`、`Array[Float]`、`Array[Int32]`、`Array[@nb.Rect]`，最小化 wasm-gc `type` 段开销。
4. **ARC 与线程安全（macOS 原生宿主）**：
   - 全部 `.m` 文件继续 `-fobjc-arc -Wall -Wextra -Werror` 编译；每个 `NbResourceDomain` 的 icon 注册表、atlas 分配/驱逐/回滚及 GPU blit/submit 在其独立锁下原子执行；`[layer nextDrawable]` 绝不在持有资源锁时调用。

---

## 2. 能力协商、`SubmitResult` 扩展与 `NBEX` v1 线格式

### 2.1 能力位掩码与状态码分类

- **能力位掩码（`UInt32`，C 与 MoonBit 逐 bit 一致）**：
  ```moonbit
  pub let host_cap_none : UInt32 = 0U
  pub let host_cap_rounded_clip : UInt32 = 1U << 0  // 1U
  pub let host_cap_r8_icon_atlas : UInt32 = 1U << 1 // 2U
  // bits 2..31 保留为 0
  ```
  - macOS 宿主导出 `uint32_t nb_host_app_caps(int64_t app_handle)`：Metal 管线就绪时返回 `3U`（`NB_CAP_ROUNDED_CLIP | NB_CAP_R8_ICON_ATLAS`），无 Metal 设备时返回 `0U`。
- **`SubmitResult`（`packages/nativebit/engine/types.mbt` 与 `nb_host.h` 逐码一致）**：
  ```moonbit
  pub(all) enum SubmitResult {
    Accepted            // 0
    Retry               // 1: 瞬时竞争 / 不可用 drawable / 结构损坏包
    NeedFull            // 2: 视口像素尺寸、scale 或 FULL_CLEAR 失配
    NeedReshape         // 3: 文本 shape_id / font_epoch 失效（仅文本域！）
    UnsupportedFeature  // 4: 不可重试的能力/版本/超深扩展拒绝（粘性降级）
    NeedIconRefresh     // 5: 图标 icon_id / icon_epoch 失效（仅图标域，绝不丢弃文本 shapeTable！）
  }
  ```
- **全仓穷举 `SubmitResult` 匹配点清单**（严禁漏匹配落入 `_ => Retry`）：
  1. [提交结果解码](../packages/nativebit/platform/macos/host.mbt) 的 `decode_submit_code`：显式解码 `4 => UnsupportedFeature`, `5 => NeedIconRefresh`；
  2. `packages/nativebit/engine/runtime.mbt:1111-1146`（热 `on_submit_result`）：
     - `UnsupportedFeature`：`clear_dirty(dirty_paint | dirty_scroll); self.mutated_since_accept = true`；
     - `NeedIconRefresh`：`mark_dirty(dirty_paint); self.mutated_since_accept = true`（**绝不**清 `shaped`、**绝不**置 `font_epoch = 0`、**绝不**触碰 `dirty_layout`）；
  3. `packages/nativebit/engine/spring_submit.mbt`（`on_submit_result_presented`）：非 `Accepted` 先调用 `discard_springs_submitted()` 再委托 `on_submit_result`；
  4. `packages/nativebit/engine/script.mbt:6-11`、`element/script_replay.mbt:58-66`、`element/agent_stdio.mbt:96-104`：补齐 `UnsupportedFeature` / `NeedIconRefresh` 关键字与分支；
  5. `apps/workbench/main.mbt:1849-1858`（及原 demo 宿主循环）：显式处理 `UnsupportedFeature`（不排程 8ms 重试）与 `NeedIconRefresh`（复用 Runtime 统一有界预算，主循环不再无限重提），且 `nb_host_window_submit_ext` 在所有提前返回路径均写入 `ctx.liveResizeLastSubmit = res`（保留 `nb_window_macos.m:1433-1451` 的独立 `has_more_events` 排空不变）。

### 2.2 单帧有界事务结算、粘性降级与防活锁闭环

`Runtime::frame_with_host_ext` 将整帧提交（含可能的同帧回退重编码）视为**单一原子事务**：

1. **中间拒帧绝不提前结算**：
   - 在同帧发生 `UnsupportedFeature` 降级重提或 `NeedIconRefresh` 图标重解析重提时，**严禁**对中间被拒的尝试调用 `on_submit_result_presented`（否则会清空 `submitted_terminal_keys`，导致终帧退出弹簧在回退 `Accepted` 帧遗漏退休与 `on_exit_done`！）；
   - 仅对本帧的**最终 `SubmitResult`** 调用恰好一次 `on_submit_result_presented`，并仅当最终结果为 `Accepted` 时才发布 `accepted_actions`、`last_accepted_packet`/`last_accepted_sidecar`、弹簧退休、Inspector 快照、IME 几何与 `on_exit_done`。
2. **`UnsupportedFeature` 粘性降级（每帧至多 1 次降级重提）**：
   - 收到 `UnsupportedFeature` 后：若本次提交携带非零 `sidecar_required_caps`，执行 `self.effective_caps = self.effective_caps & sidecar_required_caps.lnot()`；否则置 `self.effective_caps = 0U`；
   - 若 `effective_caps` 确实降低，立即用降级后的 `effective_caps` 重新编码并调用 `submit_ext` **至多 1 次**（降级至 `0U` 即纯 `base_v1` + 0 字节 sidecar，使活跃弹簧与 UI 正常推进收敛，不冻结）；
   - 若 `effective_caps == 0U` 后仍收到 `UnsupportedFeature`，置 `self.unsupported_feature_halted = true`（`Runtime::needs_tick()` 门控为 `!self.occluded && !self.unsupported_feature_halted && (...原有全部 7 项...)`），直到显式调用 `set_host_caps(caps)` 重新协商（或收到新外部输入/`dispatch_msg`/`set_viewport` 解除 halt 但保持已降级的 `effective_caps`）。
3. **`NeedIconRefresh` 同帧有界恢复与自动降级（共享单一总预算）**：
   - 首次收到 `NeedIconRefresh`：对缓存条目调用带期望纪元的原子释放 `icon_port.release_icon(entry.icon_id, entry.icon_epoch)`（由宿主在域锁内原子比对 `domain.iconEpoch == expected_epoch` 后才移除，绝不误删新 epoch 复用的 `icon_id`），清空 `icon_cache`，同步 `cached_icon_epoch = icon_port.icon_epoch()`，重新解析活跃图标并重编码提交 **至多 1 次**；
   - 若同帧二次提交仍返回 `NeedIconRefresh`（例如宿主释放了单个句柄却未 bump epoch）：粘性禁用 `effective_caps &= host_cap_r8_icon_atlas.lnot()`，再用纯占位 quad 重编码提交 **最后 1 次**（总计单帧有界 `<= 3` 次尝试），保持降级直到 `icon_port.icon_epoch()` 变化或显式调用 `set_host_caps`；整个过程**绝不触碰文本 `shapeTable` 或布局**。

### 2.3 统一纯前置校验与非空 `NBEX` 严格基础包对齐（C 与 MoonBit 逐条一致）

无论是窗口路径 `nb_host_window_submit_ext`（**严格在 `[layer nextDrawable]` 之前执行**）还是离屏路径 `nb_host_offscreen_submit_ext`，均调用同一纯校验函数 `nb_validate_ext_packet(...)`（无锁、零分配、零 drawable、零图集修改），按以下**确定性优先级**返回：

1. **阶段 P1（基础包与 Sidecar 魔数/尺寸/版本）**：
   - 先运行 `nb_validate_packet_v1(base_bytes, base_len, &base_hdr)`；非法返回 `NB_SUBMIT_RETRY`（1）；
   - 若 `sidecar_len == 0`（允许 `sidecar_bytes == NULL`）：保持既有 legacy v1 语义跳过 sidecar，直接进入 P3；
   - 若 `sidecar_bytes == NULL` 或 `sidecar_len < 32`：返回 `NB_SUBMIT_RETRY`（1）；
   - 用 `memcpy` 读取 32B `NbSidecarHeader`：
     - `magic != 0x5845424EU`（`"NBEX"`）→ `NB_SUBMIT_RETRY`（1）；
     - `version != 1U` → **`NB_SUBMIT_UNSUPPORTED_FEATURE`（4）**；
     - `flags != 0U` 或 `reserved != 0U` → `NB_SUBMIT_RETRY`（1）；
     - 64 位无溢出检查：`expected_total = 32ULL + (uint64_t)entry_count * 48ULL`；若 `entry_count > base_hdr.cmd_count` 或 `(uint64_t)total_bytes != expected_total` 或 `expected_total != (uint64_t)(uint32_t)sidecar_len` → `NB_SUBMIT_RETRY`（1）；
     - `frame_id != base_hdr.frame_id` → `NB_SUBMIT_RETRY`（1）；
     - `(required_caps & ~host_supported_caps) != 0U` → **`NB_SUBMIT_UNSUPPORTED_FEATURE`（4）**；
2. **阶段 P1.5（非空 `NBEX` 严格基础包双向对齐，C 与 MoonBit `decode_sidecar_ext` 逐字段一一等价）**：
   - 仅当 `sidecar_len > 0` 时，C 侧在 P1 之后、P2 之前追加校验（同时 MoonBit `decode_sidecar_ext` 在调用 `decode_packet` 后显式镜像 C 侧的 `PushClip`/`PopClip` 栈平衡与最大深度 `<= 64` 校验，彻底消除双端分歧）：
     - `base_hdr.viewport_w_px <= INT32_MAX && base_hdr.viewport_h_px <= INT32_MAX`（避免 `0x80000000` 等负有符号视口在 MoonBit 结构拒绝而 C 侧落入 P3 `NeedFull`）；
     - 全部 `NbQuad`（`0..quad_count`）的 **12 个浮点字段**——字节偏移 `0, 4, 8, 12, 16, 20, 24, 28`（`x, y, w, h, r_tl, r_tr, r_br, r_bl`）、`40`（`border_width`）、`44`（`shadow_blur`）、`52`（`shadow_offset_y`）、`56`（`shadow_offset_x`）——均满足 `isfinite`；
     - 所有 `NB_CMD_DRAW_QUAD_RANGE` 命令按顺序不重叠、无空洞覆盖 `[0, quad_count)`（`cmd.w2 > 0 && cmd.w1 == next_quad`，结束时 `next_quad == quad_count`）；
   - 任一不满足返回 `NB_SUBMIT_RETRY`（1）；
3. **阶段 P2（逐条目结构、严格递增序、深度与引用校验）**：
   - 同步扫描 `base_cmds[0..cmd_count)` 与 `entries[0..entry_count)`，维护 `prev_ordinal`、`seen_caps` 与 `rounded_depth`（同步跟踪 `PushClip`/`PopClip` 的 `clip_is_rounded[NB_MAX_CLIP_DEPTH]`）：
     - `entry.cmd_ordinal >= base_hdr.cmd_count` 或（`i > 0` 且 `entry.cmd_ordinal <= prev_ordinal`）→ `NB_SUBMIT_RETRY`（1）；
     - `entry.kind` 不在 `{1, 2}` → **`NB_SUBMIT_UNSUPPORTED_FEATURE`（4）**；
     - **`kind == 1`（`NB_EXT_ROUNDED_CLIP`）**：
       - `seen_caps |= NB_CAP_ROUNDED_CLIP`；对应 `base_cmds[ord].tag != NB_CMD_PUSH_CLIP` → `NB_SUBMIT_RETRY`（1）；
       - `p8 != 0U || p9 != 0U` → `NB_SUBMIT_RETRY`（1）；
       - `x, y, w, h, r_tl, r_tr, r_br, r_bl` 全 `isfinite`、`w > 0`、`h > 0`、`r_* >= 0`、至少一个 `r_* > 0`（允许负 `x, y` 原点），否则 `NB_SUBMIT_RETRY`（1）；
       - `rounded_depth >= NB_MAX_ROUNDED_CLIP_DEPTH`（`8`）→ **`NB_SUBMIT_UNSUPPORTED_FEATURE`（4）**；
     - **`kind == 2`（`NB_EXT_ICON_QUAD`）**：
       - `seen_caps |= NB_CAP_R8_ICON_ATLAS`；对应 `base_cmds[ord].tag != NB_CMD_DRAW_QUAD_RANGE` 或 `base_cmds[ord].w2 != 1U` → `NB_SUBMIT_RETRY`（1）；
       - 被引用 `base_quads[cmd.w1]` 必须 `w > 0.0f && h > 0.0f`；
       - `p0 == 0U` 或 `(p2 >> 16) != 0U` 或 `p3..p9 != 0U` → `NB_SUBMIT_RETRY`（1）；
   - 扫描完毕校验 `seen_caps == required_caps`，且 `((required_caps & NB_CAP_R8_ICON_ATLAS) == 0U) ? (icon_epoch == 0U) : (icon_epoch > 0U)`，否则 `NB_SUBMIT_RETRY`（1）；
4. **阶段 P3（视口、缩放与 `FULL_CLEAR` 校验）**：
   - 保持既有窗口与离屏语义不变，失配返回 `NB_SUBMIT_NEED_FULL`（2）；
5. **阶段 P4（窗口路径此时才获取 `[layer nextDrawable]`，随后加域锁、在获取 upload slot 与图集快照之前执行资源预检）**：
   - 预检全部 `DrawShape`：`para == nil || para.fontEpoch != domain.fontEpoch` → `NB_SUBMIT_NEED_RESHAPE`（3）；行越界 → `NB_SUBMIT_RETRY`（1）；
   - 若存在 `NB_EXT_ICON_QUAD`：`sidecar.icon_epoch != domain.iconEpoch` 或 `domain.iconTable[@(icon_id)] == nil` → **`NB_SUBMIT_NEED_ICON_REFRESH`（5）**；
   - 任一失败立即解锁返回，**零 upload slot 占用、零 page pin、零驱逐、零游标变更**。

### 2.4 `NBEX` v1 线格式与 `PacketEncoder` 增量 API

- **32 字节头 `NbSidecarHeader`**（`_Static_assert(sizeof == 32)`）：`magic(0..4) | version(4..6) | flags(6..8) | frame_id(8..12) | required_caps(12..16) | icon_epoch(16..20) | entry_count(20..24) | total_bytes(24..28) | reserved(28..32)`。
- **48 字节条目 `NbSidecarEntry`**（`_Static_assert(sizeof == 48)`）：`cmd_ordinal(0..4) | kind(4..8) | p[0..9](8..48)`。
  - `kind == 1`：`p0..p3 = (x_px, y_px, w_px, h_px)`，`p4..p7 = (r_tl_px, r_tr_px, r_br_px, r_bl_px)`，`p8..p9 = 0U`。
  - `kind == 2`：`p0 = icon_id`，`p1 = tint_rgba`，`p2 = opacity_u16`，`p3..p9 = 0U`。
- **`PacketEncoder::push_icon_quad(self, q : NbQuad, node_opacity : Float) -> Int32`**：
  1. `if self.empty_clip_depth > 0 { return -1 }`；
  2. 先计算 `let scaled = sanitize_quad(q, node_opacity)`；若 `scaled.w <= 0.0 || scaled.h <= 0.0 || quad_is_fully_transparent(scaled)`，**立即返回 `-1`**（绝不触发 pre-flush）；
  3. `self.flush_quad_range()`（前 flush）；
  4. 记录 `let q_before = self.quads.length()`，调用 `self.push_quad(q, node_opacity)`；验证 `self.quads.length() == q_before + 1`（否则返回 `-1`）；
  5. `self.flush_quad_range()`（后 flush）；
  6. 返回 `self.cmds.length() - 1`（数学保证必为本次新发射的 `DrawQuadRange(q_before, 1)`）。
- **`PacketEncoder::current_cmd_count(self) -> Int32`**：在 `push_clip` 之后以 `current_cmd_count() - 1` 取刚发射的 `PushClip` 精确 `cmd_ordinal`。

---

## 3. 扩展能力 1：Opt-in 圆角 SDF 裁剪（`cap_rounded_clip`）

### 3.1 单一权威物理内裁剪形与单生产者架构（含矩形剪刀同源与塌陷轴守卫）

**编码器是圆角裁剪（含有效矩形剪刀与圆角链）的唯一生产者**，彻底消除 `sx != sy` 缝隙、双路径深度分叉与 `floor/ceil` 退化：

1. **声明式 API**：`Element::clip_rounded(self) -> Element[Msg]` 置 `layout.overflow = Clip` 且 `control_flags |= ctrl_clip_rounded`。
2. **统一物理内裁剪形与塌陷轴守卫**：
   - 对带有 `ctrl_clip_rounded` 的节点，取与 `encode_node_presented` Quad 路径完全一致的**对齐后外边框物理像素矩形** `(ox0, oy0, ow_px, oh_px)` 与统一渲染边框宽 `bw_px = max(0.0, bw * min(M.sx, M.sy) * scale)`；
   - 物理内裁剪框（原始未与父裁剪求交）：
     - `ix = ox0 + bw_px`, `iy = oy0 + bw_px`, `iw = max(0.0, ow_px - 2 * bw_px)`, `ih = max(0.0, oh_px - 2 * bw_px)`；
   - **塌陷轴空裁剪守卫**：若 `iw <= 0.0 || ih <= 0.0`（例如 `ow_px = 5, bw_px = 2.5 -> iw = 0`），直接发射空基础裁剪 `PushClip(0, 0, 0, 0)` 且**绝不发射** `SidecarEntry::RoundedClip`（避免 `[floor(2.5), ceil(2.5))` 画出 1px 未裁细条！）；
   - 非塌陷时：
     - 物理内圆角半径：`inner_r_i = clamp(max(0.0, rp.radius_i * min(M.sx, M.sy) * scale - bw_px), 0.0, min(iw, ih) * 0.5)`；
     - 外围硬件剪刀 `PushClip` 取 `(floor(ix), floor(iy), ceil(ix + iw) - floor(ix), ceil(iy + ih) - floor(iy))` 与视口/父剪刀求交；
   - 同时记录节点自身用于命中判定的**外圆角框**（逻辑 `pt`：外框除以 `scale`、外半径 `rp.radius_i * min(M.sx, M.sy)` 钳位至半宽高）。
3. **单一生产者→消费者流向（同时冻结矩形内剪刀与圆角链）**：
   - **编码门控**（`Scene::needs_ext_encode()`）：当 `needs_presented_encode() || ext_node_count > 0`（`ext_node_count` 为冷同步统计的 `ctrl_clip_rounded` 或 `icon` 节点总数，与 `host_caps` 无关，确保 base-only 降级仍发射图标占位 Quad）时走 `Scene::encode_ext(...) -> (FixedArray[Byte], FixedArray[Byte], UInt32)`；否则走零改动 `Scene::encode(...)` + 空 sidecar。
   - **深度上限 `NB_MAX_ROUNDED_CLIP_DEPTH = 8`**：仅当 `(effective_caps & host_cap_rounded_clip) != 0U`、内框非塌陷且经父剪刀求交后非空（`child_cx1 > child_cx0 && child_cy1 > child_cy0`）、至少一个 `inner_r_i > 0.0` 且 `active_rounded_depth < 8` 时发射 `SidecarEntry::RoundedClip`；深度 `>= 8` 或 base-only 时在 GPU、命中与 SVG 三端确定性降级为矩形裁剪。
   - **子节点求交剪刀 + 圆角链同步冻结与提升（严格保留自节点与子节点的 clip 区分）**：
     - `encode_ext` 在编码每个 `ctrl_clip_rounded` 节点（含深度降级节点）时，将第 2 步计算并**已与父/视口硬件剪刀求交后的实际子剪刀** `child_scissor = (child_cx0/scale, child_cy0/scale, (child_cx1-child_cx0)/scale, (child_cy1-child_cy0)/scale)`（塌陷轴或交集为空时记为空矩形）冻结进 `candidate_rclip_child_scissor[pk]`，同时将未求交、未取整的原始物理圆角形独立冻结进候选圆角链，并记录 `candidate_caps_used`；
     - 仅在最终 `SubmitResult::Accepted` 时由 `on_submit_result_presented` 原子提升为：
       - `accepted_rclip_child_scissor`：供 `publish_node_snapshot_presented` 严格遵循 HEAD 语义（`packages/nativebit/engine/spring_submit.mbt`）——**节点自身的 `e.clip` 仍保持 `inherited_clip`（确保可见边框区域本身始终可点！）**，而仅在计算该节点传给子树的 `inner_clip`（供子节点遍历、`child e.clip` 与层子区域裁剪）时使用冻结的 `accepted_rclip_child_scissor[pk]`，既保留全部祖先矩形裁剪、又彻底消除 `(2, 1)` 非等比缩放下子元素可见不可点缝隙；
       - `accepted_rclip_of : Map[UInt64, UInt32]`（键 `pack_stable_id(id)` -> `(start << 4) | len`，索引仅在 `Accepted` 重建的 `accepted_rclip_floats : Array[Float]`，彻底免疫 `accepted_hits` 压缩移位）；
       - `negotiated_caps = candidate_caps_used`。

### 3.2 Metal 着色器与统一裁剪栈（`nb_metal_renderer.m`）

- 272 字节 Uniform `NbClipUniform`（`[[buffer(2)]]`, `setFragmentBytes` 零分配）：
  - 在 `renderCommandEncoderWithDescriptor:` 建立后、**任何第一次 draw 之前**，即使 `sidecar_len == 0` 也绑定全零 `NbClipUniform`（`count = 0`）；后续仅在活跃圆角栈变化时重绑；
  - `nb_quad_vertex`、`nb_glyph_vertex`、`nb_icon_vertex` 均输出物理 Y-down 插值 `float2 px_pos`（无额外半像素偏移），三片元着色器共享 `eval_rounded_clip_mask(in.px_pos, clipUniform)`（`<= 0.0f` 则 `discard_fragment()`）；
  - Phase B 维护 `clipIsRounded[NB_MAX_CLIP_DEPTH]`，即使 `emptyClipDepth > 0` 仍严格消耗 sidecar 游标并成对压栈/弹栈，跳过的 `DrawQuadRange` 亦同步推进 sidecar 游标跳过对应 `NB_EXT_ICON_QUAD`。

### 3.3 全消费端单一命中谓词、Overlay 包装器跳过与 SVG 导出

- **单一命中谓词**：`Scene::hit_admits_ext(self, e : AcceptedHitEntry, x : Float, y : Float) -> Bool` 检验 `point_in_rect(x, y, e.clip) && point_in_rect(x, y, e.rect)` 及 `accepted_rclip_of[pack_stable_id(e.id)]` 的全部 `point_in_rounded_rect`（与 MSL `sd_rounded_box <= 0.0` 同公式）。
- **全量接入点**（严格位于 Runtime 独占路径，不碰 `web_preview.wasm`）：
  - `Scene::apply_pointer_ext`（复用 `hit_admits_ext` 覆盖 click/focus/interactive，并在 `Down` 时将捕获节点的 `<= 9` 个圆角形状**按值拷贝**进 `SceneColdState.captured_rclip_floats` 用于 `Move`/`Up`，与 HEAD `captured_rect`/`captured_clip` 按值快照语义一致，绝不保存裸 `(start, len)` 悬垂索引，免疫 `Down` 与 `Up` 之间新 `Accepted` 帧重建 `accepted_rclip_floats`）；
  - `Scene::apply_scroll_ext`、`Scene::hit_test_accepted_ext`；
  - `refresh_hover_presented`、`higher_hit_occludes`、`any_higher_interactive_hit_at` 与 hover 锁存（锁存准入同样将 `<= 9` 个圆角形状**按值拷贝**进 `SceneColdState.hover_latched_rclip_floats`，跨 `Accepted` 重建永不越界或错指）；`sync_overlay_after_reconcile` 压缩后改调 `refresh_hover_presented`（不触达 `web_preview`）；
  - `AcceptedLayerEntry` 与 `OutsideClick`：`collect_layer_clipped_regions` 跳过 `layer_stack` 合成的透明 `wrapper`（`hi == hit_start && self.paints[layer.id.idx] is None && hit_end > hit_start + 1`；注：此修正同时令非圆角入场缩放浮层在 wrapper 与缩放内容间隙处正确触发 `OutsideClick`，与视觉一致），并为每条保留区域及逻辑/呈现锚点记录对应冻结圆角切片；
  - `audit_scene_ext(scene, base_pkt, sidecar_bytes, host_caps)` 在 #6 校验 sidecar 结构与深度 `<= 8`；Tab 遍历与 IME 光标可见性维持矩形裁剪语义。
- **SVG 导出**：既有 `nbfp_to_svg(base_v1)` 100% 不变；新增 `nbfp_to_svg_ext(base_v1, sidecar_bytes, host_caps)` 发射确定性四角弧线 `<clipPath><path d="..."/></clipPath>` 与 `<rect data-icon-id="..." data-tint="..." .../>`。

---

## 4. 扩展能力 2：声明式 R8 图标图集与 SF Symbols（`cap_r8_icon_atlas`）

### 4.1 声明式 `IconSource`、`IconPort`、冷传输与句柄归属

- **声明式图标源（`packages/nativebit/engine/icon_port.mbt`，纯 MoonBit 四后端可用）**：
  ```moonbit
  #derive(Eq, Debug)
  pub(all) enum IconSource {
    SfSymbol(String, Float, Int32) // name, point_size_pt, weight (0..3)
    RawR8(UInt64)                  // 稳定业务 key（IconPort 持有 key -> (w, h, Bytes) 支持 epoch 递增后懒重建）
  }

  #derive(Eq, Debug)
  pub(all) struct IconMetrics {
    icon_id : UInt32
    icon_epoch : UInt32
    width_pt : Float
    height_pt : Float
  }

  pub(open) trait IconPort {
    fn icon_epoch(Self) -> UInt32
    fn resolve_icon(Self, source : IconSource) -> IconMetrics?
    fn release_icon(Self, icon_id : UInt32, expected_epoch : UInt32) -> Unit
  }
  ```
  - 提供纯 MoonBit `DeterministicIconPort`（内置 `key -> (w, h, Bytes)` 注册表，支持 `bump_icon_epoch()` 后 `RawR8(key)` 自动懒重建）与规范字符串键 `icon_source_key(source) -> String`（对 `Float` 使用规范 IEEE-754 hex，零 `Hash` 依赖）。
- **声明式元素与冷侧色传输（不碰热 `push_box` / `write_node_fields`）**：
  - `element/element.mbt` 新增 `icon(source : IconSource, size_pt~ : Float = 16.0, color~ : @nb.Color = @nb.Color::rgb(255, 255, 255)) -> Element[Msg]`（`Element::map` 完整复制 `icon_source` 与 `icon_tint`）；
  - `lower_node` 通过 `arena.set_icon(idx, source, color)` 将 `color.0` 写入 `ArenaColdData` 的既有 `Map[Int32, UInt32]`；
  - Runtime 独占的 `sync_springs_after_reconcile`（不触达 `web_preview`）将图标色**无条件覆写**进 `self.text_styles[slot].color`（清除任何复用旧 Text 槽位的残留色，且零 layout 触发）；
  - `Scene::effective_logical_paint` 对图标 Box 在 `!rp.has_text_color` 时同样回退读取 `self.text_styles[slot].color`，使 `.state(Hover, patch().text_color(...))`、Theme 热切与 `SpringProp::TextColor` 统一生效；`dump_tree` 保持原 Box 输出不变。
- **句柄单一归属与防泄漏规则**：
  - `Runtime` 独占其 `icon_cache : Map[String, IconMetrics]` 中所有已解析句柄的所有权；
  - 在 `reconcile`/渲染后淘汰不再被任何活跃图标节点引用的缓存键、同 epoch `NeedIconRefresh` 重建、或 `Runtime::release_icons(icon_port)` 关窗清理时，统一调用 `icon_port.release_icon(entry.icon_id, entry.icon_epoch)`；实现侧在单次资源域锁内原子比对 `domain.iconEpoch == expected_epoch` 后才删除（避免检查 epoch 与删除分锁之间的竞态误删新 epoch 复用的 `icon_id`），保证 `iconTable` 严格有界；
  - 编码器先经 `rect_intersects_clip_i64` 视口/裁剪剔除图标，再通过 `enc.push_icon_quad(placeholder, eff_opacity)` 前后 flush 发射单项 `DrawQuadRange`；支持 `cap_r8_icon_atlas` 的宿主在 Phase B **替代**（非叠加）该占位 Quad 为 `iconPSO` 绘制，透明度仅作用一次。

### 4.2 macOS 宿主光栅化、域隔离缓存与分配令牌（`nb_host.h` / `nb_text_atlas.m` / `nb_metal_renderer.m`）

- **C ABI 与 `#borrow` 契约**（C 侧拷贝任何返回后需保留的缓冲）：
  - `nb_host_app_caps(app_handle) -> uint32_t`（以下图标与文本域函数接受 `app_handle`（默认 `app.mainDomain`）或 `nb_host_window_resource_domain(window_handle)` 返回的独立域句柄）
  - `nb_host_app_icon_epoch(app_handle) -> uint32_t` / `nb_host_app_bump_icon_epoch(app_handle) -> uint32_t`
  - `nb_host_register_sf_symbol(app_handle, name_utf8, name_len, point_size, weight, out_size_pt2) -> uint32_t`（`out_size_pt2` 为 2-float 输出 `[w_pt, h_pt]`，可为 `NULL`）
  - `nb_host_register_r8_icon(app_handle, width_px, height_px, alpha_bytes, alpha_len) -> uint32_t`（64 位无溢出检查 `width_px > 0 && height_px > 0 && alpha_len == (int64_t)width_px * height_px`）
  - `nb_host_release_icon(app_handle, icon_id, expected_epoch)`（在 `domain._lock` 内原子校验 `domain.iconEpoch == expected_epoch` 后再移除）
  - `nb_host_offscreen_submit_ext(target_handle, base_bytes, base_len, sidecar_bytes, sidecar_len) -> int32_t`
  - `nb_host_window_submit_ext(window_handle, base_bytes, base_len, sidecar_bytes, sidecar_len) -> int32_t`
  - macOS 的 [窗口](../packages/nativebit/platform/macos/host_window.mbt)、[离屏目标](../packages/nativebit/platform/macos/host_offscreen.mbt) 和 [图标](../packages/nativebit/platform/macos/host_icons.mbt) 绑定完整标注 `#borrow(base_bytes, sidecar_bytes)`、`#borrow(name_utf8, out_size_pt)`、`#borrow(alpha_bytes)`。
- **SF Symbol 实机验证光栅化路径（RGBA8 中间缓冲抽 Alpha）**：
  1. 配置 `[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]` + `[NSImageSymbolConfiguration configurationWithPointSize:point_size weight:nsWeight]`，取配置后图像的真实尺寸 `imgSize`，按 `scale_factor` 计算目标 `(iw, ih)` 并在 `iw + 2 > atlas_dim || ih + 2 > atlas_dim` 时等比缩放至 `atlas_dim - 2`；
  2. 创建清零 `(iw, ih)` 8-bit **`RGBA8`（`kCGImageAlphaPremultipliedLast`, `kCGColorSpaceSRGB`）** 临时 `CGBitmapContext`（显式固定第 0 行为图像顶行、纵横比居中绘制）；
  3. 提取每像素 `rgba[3]` 写入带 **四周 1px 全 0 透明填充边距** 的 `(iw + 2) × (ih + 2)` R8 staging 区域（复用驱逐页时整块含 1px 边距一起 blit 清零）；RawR8 图标同样适配 `atlas_dim - 2` 并加 1px 透明边距；
  4. `app.iconSampler` 用 `MTLSamplerMinMagFilterLinear` + `ClampToEdge`，内区 UV 精确为 `(dst_x + 1)/dim .. (dst_x + 1 + iw)/dim`（无半像素偏移）；
  5. `app.iconPSO` 片元着色器 `nb_icon_fragment` 直接使用线性覆盖率 `out_a = cov * tint.a * opacity`、`out_rgb = srgb_to_linear(tint.rgb) * out_a` 并乘 `eval_rounded_clip_mask`（严格绕开文本 `pow(cov, 0.46)` stem darkening）。
- **域隔离图集缓存与分配令牌**：
  - 字体与图标统一使用带 `uint64_t alloc_token` 的公共 `NbCachedGlyph` boxed 结构；
  - 键前缀严格分域：字体 `"FONT|<font_prefix>|<glyph>"`，SF Symbol `"ICON|<icon_epoch>|<icon_id>|<scale_hex>"`（不含动画 Quad 宽高，杜绝缩放弹簧 120Hz 抖动），RawR8 `"ICON|<icon_epoch>|<icon_id>"`；
  - `bump_font_epoch` 仅清 `"FONT|"` 与 `shapeTable`；`bump_icon_epoch` 仅清 `"ICON|"` 与 `iconTable`；
  - GPU 失败回调仅在 `glyphCache[key].alloc_token == staged.alloc_token` 时删除，彻底免疫跨 epoch 与重分配误删。

---

## 5. 独立只读 UI Inspector（单事件泵 + 独立资源域 + 非激活面板）

### 5.1 不可变冻结快照（`packages/nativebit/engine/inspector.mbt` + `element/runtime.mbt`）

- 纯值结构（R1/R2/R3）：`InspectorNode`（`text_preview` 按 Unicode 码点边界截断至 `<= 64` UTF-16 code units）与 `InspectorSnapshot`（含 `accepted_frame_id`, `stale`, `negotiated_caps`, 计数与 `nodes`）。
- **关窗零分配 + `Accepted` 边界冻结 + 纯弹簧 `Retry` 过期跟踪**：
  - `Runtime` 新增 `set_inspector_capture(enabled : Bool)`（默认 `false`，普通 120Hz 动画关窗零快照分配；由 `true` 切为 `false` 时立即清空 `last_accepted_inspector_snapshot = None`）与 `last_submit_rejected : Bool`（任意非 `Accepted` 置 `true`，`Accepted` 清 `false`）；
  - 当 `inspector_capture` 开启时，在 `Accepted` 发布边界（`on_submit_result_presented` 完成之后、`on_exit_done` / 任何下一帧 `reconcile` 之前）构建并缓存不可变 `last_accepted_inspector_snapshot`（同时拷贝 `last_accepted_sidecar`），此时 `layout_rect`、`layer_idx`、`presented_rect`、`clip_rect`、圆角链与 `audit_scene_ext` 计数 100% 同帧冻结，且绝不调用 `ensure_cold()`/`ensure_springs()`；
  - `Runtime::capture_inspector_snapshot() -> InspectorSnapshot?`：
    1. 若 `last_accepted_inspector_snapshot` 已缓存且 `snap.accepted_frame_id == self.scene.accepted_frame_id()`，直接返回其副本并将 `stale` 置为 `self.scene.is_mutated_since_accept() || self.last_submit_rejected`（连纯弹簧 `Retry` 亦准确标 `stale = true`，且永不泄漏候选 `layout_rect` 或已删节点）；
    2. **空闲窗口首次/重开零提交只读初始化**：若缓存为空或 `accepted_frame_id` 落后，且主窗已至少接受过一帧并当前干净（`self.scene.accepted_frame_id() > 0U && !self.scene.is_mutated_since_accept() && !self.last_submit_rejected`），则**绝不触发额外主窗提交**（避免推进主窗 `frame_id` 破坏零干扰），直接从当前已接受状态（`accepted_presented_rects`、`accepted_hits`、`accepted_layers`、`accepted_rclip_of`、`last_accepted_packet`、`last_accepted_sidecar`、`negotiated_caps` 与干净 `rects`）纯只读物化初始 `InspectorSnapshot` 并缓存返回；
    3. 若缓存未命中且当前处于未首帧或脏/拒帧状态，返回 `None`，由 Inspector 面板展示明确的只读等待态（`"Waiting for next Accepted frame…"`）直到下一次自然 `Accepted` 帧落盘。
  - `InspectorSnapshot::pick_node_at(x_pt, y_pt) -> StableId` 按冻结绘制倒序扫描，跳过 `Exiting` 与 `< inert_floor` 的层节点，复用冻结 `presented_rect ∩ clip_rect` 与圆角裁剪链。

### 5.2 单 `AppContext` 事件泵 + 独立 `NbResourceDomain` + 非激活 `NSPanel`

1. **`base/inspector_panel.mbt`（纯鼠标交互、可序列化 `Model`）**：
   - `InspectorPanelModel { selected_idx : Int32, active_tab : Int32, scroll_bucket : Int32 }` 完整 `#derive(Eq, Debug, ToJson, FromJson)`，零 `InspectorSnapshot` 字段、零 `Runtime`/`request_scroll`/原生键、无文本输入框（保持面板全程纯鼠标交互，永不请求键盘焦点）；
   - `inspector_panel_view(model, snapshot, lift, theme, ...)` 与 `inspector_panel_update(model, ev, snapshot)` 以只读 props 消费 `InspectorSnapshot`。
2. **单事件泵 + 独立渲染资源域（解决双轮询器 IME 焦点栅栏竞态与 `nextShapeId` 污染）**：
   - 主窗口与 Inspector 面板共享**同一个 `AppContext` 的进程级 AppKit 事件泵、`pumpBlocking` 唤醒标志、`focusBarrierPending` 焦点栅栏、全局单调 `nextWindowId`（主窗 `1`、面板 `2`，零冲突）与单次 `NSApp` 引导**；
   - `NbAppContext` 内部将渲染/排版资源拆入 **`NbResourceDomain`**（`nextShapeId`, `shapeTable`, `monoPages`, `colorPages`, `glyphCache`, `iconTable`, `fontEpoch`, `iconEpoch`, `useSeq`, `atlasEvictions`, `uploadRing`, `_lock`）：
     - 主窗口使用默认域 `app.mainDomain`；
     - 新增 `nb_host_panel_create_isolated(app_handle, title_utf8, title_len, w_pt, h_pt)` 创建非激活 `NSPanel` 并为其绑定独立的次级 `NbResourceDomain`（同时暴露 `nb_host_window_resource_domain(window_handle)` 供 `MacosTextShaper` / `MacosIconPort` 绑定到该独立域）；
     - 因此：**无双泵竞争、无 IME 焦点栅栏穿透、无主窗空闲休眠漏唤醒**，同时 Inspector 的文本排版与图集使用完全独立的 `nextShapeId`/`shapeTable`/`monoPages`，**即使打开 Inspector 后主窗口继续排版全新文本，主窗口 `base_v1`/`sidecar`/RGBA 像素仍 100% 逐字节相等**！
3. **非激活 `NSPanel` 配置（实施时以 macOS 实机探针验证点击送达）**：
   - `NSPanel` 使用 `NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable`、`becomesKeyOnlyIfNeeded = YES`、`hidesOnDeactivate = NO`，通过 `[panel orderFront:nil]` 显示（绝不调用 `makeKeyAndOrderFront:`）；
   - 面板视图标 `isInspectorPanel = YES`：tracking area 使用 `NSTrackingActiveAlways`（支持无焦点悬停与光标），`acceptsFirstMouse:` 返回 `YES`（单次点击直接送达 `mouseDown` 切换节点与页签，且不激活窗口、不触发主窗 `windowDidResignKey:`）。
4. **多窗事件分流规范（`apps/workbench/main.mbt`）**：
   - `Cmd+Option+I` 在事件分流前拦截（检查 `!composing_before`），开关 Inspector 面板；
   - 主循环与 `on_live_resize` 回调从唯一 `app.poll_events` 排空事件，严格按 `ev.window_id` 分流至 `main_rt` 或 `inspector_rt`（Inspector 的 `CloseRequested` 仅销毁面板与 `inspector_rt`，绝不置主窗 `should_close`）；
   - `wait_ms` 合并 `main_rt.needs_tick() || inspector_rt.needs_tick()`；
   - 快照推送到 `inspector_rt` 按 `<= 10 Hz` + `InspectorSnapshot` `Eq` 去重节流，面板遮挡时跳过。

---

## 6. P2.11 退出门禁清单

| 维度 | 验证场景与硬标准 |
| :--- | :--- |
| **协商协议、严检对齐与单帧事务** | (a) `base_v1` 通过 `decode_packet` 与 `nb_validate_packet_v1` 无损校验；非空 `NBEX` 的 C `nb_validate_ext_packet` 与 MoonBit `decode_sidecar_ext` 对同一批坏包夹具（含 12 个 `NbQuad` 浮点偏移 NaN、`viewport_w_px = 0x80000000`、基础 `PushClip`/`PopClip` 失衡或超 64 层、重复引用 quad 0、乱序/重复 ordinal、tag/`w2!=1`、超深圆角）给出完全一致的拒绝结果，且在 `nextDrawable` 之前零图集泄漏；(b) `host_caps == 0U` 走 base-only 降级；(c) `UnsupportedFeature` 粘性降级并单帧回退至 `Accepted`（含活跃终帧退出弹簧在回退 `Accepted` 帧正常退休并派发 `on_exit_done`、零 120Hz 活锁）；原生 FFI 与脚本回放正确解码 `4`/`5`。 |
| **圆角 SDF 裁剪四端同源** | (a) `MTL_DEBUG_LAYER=1` 离屏像素验证：单层与 2 层嵌套圆角裁剪正确裁切子 Quad、阴影、CoreText 文字与 R8 图标（含非等比缩放 `(2, 1)` + 4pt 边框零缝隙与缝隙处命中对齐、塌陷轴 `w=5, bw=2.5` 零 1px 漏绘、裸 Quad→圆角 Push→空裁剪嵌套→Pop→裸兄弟全序列）；(b) 超过 8 层嵌套在 GPU/命中/SVG 三端一致降级为矩形；(c) 容器自身四角、子元素四角、捕获 `Move`/`Up`、Hover 锁存、滚动与圆角 Overlay（跳过透明 `wrapper`）四角均精确拒绝/触发 `OutsideClick`，且在 `Open->Exiting` 压缩 `accepted_hits` + `Retry` 后零错位；base-only 时四角可点；(d) `nbfp_to_svg_ext` 四后端字节级一致。 |
| **R8 图标图集、SF Symbol 与零泄漏** | (a) `push_icon_quad` 前后 flush 生成 `DrawQuadRange(q, 1)`，且 `Opacity` 弹簧尾帧量化透明时返回 `-1` 绝不误指前序 Quad；(b) `MTL_DEBUG_LAYER=1` 下非对称 SF Symbol（`arrow.up`/`arrow.down` 1× & 2×）经 RGBA8 抽 Alpha 正确渲染、上下方向正确、1px 边距无渗色，原始 R8=128 + 暗色 tint 输出 `alpha ≈ 128/255`（绕开 stem darkening）；(c) 释放单个 `icon_id`（无 epoch 变更）与 `bump_icon_epoch` 均触发 `NeedIconRefresh`（5），验证文本 `shapeTable` 数量零变化、双图标二次失效自动降级为占位 quad 且注册表大小严格有界；(d) 交叉 `bump_font_epoch`/`bump_icon_epoch` 与强压驱逐/拒帧回滚验证零 pin/游标泄漏与 `alloc_token` 安全。 |
| **只读 UI Inspector 零干扰与单泵焦点栅栏** | (a) 实机探针验证非激活 `NSPanel` 点击与悬停送达且主窗保持 key focus；(b) 主窗保持活跃 TextInput 焦点/光标并**在打开 Inspector 后新排版文本**，验证开关及操作 Inspector 前后主窗 `base_v1`、`sidecar`、离屏 RGBA 像素与命中结果 **100% 逐字节相等**，且空闲干净窗口首次打开 Inspector 零额外主窗提交（`frame_id` 不推进）即可获得初始快照，脏/未首帧态展示明确等待态；(c) 主窗排队焦点切换点击紧接打字 + Inspector 活跃期间验证 IME 焦点栅栏零穿透，以及主窗空闲休眠期间 Inspector 唤醒正常送达；(d) 纯弹簧 `Retry` 与树变更未 `Accepted` 均令 `InspectorSnapshot.stale == true` 且不泄漏候选 `layout_rect`；(e) `base/inspector_panel.mbt` `Model` 通过 `ToJson`/`FromJson` 与 CI 护栏；`apps/workbench` 新增 `--script inspector-ext` 门禁并纳入 CI。 |
| **体积、RC 与全平台 CI** | `examples/web_preview.wasm`（release `--strip`）硬锁 `< 102,400 B`、`0` imports、函数数保持 `484` 零增加；`packages/nativebit/engine/pkg.generated.mbti` 严格满足 R1/R2/R3；四后端 Debug/Release + `MTL_DEBUG_LAYER=1` + `test_f3_key_norm` + CI Python 包护栏全绿。 |
