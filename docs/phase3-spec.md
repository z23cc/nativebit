# NativeBit Phase 3 · 桌面工作台、无障碍与基准

本文保留 `7035e33` 之后的 v3 设计。Phase 3 的 [W0–W7 实测](phase3-benchmark-report.md)与[四项优化决策](phase3-gate-decisions.md)分别归档。后续平台覆盖范围见[架构总览](architecture.md#4-跨平台后端接入点)。

- **窗口事件** · §2.1 的事件顺序约束也用于 [Explorer 的桌面文件入口](phase6.md#接入其他桌面工程)。拖放和文件面板结果先送入目标窗口，下一批才处理后续按键。
- **打包** · §2.2 对应工作台的 `NativeBit.app`。外部模板用 [`nativebit.py package`](package-app.md) 生成单窗应用或静态站点。复现指定 SDK 时按[快照流程](phase7.md#74-开发命令与-sdk-快照)保存应用锁文件。
- **无障碍** · §4.1 描述 NBAX v1。后续版本增加[可勾选角色](phase5-spec.md#51b1-可勾选角色的协议准入)、[标签页与选择框](phase5-spec.md#51b3-标签页与下拉选择)和[对话框与播报](phase5-spec.md#51b4-对话框提示与通知)。

---

## 1. 全局硬约束、预算红线与核心架构裁决

### 1.1 不可退让的 5 条铁律
1. **RC 三原则（R1/R2/R3）**：`engine/` 所有保留结构与冷表零闭包、零 `&Trait` 对象字段、零用户 `Msg` 泛型、仅标量与代际 `StableId(idx, gen)` / 整数句柄（`packages/nativebit/engine/pkg.generated.mbti` 持续由 CI 守卫）。`SurfacePort` 与 `TextLayoutPort`/`IconPort` 同款，**严格仅作静态泛型约束参数 `fn[P : SurfacePort]`**，严禁作为 trait object 存入 `Scene`/`SceneExtState`/`Runtime`/`Element`。
2. **纯 MoonBit 四后端同构**：`engine/`、`element/`、`base/` 零原生依赖、零 `@async`、零 `native-stub`，四后端（`wasm`/`wasm-gc`/`js`/`native`）全绿；`engine/` 与 `element/` 严禁导入 `json`；`base/` 严禁 `Runtime`/`request_scroll` 且全部 `Model` 实现 `#derive(Eq, Debug, ToJson, FromJson)`。
3. **`examples/web_preview.wasm` 体积与 DCE 硬锁**：
   - 基线（`7035e33`）：**`97,212 B`**、**`484` 定义函数**、**`0` imports**（CI 锁定 `< 102,400 B` 且 `defined_funcs <= 484`）。
   - **Phase 3 严格预算**：
     - 冻结 `packages/nativebit/engine/events.mbt`（`HostEvent` / `HostSignal` / `encode_event_ring` / `decode_event_ring`）、`SubmitResult`（`packages/nativebit/engine/types.mbt:371`）、`FrameArena` 热列、`LayoutStyle`、`PaintStyle`、`AcceptedHitEntry` 与 `Scene::encode`；
     - **Wave 1（P3.1–P3.2）与 Wave 3（P3.5–P3.6）硬锁 `0 B` / `0` 新函数**；
     - **Wave 2（P3.3–P3.4）**：`vl_origin_d`/`vl_total_h_d` **仅加在 `Scene`（绝不加进 `FrameArena`）**；`SurfaceQuad` 元数据优先复用 `SceneExtState` 既有标量/Map 容器类型且绝不从 `web_preview` 可达路径产生静态边；Phase 3 全阶段累计上限收紧至 **`<= 98,200 B`**（保留 `>= 4,200 B` 余量）、**`<= 484` 定义函数（0 新增）**、`0` imports。
4. **NBFP v1 主包与 `NBEX` v1 向后兼容**：`base_v1_bytes` 100% 不变；宿主离屏表面走 `NBEX` v1 能力位 `host_cap_offscreen_surface = 1U << 2`（`host_cap_all = 0x7U`）与 `kind = 3U`，无能力旧宿主走占位 Quad 降级。
5. **macOS ARC 与无重入边界**：全部 `.m` 文件 `-fobjc-arc -Wall -Wextra -Werror` 编译；所有新增原生回调（`CADisplayLink`、`NSMenu`、`NSOpenPanel`/`NSSavePanel`、AX action、离屏表面发布、`applicationShouldTerminate:`）均**零 MoonBit 同步重入**、**零模态嵌套死锁**。

### 1.2 核心源头架构裁决表

| 议题 | v3 冻结方案 | 消除的整类风险 |
|---|---|---|
| **跨通道顺序与 IME 焦点栅栏** | 保留冻结 `HostEvent` 字节环 + 独立 `HostCommand`/`AxAction` 载荷表 + **应用级统一有序调度账本（Sequenced Dispatch Ledger）与显式 `ack_barrier(serial)`** | 彻底根除 `K1 → Menu换焦 → K2` 跨通道乱序、旧会话误解析 `K2` 与 `A/B/A` 重复渲染。 |
| **应用退出（`Cmd+Q` / Dock Quit）** | **非模态一次性退出令牌握手**：首次 `applicationShouldTerminate:` 返回 `NSTerminateCancel` 并入队 `AppQuitRequested(token)`；安全点确认后调用 `nb_host_app_confirm_quit(app, token)` 重发 `terminate:` 返回 `NSTerminateNow` | 根除 `NSTerminateLater` 在 `[NSApp sendEvent:]` 内进入 `NSModalPanelRunLoopMode` 导致的永久死锁；P3.1 同步安装最小默认 Quit 菜单并更新 `test_f3_key_norm.m`，无 CI 断层。 |
| **可变行高 `VirtualList`** | `vl_origin_d`/`vl_total_h_d` **仅存 `Scene`**；4 处热点路径改按 `ctrl_virtual_list` 门控、4 处定高路径凭 `vl_row_h = 0.0` 自动跳过；行包装强制 `flex_shrink = 0, h = Auto`；双 `Int64` Fenwick 自适应均值 + 滑窗 `VarListEditLog`（含 `O(log n)` 尾追加） | 根除 `write_node_fields` 覆写、行压缩不收敛、固定/变高 `PersistSlice` 错位、50 行前插失锚与 `k=10` 慢收敛。 |
| **多行编辑器 `EditHistory`** | 单点 `commit_text_edit` 输出 `EditOp`（覆盖所有已提交变更与全部 IME 退出路径，含替换选区后丢弃组字）；`base::UndoableEditField` 持有并随 `FromJson` 重置空栈 | 根除 `on_edit(next)` 无法区分操作类型、O(n) diff 歧义与 IME 取消后 Undo 错删正文。 |
| **离屏表面 `SurfaceQuad`** | 强生产者租约 + 独立 `published_slot` 隔离（排除 published / leased / inFlight>0）+ 单一缓存 `host_caps` 真源 + 专用 `push_surface_quad`（绝不因透明占位背景被裁剪） | 根除三槽已发布帧被生产者覆盖、多处能力掩码分叉与透明背景图表被 `push_icon_quad` 静默丢弃。 |
| **纯 `element/` 按需 `NSAccessibility`** | `Scene::stable_ids_in_arena_order(arena)` 桥接全树节点 + 宿主不可变分块值仓库（显式 `Empty`/`Inline`/`Unchanged`/`ExternalStore` 四态，外层安全点推入、AX 回调零重入）+ 72B `NBAX` v1 + 空闲首帧即时物化与尾沿定时器 | 保证无动作节点 100% 可寻址、0 B `web_preview` 增量、空闲首帧即达、未变非聚焦字段不消失、256 字段 / 1M 文档不超 16 MiB。 |

---

## 2. Wave 1 · macOS 外壳完备化、多窗口协同与 `.app` 打包（P3.1–P3.2）

> **本波次 `web_preview.wasm` 增量硬限：`0 B`、`0` 函数。**

### 2.1 P3.1 — 多窗口协调器、统一有序账本、退出握手、共享域释放与 ProMotion 节拍
1. **统一原生建窗原语与角色隔离（`nb_host.h` / `nb_window_macos.m` / `packages/nativebit/platform/macos/host.mbt`）**：
   - `int64_t nb_host_window_create_ex(int64_t app_handle, uint32_t role, uint32_t domain_policy, uint32_t owner_window_id, const uint8_t *title_utf8, int32_t title_len, int32_t width_pt, int32_t height_pt)`（`0` = 失败）：
     - `role`：`0 = Peer`、`1 = AuxiliaryNonactivating`；`domain_policy`：`0 = MainShared`、`1 = NewIsolated`。
     - `window_id : UInt32` 全局单调递增非零，耗尽返回 `0`（永不回绕）；单进程至多一个前台 AppKit 泵 `AppContext`，离屏测试上下文保持独立可用。
     - MoonBit 侧 `NativeWindow::open(app, spec : WindowSpec) -> NativeWindow raise HostError`，`new` / `new_inspector_panel` 为其薄封装。
2. **统一有序调度账本（Sequenced Dispatch Ledger）与显式栅栏确认**：
   - **保留 `packages/nativebit/engine/events.mbt` 冻结**：`HostEvent` 字节环零改动（`web_preview.wasm` 0 B）；同时新增 `element/host_command.mbt`（`HostCommand` 四变体全部在 **P3.1** 定义，消除 P3.1/P3.2 拆分矛盾）：
     ```moonbit
     pub(all) enum DialogResult { Selected(Array[String]); Cancelled; Failed(String) }
     pub(all) enum HostCommand {
       AppQuitRequested(UInt64)                           // one-shot quit_token
       MenuCommand(UInt32, UInt64, UInt32)                // (window_id, menu_revision, command_id)
       DialogCompleted(UInt64, DialogResult)              // (request_id, result)
       FilesDropped(UInt32, Float, Float, Array[String])  // (window_id, x_pt, y_pt, paths)
     }
     ```
   - **64 位全宽账本与稳定分组句柄**：原生 `NbAppContext` 维护全局单调 `dispatchSerial : uint64_t` 与 24B 定长账本 `dispatchLedger`（每条 `{ uint64_t barrier_serial /*0=非栅栏, 全 64 位无 2^32 回绕*/, uint32_t channel /*1=EventRing, 2=HostCmd, 3=AxAction*/, uint32_t window_id, uint64_t payload_handle }`）。事件环与账本/spill/watermark 在每次字节前缀排空或旧会话 IME purge（`nb_window_macos.m:2118-2132, 2189-2239, 1900`）时采用**稳定分组句柄（或原子墓碑 + 同步重基）**，确保清除过期 IME 分组 `A` 绝不令后续待处理键 `B` 错位。
   - **绝对不撕裂 IME 逻辑组 + 已出队 `NSEvent` 重放 + 显式 64 位栅栏确认**：
     - 原生端在接纳任何可能改变焦点的事件（`mouseDown`、`Tab`、已分配槽位的 `MenuCommand` / `AxAction` / `FilesDropped`）前，**先校验/预留目标队列容量**（队列满则显式拒绝不设栅栏），入账后置 `barrierPendingSerial = serial`（`uint64_t`）并立即中止本轮 `[NSApp nextEventMatchingMask:]` 泵出；若阻塞等待阶段以 `dequeue:YES` 取出的首个 `NSEvent`（`:2054-2057`）醒来后发现已被新置栅栏，**必须缓存在 `pendingDeferredEvent` 中并于 `ack_barrier` 后原样重放**（绝不丢键）；单个 `keyDown:` 及其关联 `SpillRef` 永不拆分。
     - 外层协调器严格按 `dispatchLedger` 原始到达序消费，**将“输入与状态更新”同“每屏至多一次渲染提交”解耦**：跨窗 `A → B → A` 序列按原序推进各自状态、在任意跨窗或换焦边界立即同步迁出/迁入双方的 IME 模型（即使渲染延后或 `Retry`），全部消费完毕后显式调用 64 位 `nb_host_ack_barrier(app, uint64_t acked_serial)` 才允许下一次 OS 泵送后续键盘事件（窗口销毁自动消费/取消其未决栅栏），随后在显示节拍点对脏窗口各渲染至多 1 次。
3. **非模态一次性退出令牌握手与默认 Quit 菜单（P3.1 同步闭环）**：
   - P3.1 在主 `AppContext` 引导时安装最小默认 `NSApplication.mainMenu`（仅含 App `Quit` 项，快捷键 `Cmd+Q` 绑定 `terminate:`），同时移除 `nb_window_macos.m:1086-1102` 的窗口局部 `Cmd+Q → CloseRequested` 兜底，并**在 P3.1 同步更新 `platform/macos/native/tests/test_f3_key_norm.m:210-235` 与 `platform/macos/metal_tests`**（验证 `keyDown:` 不再对 `Cmd+Q` 产出 `CloseRequested`，且 `applicationShouldTerminate:` 入队 `AppQuitRequested(token)`）。
   - **零模态死锁退出协议**：
     - 首次收到 `applicationShouldTerminate:`（无论来自 `Cmd+Q`、菜单或 Dock Quit）时，分配非零 `pendingQuitToken`，入队 `AppQuitRequested(token)`，并**立即返回 `NSTerminateCancel`**（绝不使用 `NSTerminateLater` 进入 `NSModalPanelRunLoopMode`）；
     - 协调器在安全点完成确认/保存/销毁全部窗口与资源后，调用 `nb_host_app_confirm_quit(app, token)`：原生设置 `authorizedQuitToken = token` 并触发 `[NSApp terminate:nil]` → 第二次 `applicationShouldTerminate:` 校验令牌匹配后清空令牌并返回 `NSTerminateNow`；用户取消退出则调用 `nb_host_app_cancel_quit(app, token)`。
   - 窗口关闭（红叉/`Cmd+W`）仅发该窗 `CloseRequested`；最后活跃 `Peer` 关闭时协调器自动关闭全部 `AuxiliaryNonactivating` 面板并退出。
4. **共享资源域的原子释放（`Scene::release_all_shapes` + `Runtime::dispose`）**：
   - 在 `packages/nativebit/engine/layout.mbt` 新增 Runtime 独占冷方法 `pub fn[T : TextLayoutPort] Scene::release_all_shapes(self : Scene, shaper : T) -> Unit`（`web_preview.wasm` 不可达，**0 B / 0 函数**）：仅当 `shaper.font_epoch() == self.font_epoch` 时释放 `self.stale_shape_ids`（防止未布局即关窗泄漏）及全部存活 `self.shaped[*]`（释放同时清空槽位避免重复释放），随后无条件清空 `stale_shape_ids`/`shaped`/`shaped_text`/`measure_cache`。
   - 原生 `nb_host_release_shape` 升级为在 `domain->_lock` 下原子校验 `(shape_id, expected_font_epoch)`（与 P2.11 `nb_host_release_icon` 同源，杜绝 epoch 竞态误删）。
   - `Runtime::dispose(self, shaper, icon_port)`（幂等、置 `disposed = true` 冻结后续分配）在 `win.destroy()` 前依次释放 shapes、icons（及 P3.4 surfaces），绝不 bump 共享域 epoch。
5. **多屏 ProMotion 帧节拍与 Live Resize 确定性多窗治理**：
   - `nb_host_window_set_frame_demand(win, active)`（受 `!rt.is_occluded()` 门控）；macOS 14+ 按活跃 `NSScreen` 维护单条 `CADisplayLink`（零需求立即暂停；回调仅在共享状态锁下递增 `pendingDisplaySerial` 并唤醒，零 MoonBit 重入）；睡眠决策与 `pendingDisplaySerial` / `pendingSurfaceSerial` 在**同一锁下**判定，仅确认已观测到的 serial，彻底杜绝睡眠前失唤醒竞态；macOS < 14 按 `NSScreen.maximumFramesPerSecond`（保底 60 Hz）计算截止时间；跨屏迁移丢弃旧代次 tick。
   - **Live Resize 确定性基线**：单窗且无原生菜单跟踪时沿用既有 `liveResize` trampoline（且 `g_nb_in_live_resize_tick` 期间禁 AX 通知/菜单/建删窗）；当活跃窗口数 **`>= 2`** 或进入原生菜单跟踪时**自动禁用 trampoline**（保留已入队命令与 AX 动作，拖拽期间由 Metal 拉伸呈现上次 `Accepted` 内容，松手立即刷新 metrics 并重排提交），消除多窗扫泵重入风险。

### 2.2 P3.2 — 原生 `NSMenu`、非阻塞文件面板与可重现 `.app` 打包
1. **原生 `NSMenu`（应用菜单栏 + 右键上下文菜单）**：
   - 纯值 `element::MenuSnapshot { revision : UInt64, items : Array[MenuRow] }` 经版本号防重 + 小端二进制编码调用 `nb_host_menu_set(win, bytes, len)`（严查长度、父先于子、唯一 ID、合法 UTF-8，失败保留旧菜单）；每 `Peer` 缓存，焦点切换安装，跟踪期冻结。
   - **单一快捷键归属与 IME 保护（H2）**：
     - 每个快捷键至多 1 个所有者：OS 原生 `keyEquivalent` 仅绑定明确系统命令（Quit `Cmd+Q`、Close `Cmd+W`、Hide `Cmd+H`、Open `Cmd+O`、Save `Cmd+S`）；**Minimize 不绑定 `Cmd+M`**（保留给工作台嵌套菜单开关 `workbench/main.mbt:73`）；应用级快捷键（`Cmd+K`、`Cmd+M`、`Cmd+A/C/X/V`、`Cmd+Z`（P3.2 仅预留透传项，P3.3 接入 Undo/Redo））标记 `owner = Runtime` 且原生 `keyEquivalent = ""`，继续走完整 L0–L4 仲裁链。
     - 自定义主菜单 `performKeyEquivalent:` 在 key `NbMetalView` 存在 `hasMarkedText` 时直接返回 `NO`（需 §6 实机验证在 App Menu/Peer/Sheet 场景下按键确切回落 TSM）。
   - **右键上下文菜单全链路**：
     - 取消 `element/runtime.mbt:1371` 对副键的静默丢弃：新增 `Element::on_context_menu(handler)`（消费 `Pointer(Down, Secondary)`，基于 `accepted_hits` 命中确定 `(window_id, menu_revision, menu_id, x_pt, y_pt, seq_id)`）。
     - 弹出 `popUpMenuPositioningItem:` 前在外层安全点**先对任意活跃捕获的指针序列 `P` 派发合成 `Pointer(Cancel, P)`**（或等价一次性 `Runtime::cancel_pointer_capture()`，同步清空 `Scene.captured_pointer`/`captured_seq_id`、`captured_msg`、`ClickTracker` 与 `hovered`），**随后再清理**原生 `activePointerSeqs`（杜绝左键按住按钮时右键弹菜单后 `Scene` 永久滞留 `captured_pointer` 的“卡按下”缺陷）；迟到 `Up` 抑制严格限定于 `(window_id, Secondary, trigger_seq_id)`（绝不吞掉下一次点击）；弹窗期间禁用 `liveResize` trampoline 与一切 MoonBit 回调，选中项仅入队有序账本 `MenuCommand`；`windowWillClose:` 主动 `cancelTracking`。*(诚实标注：标准 AppKit 同步弹窗期间其他窗口的 MoonBit 渲染暂停，纳入显式测试与手工门禁。)*
2. **非阻塞原生文件面板（`NSOpenPanel` / `NSSavePanel`）**：
   - `app.begin_file_dialog(win, kind : OpenOne | OpenMany | Save, spec) -> UInt64 raise HostError` 与 `app.cancel_file_dialog(req_id)`；每宿窗至多 1 个活跃 sheet，分配全局非复用 `request_id`（并在开启前预留不可丢弃的终态账本槽位，杜绝溢出丢包）。
   - 仅使用 `beginSheetModalForWindow:completionHandler:`（禁 `runModal`）；结果表归 `AppContext` 所有直至 MoonBit 显式 `nb_host_dialog_read` + `nb_host_dialog_release(app, req_id)` 消费释放——宿窗关闭**仅取消 `Pending` 请求**（绝不覆盖已落盘的终态 `Selected`），过期原生回调校验令牌后丢弃。纯 MoonBit 侧提供 `DeterministicDialogPort`。
3. **经 macOS 实测验证的可重现 `.app` 打包流水线（`scripts/package_macos_app.sh`）**：
   - 基于本机实测（直接 `moon build --release --strip` 仍残留 `libruntime.a(runtime-backtrace.o)` 绝对构建路径导致双目录哈希不等；**复制后先执行 `/usr/bin/strip -S` 再签名则逐字节相等**），冻结精确顺序：
     1. 固定 MoonBit 工具链 / SDK / deployment target，构建 `-fobjc-arc -Wall -Wextra -Werror -O2` 静态库与 `moon build --target native --release --strip apps/workbench`（`--universal` 需真实 `arm64` + `x86_64` 产物经 `lipo` 合并）；
     2. 拷贝可执行文件进 `NativeBit.app/Contents/MacOS/NativeBit` 并执行 **`/usr/bin/strip -S`** 剥离绝对调试路径；
     3. 组装 `Info.plist`（固定 Bundle ID / `APPL` / `NSHighResolutionCapable` / minOS）与入库 `NativeBit.icns`，按 `SOURCE_DATE_EPOCH` 规范化权限与时间戳；
     4. 最后执行 `codesign --force --sign - --timestamp=none`，并以 `codesign --verify --strict`、`plutil -lint`、`otool -L`（仅系统库/Framework）及**双不同绝对构建根目录**的相对路径/权限/内容哈希清单逐字节比对作为硬门禁（Developer ID / Notarization 另立公网分发里程碑）。

---

## 3. Wave 2 · 多行编辑器进阶、可变行高列表与离屏表面逃生舱（P3.3–P3.4）

> **本波次为 Phase 3 唯一触碰 `engine/` 的波次；全阶段 `web_preview.wasm` 累计硬锁 `<= 98,200 B`、`<= 484` 定义函数、`0` imports。**

### 3.1 P3.3a — 多行编辑器完备化（单点 `EditOp` 录制 + `ClickTracker` + 翻页/缩进）
> **现状复用**：`packages/nativebit/engine/text_edit.mbt` 已具备粘性 `goal_x_pt`（`:1056-1126`）、软折行亲和性（`:744-790`）、按词移动（`:250-332`）与 L1 组字阻断。

1. **单点 `EditOp` 通道与纯值 `EditHistory`（根除 diff 歧义与 IME 丢弃失同步）**：
   - `TextEditState` 结构体保持 100% 不变（保护整值 `!=`、IME 镜像与 D3 `ToJson`）；在 `packages/nativebit/engine/edit_history.mbt` 定义纯值 `EditOp` 与 `EditHistory`（上限 **200 条记录** 且总正文 **<= 1M UTF-16 码元**；单条超过 1M 码元则清空历史）。
   - **单点发射**：`element/runtime.mbt` 的单一咽喉 `commit_text_edit` 新增可选回调 `on_edit_op : ((@engine.TextEditState, @engine.EditOp) -> Msg)?`，记录 **filter 之后** 的真实操作类型（`Insert | Delete | Replace | Paste | Cut | ImeCommit | AxSetValue`），涵盖打字、粘贴/剪切、失焦提交（`sync_ime_owner_change` 的 blur-commit `element/runtime.mbt:849-858` 必须改道经 `commit_text_edit` 发出）、AX `SET_VALUE` 及全部 IME 退出路径（`ProgrammaticClear` 由 `base::UndoableEditField` 处理 Clear `Msg` 时直接记入，不经 `commit_text_edit`）。
   - **IME 铁律**：`ime_base` 按 `(owner, ime_session_id)` 建键（外部覆盖丢弃路径 `runtime.mbt:1316-1328` 丢弃 `ime_base` 并由应用清空历史）；从进入组字瞬间快照（含被替换的原选区）到首个非组字状态（无论经 `insertText` 提交、`unmark`、`blur-commit`，还是**替换选区后 Esc/`discard_ime` 删除选区**），统一合并为**单条 `ImeCommit` 记录**（若最终文本与 `ime_base` 完全相同则不入栈）；组字期间触发 Undo/Redo 为 no-op。
   - **合并与安全校验**：无时钟确定性合并要求：同 `kind`（`Paste`/`Cut` 永不合并）、`prev.sel_after == cur.sel_before`、相邻偏移、无 `\n`、不跨空白→单词边界；Undo/Redo 应用前断言 `text[start .. start + inserted.len] == inserted`，失配时安全清空历史（绝不静默误删字符）；任何绕过 `EditOp` 的外部文本覆盖必须显式清空历史。
   - **所有权与 JSON 规则**：由 `base::UndoableEditField`（或应用 `Model`）持有，`engine/` 继续零 `json` 依赖；`base` 侧手写 `ToJson`/`FromJson` 与 `normalize_for_persist` 遵循 `EditField` D3 惯例——持久化时**不序列化历史栈**，反序列化初始化为空历史。
2. **双击选词 / 三击选硬段落 + 粒度拖选（`element::ClickTracker`，零 `Pointer` 线格式改动）**：
   - 由 `element::Runtime` 内置 `ClickTracker`（`now_ns`、4 pt 容差、宿主查询 `NSEvent.doubleClickInterval`，无头可注入固定值），维护手势态 `(outer_id, granularity : Char | Word | Paragraph, anchor_range)`。
   - **显式重置条件**：任意被 `DismissOutside`/`BlockedByModal` 吞掉的 Down、非主键 Down、`Cancel`、目标 `outer_id` 变化、或 `WindowFocusChanged(false)` 立即归零 `click_count`。
   - 双击词边界复用既有 `Opt+Arrow` 分词函数（单源）；三击选硬 `\n` 段落；拖动按 `granularity` 从 `anchor_range` 向前后双向扩展。
3. **多行 `PageUp`/`PageDown` 与 `tab_inserts` 仲裁修正**：
   - **修正 L2.5 不可达问题**：多行聚焦 `text_input` 是 IME owner，不会进入 `!owner.is_present()` 的 L2.5；因此将多行 `PageUp`/`PageDown` 放在 **L1 空 `interps` / L2 聚焦 owner 分支**（`!composing` 门控，使用该输入框自身视口高度，保持 `goal_x_pt`）。
   - **解除 `tab_inserts` 键盘陷阱**：`text_input(..., multiline=true, tab_inserts~ = false)`；L1 仅在 `multiline && tab_inserts && (mods & mod_ctrl) == 0U` 时消费 `insert_tab`/`backtab` 做缩进/反缩进（**结合 §6 探针 2 实测**：macOS `Shift+Tab` 在 `interpretKeyEvents:` 中仍产出 `insertTab:` 而非 `insertBacktab:`，故收到 `insert_tab` 且 `(mods & mod_shift) != 0U` 时必须按反缩进处理）；**L4 显式放行 `Ctrl+Tab` / `Ctrl+Shift+Tab`** 作为焦点逃逸（已由 §6 探针 2 证实：AppKit 产出 `selectNextKeyView:` 并被 `nb_selector_code_from_sel` 丢弃为 `interps=[]`，无需改线格式）。
4. **大文档扩展门控**：P3.3 交付 `10k / 100k / 1M` UTF-16 码元输入/滚动基准；仅当实测越界时才单独立项行索引 `TextDoc`（复用 `VarHeightIndex` + 窗口化 IME 镜像探针）。

### 3.2 P3.3b — 可变行高 `VirtualList`（`Scene` 独占列 + 双 Fenwick 自适应 + `VarListEditLog`）
1. **热/冷单写者切分（精确列举全部 `vl_row_h` 路径与防覆写）**：
   - **`FrameArena` 零新增 `Double` 列**（较 v1 削减约一半 `web_preview.wasm` 增量）：仅在 `Scene` 新增 `vl_origin_d : Array[Double]` 与 `vl_total_h_d : Array[Double]`。
   - **4 处共享热路径改按 `(self.control_flags[slot] & ctrl_virtual_list) != 0U` 门控**并直接读取 `vl_total_h_d[slot]` 与 `vl_origin_d[slot]`：`packages/nativebit/engine/layout.mbt:465`、`packages/nativebit/engine/frame_arena.mbt:648`（`set_scroll_offset_d`）、`:715`（`max_scroll_d`）、`:737`（`child_origin_d`）。
   - **明确模式隔离（4 处定高路径凭 `vl_row_h == 0.0` 自动跳过）**：
     - 定高 VL 维持 `vl_row_h > 0.0 && vl_bucket_h > 0.0`，`write_node_fields` 按 `vl_first_row * vl_row_h` / `vl_total_rows * vl_row_h` 写入 `vl_origin_d`/`vl_total_h_d`（与既有 100k 定高快路径和 `PersistSlice 1_999_000.1` **逐 bit 相等**）；
     - 变高 VL 强制 `vl_row_h = 0.0 && vl_bucket_h = 0.0`，从而让定高专属路径自动跳过：`frame_arena.mbt:753`（`virtual_list_state`）、`:777`（`collect_virtual_list_ids`）、`:791`（`virtual_list_needs_bucket`）与 `packages/nativebit/engine/persist.mbt:131`（固定 `export_scrolls_dfs` 分支），`element/` 侧 AD 与恢复逻辑按变高 API 接管；
     - `write_node_fields` 遇 `new_vl_row_h == 0.0` 时仅在 `!reused` / `free_subtree` 归零，**跳过覆写 `vl_origin_d`/`vl_total_h_d`/`vl_total_rows`/`vl_first_row` 且不将其计入 `vl_changed`**，绝不覆写冷路径写入的值或误清 `measure_cache`！
     - **`virtual_list_var` 行包装器布局铁律**：每个已物化行包装器在 `lower` 时必须强制 **`flex_shrink = 0.0` 且主轴 `h = Auto`**（否则父容器视口定高 + 240 pt overscan 会触发 Flexbox 无底线压缩导致自适应 `est_q` 越压越小、永不收敛）；`VarHeightIndex` 测量并回写每行布局结果主轴尺寸；Runtime 独占入口 `Scene::set_var_vl_metrics(id, total_rows, first_row, origin_d, total_h_d)` 同步 `vl_total_rows`/`vl_first_row` 供 P3.5 AX 一致读取。
2. **双 `Int64` Fenwick 自适应均值索引（`packages/nativebit/engine/var_height_vl.mbt`）**：
   - 使用两棵 `Int64` 1/64-pt Fenwick 树（`sum_measured_q`、`count_measured`），全局估计行高 `est_q` 动态取已测行均值（未测时用初始 `initial_est_pt`）：
     - `prefix_q(r) = (r - count_measured(r)) * est_q + sum_measured_q(r)`，**`est_q` 变化为 `O(1)`，彻底解决 `k=10` 慢收敛问题**；
     - `prefix_pt`、`row_at_y`、`set_measured` 与**尾追加快路径 `push(n)`** 均为 `O(log n)`；中段 `splice(pos, del, ins)` 重建 `O(n)`。
3. **滑窗 `VarListEditLog` 消费协议（支撑“50 行前插锚点漂移 0 px”）与滚动锚定**：
   - 应用 Model 携带纯值滑窗日志 `VarListEditLog { rev : UInt32, edits : Array[VarListEdit] }`（`Splice(pos, del, ins)` / `Append(count)` / `Reset(total)`）传入 `element::virtual_list_var(..., row_key? : (Int32) -> UInt64)`：
     - **消费契约**：`edits[i]` 对应修订号 `rev - edits.length() + 1 + i`（应用可随时裁剪头部仅保留最近 `K` 条，流式场景内存有界）；Runtime 在 `layout` **之前**仅应用 `edit_rev > last_applied_rev` 的条目并同步重映射 `anchor_row`；
     - **断层处理**：当 `last_applied_rev < rev - edits.length()` 发生断层重建时，若应用提供了内容 `row_key` 则按内容 key 重锚，否则诚实保持当前滚动偏移并接受一次性漂移（不误用基于下标的 `virtual_list_row_key`）。
   - 视口窗口按**像素 overscan（如 `overscan_pt = 240.0`）**由索引精确计算 `(first_row, end_row)`，单帧内允许有界 `<= 2` 轮收敛；支持 `TopAnchor` 与 `BottomAnchor`，在结构 splice、高度回写或 `est_q` 变化后执行**单次** `set_scroll_offset_d` 补偿（增量积分保留触控板惯性，底部边界加滞回防抖）。
   - `ActiveDescendant` 翻页/显露切换至 `prefix_pt`/`row_at_y`（`RevealActive` 将目标行设为当帧补偿锚点）；`PersistSlice` 补齐冷路径 **`encode_vl_anchor_var` + `decode_vl_anchor_var`**（`row_h_bits == 0UL` 哨兵）；`audit_scene_ext` 对已挂载行高度与索引偏差超过 `0.5 pt` 容差报 `Warn`。

### 3.3 P3.4 — 受控宿主离屏表面逃生舱（`NBEX` v1 `SurfaceQuad` + 强租约三槽环）
1. **声明式原语、静态泛型 `SurfacePort` 与专用 `push_surface_quad`**：
   - `packages/nativebit/engine/surface_port.mbt`（Runtime 独占，R1/R2/R3 合规）：
     - `SurfaceRef { id : UInt32, gen : UInt32 }`、`SurfaceFit { Stretch, TopLeft1to1 }`；
     - `pub(open) trait SurfacePort`（仅作静态泛型约束，禁 trait object）：`is_alive(Self, SurfaceRef) -> Bool`、`size_px(Self, SurfaceRef) -> (Int32, Int32)?`、`revision(Self, SurfaceRef) -> UInt64`、`release(Self, SurfaceRef) -> Unit`，配纯 MoonBit `MockSurfacePort` 供四后端与 `--script surface-ext` 测试。
     - `element::surface(ref_, w_pt, h_pt, fit~ = TopLeft1to1, bg~ = @nb.Color::transparent())`（强制 `border = 0`、`shadow = none`）。
   - **专用 `PacketEncoder::push_surface_quad`（根除透明占位被裁剪缺陷）**：
     - 仅在 `empty_clip_depth > 0`、`!rect_intersects_clip_i64`、`w <= 0 || h <= 0` 或 `eff_opacity <= 0.0` 时剔除——**绝不因占位 `bg` 透明而剔除 `SurfaceQuad`**；基础 Quad 携带节点呈现圆角半径（`× min(sx, sy)`）供 `surfacePSO` 做自身圆角 SDF + 裁剪栈 SDF 叠加；仅当 `quads.length()` 严格前进 1 时发射 `NB_EXT_SURFACE_QUAD`。
2. **`NBEX` v1 `kind = 3U` 严检契约、单一能力真源与工具链对齐**：
   - `host_cap_offscreen_surface = 1U << 2`（`4U`），`host_cap_all = 0x7U`；`ext_node_count` 计入表面节点。
   - **C / MoonBit 100% 双射校验**：
     - 仅含 `SurfaceQuad`（无 `IconQuad`）的帧**必须 `icon_epoch == 0U`**；
     - `p0 = surface_id (> 0)`、`p1 = surface_gen (> 0)`、`p2 = opacity_u16 ((p2 >> 16) == 0U)`、`p3 = fit | (straight_alpha << 8)` 严查 **`p3 ∈ {0U, 1U, 256U, 257U}`**（即 `(p3 & ~0x101U) == 0U`；P37 起 fit 可以是 `2`，重复铺满，须同时带能力位 `32`）、`p4..p9 == 0U`，任一非法即报 `InvalidEntryPayload` / `NB_SUBMIT_RETRY`。
   - **单一缓存能力真源**：原生 `NbAppContext` 在管线构建期由核心 PSO（`quadPSO`/`glyphPSO`/samplers）与逐项可选 PSO（`iconPSO`/`surfacePSO`）一次性计算并缓存唯一 `supportedCaps`，供 `nb_host_app_caps`、`nb_window_macos.m` preflight、`nb_metal_renderer.m` 与离屏目标共用；仅 `surfacePSO` 构建失败绝不拖垮基础窗口创建或制造 preflight/render 分叉；同步将 `nb_metal_renderer.m:1357-1367` 的 `DrawQuadRange` 游标推进通用化以适配 `kind = 2 | 3`（覆盖 `icon → surface → icon` 与空裁剪场景）。
   - **Fit 与色彩契约**：`TopLeft1to1` 在物理像素空间取源纹理与目标矩形交集（未覆盖区回退基础占位背景，UV 按源像素精确映射；非恒等缩放变换下回退线性采样）；预乘源须线性预乘后再 sRGB 编码，`p2` 不透明度仅应用一次且独立于占位背景 Alpha。
   - **工具链同步**：`nbfp_to_svg_ext` 输出确定性 `<rect data-surface-id=... data-surface-gen=... data-fit=... data-opacity=.../>`；`audit_scene_ext` 与 `InspectorNode.has_surface` 同步覆盖；穷举更新 `SidecarEntry` 匹配点。
3. **强租约 Metal 三槽纹理环与生命周期安全**：
   - 每个 `NbOffscreenSurface` 维护 3 槽 `id<MTLTexture>` 环（`BGRA8Unorm_sRGB`，创建标志区分 `Shared` CPU 上传与 `Private` 同队列 GPU 生产），状态拆分为 `published_slot`、`producer_leased_slot` 与每槽 `inFlight` 计数：
     - 生产者申请槽位严格排除 **`published_slot`、`producer_leased_slot` 与任意 `inFlight > 0` 的槽**（三槽天然满足 1 发布 + 1 GPU 在途 + 1 生产租约，永不覆盖已发布帧）；
     - 租约持有对不可变 backing generation 的强引用（resize/destroy 期间 CPU 拷贝安全，老 backing 随最后读写者归零释放）；发布严格序列化于 CPU 拷贝完成或同 `app.commandQueue` GPU 编码提交之后（乱序/过期代次发布直接丢弃）；无空闲槽时生产者延迟/丢弃新帧并继续展示最新 `published_slot`（而渲染器上传环耗尽维持 `Retry`）；
     - 消费者仅在 Phase A `surface->_lock` 下原子读取 `published_slot` 并递增 `inFlight`（绝不在 P4 预检期 pin），在 `MTLCommandBuffer` completion handler 与失败中止路径成对递减；表面销毁后渲染器回退绘制占位 Quad 且仍返回 `Accepted`（不新增 `SubmitResult`）。
   - **逐消费端修订失效与唤醒闭环（多窗共享 `SurfaceRef` 必达重绘）**：
     - 生产者每次 `publish`/`resize`/`destroy` 在 `surface->_lock` 下递增 `surface.revision : uint64_t`、推进 `pendingSurfaceSerial` 并合并投递 1 次 `NB_WAKE_EVENT_SUBTYPE`（零重入）。
     - 每轮外层协调器在 `needs_tick()` 与 `frame_prepare_candidate` 脏位门控**之前**，对每个活跃窗口调用 `Runtime::poll_surfaces(surface_port)`：将当前挂载的每个 `SurfaceRef` 的 `surface_port.revision(ref_)` 与该 `Runtime` **私有的 `last_seen_surface_rev : Map[UInt64, UInt64]`** 比对；凡有变化即调用 `self.scene.mark_dirty(@engine.dirty_paint)`（零 layout！）并更新观测记录（遮挡窗口保留最新待绘变化，曝光即绘），从而保证共享同一 `SurfaceRef` 的多个窗口各自独立标脏重绘。

---

## 4. Wave 3 · 按需无障碍树、门控实测与旗舰工作台基准（P3.5–P3.6）

> **本波次 `web_preview.wasm` 增量硬限：`0 B`、`0` 函数。**

### 4.1 P3.5 — 纯 `element/` 按需 `NSAccessibility` 树与 `NBAX` v1
1. **无动作节点全覆盖映射（`web_preview.wasm` 0 B）**：
   - `Element[Msg]` 新增 `ax_role_flags : UInt32`（`Group=1..Dialog=10`, `ax_flag_hidden=1<<16`）与 `ax_label : String`（`Element::map` 透传），经 `.ax(role~, label~)`、`.ax_label(s)`、`.ax_hidden()` 声明；`lower()` 写入临时 `Map[Int32, AxMeta]`（**绝不**污染 `ActionTable` 或 `SceneColdState` / `ArenaColdData`）。
   - 在 `packages/nativebit/engine/packet_ext.mbt`（或 `packages/nativebit/engine/inspector.mbt`）新增 Runtime 独占冷辅助 `pub fn Scene::stable_ids_in_arena_order(self : Scene, arena : FrameArena) -> Array[StableId]`（复用 `sync_ext_walk` 同源遍历，`web_preview` 不可达 -> **0 B / 0 函数**）；每次 `reconcile` 后整体重建 `Runtime.ax_by_pk : Map[UInt64, AxMeta]`，并在 `frame_settle_final_result` 的 `Accepted` 边界同步冻结进 `AxSnapshot`。
   - 默认推导与过滤：`Text` → `StaticText`、`ctrl_text_input` → `TextField`/`TextArea`（抑制内部 `ctrl_editable_text`）、可点/可聚焦 `Box` → `Button`（拼接子文本上限 256 CU）、`ctrl_virtual_list` → `List`（仅暴露已物化行并携带绝对 `row_index`/`row_count`，兼容定高与变高 VL）；过滤 `Exiting` 与 `< accepted_inert_floor`，保留零面积聚焦节点；`ctrl_disabled` 保留并置 `enabled = false`。
2. **空闲激活、尾沿刷新与 30s 滞回（彻底杜绝首帧/尾帧失踪）**：
   - 首次 AppKit AX 查询触发 `axActive = YES` 并投递唤醒事件；协调器检测到 `axActive` 从 `false → true` 时，**复刻 `InspectorSnapshot` 空闲物化路径**：若窗口已至少接受过一帧且干净（`!is_mutated_since_accept && !last_submit_rejected`），**零额外提交**直接从已接受状态物化并推送首份 `NBAX` 快照；否则请求 1 帧捕获，绝不在 `Retry` 推送候选几何。
   - 推送节流 ≤10 Hz（焦点变更立即推送）并由外层循环维护**尾沿截止定时器**（`pending_ax_push` -> 设有限 `wait_ms`）与 **30s 失活定时检查**（超过 30s 无查询且 `!isVoiceOverEnabled` 时自动失活并清空宿主缓存）。
3. **冻结 72B `NBAX` v1 线格式（`element/ax_packet.mbt`）、宿主不可变值仓库与总量溢出治理**：
   - **32B Header（LE）**：`@0 magic="NBAX"(0x5841424E)`、`@4 version:u16=1`、`@6 hdr_bytes:u16=32`、`@8 frame_id:u32`、`@12 focused_idx:i32(-1=none)`、`@16 node_count:u32`、`@20 str_pool_off:u32`（8 字节对齐，等于 `32 + node_count * 72`）、`@24 total_bytes:u32`、`@28 rev_flags:u32`（`bit 31 = tree_truncated (0x80000000U)`、`bit 30 = str_truncated (0x40000000U)`、低 30 位为单调递增快照修订号 `1..0x3FFFFFFF`）。
   - **72B Node Record（LE，8 字节对齐）**：`@0 packed_id:u64`、`@8 parent_idx:i32(-1=root, 否则严格 < own_idx)`、`@12 role:u32`、`@16 x,y,w,h:f32×4`（view 顶左 pt，有限且 `w,h >= 0`）、`@32 label_off:u32`、`@36 label_cu:u32`、`@40 value_off:u32`、`@44 value_cu:u32`、`@48 sel_start:i32`、`@52 sel_len:i32`、`@56 flags:u32`（`enabled=1, focused=2, press=4, settable=8`, `bits 4..5 = value_mode: 0=Empty | 1=Inline | 2=Unchanged | 3=ExternalStore`）、`@60 row_index:i32`、`@64 row_count:i32`、`@68 value_total_cu:u32`。
   - **不可变宿主值仓库、确定性标签/值双分池与零重入推式分块（彻底消除纯标签超池、256×64KiB 值溢出与节流基线漂移）**：
     - 宿主每个窗口维护不可变已提交值表 `axCommittedValues : NSDictionary<NSNumber*, NSString*>`，**绝不在 AX 回调内回拉 MoonBit**（严守铁律 #5）。
     - **严格以“最后一次成功发布的宿主基线”判定 `Unchanged`**：MoonBit 侧维护 `last_published_ax_values : Map[UInt64, String]`，**仅在 `nb_host_window_publish_ax_snapshot` 返回成功后原子更新**（并裁剪已卸载 `packed_id`）；首次激活、30s 失活清空缓存、窗口重建或发布失败时立即清空该表以强制下一次下发完整基线。由此彻底杜绝节流跳过中间帧（`A → B[throttled] → B`）误发 `Unchanged` 而复用旧值 `A`，并严格区分 `0 = Empty` 与 `2 = Unchanged`（未变非聚焦输入框绝不因无关帧被清空）。
     - **代数恒成立的 16 MiB 总包硬上限**（`32B header + <= 12 MiB - 64B 结构表 + <= 4 MiB 内联池 <= 16 MiB`）：
       - **结构表上限 `12 MiB - 64B`**（最多 `174,761` 节点）：超限时确定性截断尾部非聚焦兄弟节点，始终完整保留聚焦祖先链并置 `tree_truncated`；
       - **内联字符串池上限 `4 MiB`（划分标签子预算 `<= 2 MiB` + 剩余全归值内联，保底 `>= 2 MiB`）**：
         - *标签分配*：单标签硬上限 `<= 256 CU`（512 B，覆盖 `.ax_label` 与子文本拼接），先优先分配聚焦祖先链、再按 DFS 顺序写入；累计达 2 MiB 标签子预算后，剩余标签按合法 UTF-16 标量（不拆代理对）边界确定性截断至可容纳长度或 `0 CU`，并置头标志 `str_truncated`（如 9,000 个 256-CU 按钮可合法编码且永不超池）；
         - *值分配与外部暂存*：单值内联上限 `64 KiB`，凡单值 `> 64 KiB` 或超出当帧剩余内联值预算的值，改由外层安全点在发布 `NBAX` 前调用 `nb_host_window_ax_stage_value_chunk(win, rev, packed_id, offset_cu, utf16_ptr, len_cu, total_cu)` 并将该记录标为 `value_mode = 3 (ExternalStore)`；随后 `nb_host_window_publish_ax_snapshot` 校验全部边界、`packed_id` 唯一性、`focused_idx` 与 DAG 序后，**一次性原子提交 `{tree, committed_values}` 并裁剪已卸载 `packed_id`**，紧接着才发送去重/合并的 `NSAccessibilityPostNotification`（`liveResize` 期间延后）。
   - **单窗包装寿命与实时坐标**：`NbAxElement` 绑定 `(window_id, packed_id, __weak ctx)`，`nb_host_window_destroy` 显式置 `invalidated = YES` 并清空包装表与值表；`accessibilityValue` / `accessibilityStringForRange:` 直接同步读取不可变 `axCommittedValues`（覆盖全部导出字段）；`accessibilityFrame` 每次查询实时调用 `convertRect:toView:nil` + `convertRectToScreen:`。
4. **无重入 AX 动作与双重语义校验**：
   - `accessibilityPerformPress` / `setAccessibilityFocused:YES` / `setAccessibilityValue:` 先检查容量再入队并登记进 §2.1 统一调度账本 + 置 `barrierPendingSerial` + 唤醒，零同步 MoonBit 调用。
   - `Runtime::apply_ax_action` 从 **`accepted_actions`**（绝非 `pending_actions`）派发，且同时校验目标 `packed_id` 在**导出 `AxSnapshot` 的角色/动作标志**与**当前存活 `Scene` 状态**双侧合法（防槽位复用或角色变化误触发）。

### 4.2 P3.6 — 四项按需门控阈值（Gate-Driven Optional）
Phase 3 主线**仅落地测量仪器与实测决策文档 `docs/phase3-gate-decisions.md`**，4 项优化全部保持 NO-GO 默认状态：

| 门控项 | Phase 3 主线仪器 | 客观触发门槛（全部满足方单独立项） |
|---|---|---|
| **Opt-1 · 触控板橡皮筋** | 边界手势脚本 + 强迫选择盲测协议 | `N >= 6` 独立试测者在 120Hz 触控板 A/B 盲测（对比原生 `NSScrollView`）中 ≥2/3 主动指出边界生硬，且脚本可复现对比。 |
| **Opt-2 · 宿主 ASCII 快路径** | 域级 `nb_host_domain_shape_stats(domain_or_app, out[4])`（调用数、总 ns、命中/未命中） | 稳态热缓存下 shaping 占帧 CPU **≥ 25%** 且 **p95 ≥ 1.0 ms/帧**；若立项须通过与 `CTLine` 100% 差分门禁且端到端提速 ≥15%。 |
| **Opt-3 · 4K/5K 离屏脏区缓存** | `MTL_DEBUG_LAYER=0` + 插电非低电量下同时记录 `GPUEndTime - GPUStartTime` 与 commit-to-completed 墙钟 | 5K（5120×2880 px）单输入框打字场景下 **GPU p95 > 4.0 ms**、中位变化面积 **< 15%** 且 scissor-only 原型回收 ≥50% GPU 耗时（若 <2 ms 永久 NO-GO）。 |
| **Opt-4 · 双进程热重载** | 旗舰工作台开发期重启统计、重启→可交互 ms 与 `PersistRestoreReport` | 接入真实 PTY/LSP 后重启→可交互 **p50 > 2000 ms**，或每周 ≥3 次 `LiveState` 丢失阻塞且日均重启 >20 次（归 Phase 4 专题）。 |

### 4.3 P3.6 — 旗舰工作台演进与 Electron / NSH 量化基准体系
1. **旗舰工作台（原地演进 `apps/workbench`，不新增 `apps/studio`）**：
   - 既有 **9 条 CI `--script` 门禁**（`builtin`..`inspector-ext`）全部原样通过，新门禁严格**追加**于末尾：`multi-window-shell`、`editor-varlist`、`surface-ext`、`ax-tree`。
   - 组合形态：主 `Peer` 窗（100k 定高 VL + 含 Undo/Redo/双三击的多行中文 IME 编辑器 + `Cmd+K` + 嵌套菜单 + 原生菜单栏 + Open/Save 文件面板）+ 第二 `Peer` 窗（可变行高 AI/日志流 + 实时 `SurfaceQuad` Metal 图表/终端）+ `Cmd+Option+I` 非激活只读 Inspector + 按需 VoiceOver 无障碍树 + 可重现 `NativeBit.app`。
2. **双层基准套件（`bench/run_bench.py` + `bench/electron-baseline/`）**：
   - **PR CI 层（零墙钟抖动）**：仅锁确定性指标——`web_preview.wasm`（`<= 98,200 B` / `<= 484` 函数 / `0` imports）、Release 原生二进制体积（基线 +10% 上限）与 `--script` 确定性逻辑计数器。
   - **固定物理机实测层（`--bench-live <W0..W7>`）**：每份报告强制附披露块（芯片/内存/macOS/显示器 Hz/AC 电源模式/冷热页缓存/Git SHA/工具链与 Electron/Chromium 精确版本），对 NativeBit 与 Electron 均汇总**整棵进程树（Main + Renderer + GPU + Helper）**的 `phys_footprint` 与 `proc_pid_rusage` CPU%：
     - `W0` 冷启（N=10）：`posix_spawn` → NativeBit 首帧 `Accepted` `MTLCommandBuffer` `addPresentedHandler:` vs Electron 首帧 post-paint `rAF` + 合成提交（非 `ready-to-show`）；
     - `W1` 10s 空闲（目标 `< 0.1%` CPU + 进程树 RSS）；`W2` 100k 滚动；`W3` 流洪峰输入延迟；`W4` 120Hz 弹簧帧间隔 p95/p99；`W5` 5K 缩放与单输入框打字 GPU/墙钟；`W6` 组字期滚动延迟与 `discard_ime == 0`；`W7` **多窗并发**（2 个 `Peer` + Inspector，Peer A 持续滚动同时 Peer B 连续输入，测帧间隔 p95 与输入延迟）。
     - 若测试机无可运行 NSH 对等构建，报告明示 `"NSH: not measured"`，严禁估算。

---

## 5. 分波排期总表与硬退出门禁

| 批次 | 波次 | 核心交付 | `web_preview.wasm` 预算 | 关键退出门禁 |
|---|---|---|---|---|
| **P3.1** | Wave 1 | `nb_host_window_create_ex`、64 位统一有序调度账本（稳定分组句柄 + 已出队 `NSEvent` 重放 + `ack_barrier`）、`element/host_command.mbt`、非模态退出令牌 + 默认 Quit 菜单（同步更新 `test_f3_key_norm.m`）、`Scene::release_all_shapes` + `Runtime::dispose`、ProMotion 节拍与多窗 `liveResize` 治理 | **0 B / 0 函数**（97,212 B / 484） | 双可编辑 `Peer` + 面板混序 `K1/Menu/K2` 零跨窗 IME 串扰与 A/B/A 单次渲染；过期 IME 分组 purge 不影响待处理键 `B`、阻塞首键重放、serial 跨 `2^32` 测试全绿；共享域交替关窗后 `shape_count == 0 && icon_count == 0` 且不 bump epoch；`Cmd+Q` 零双发与零模态死锁；空闲 0 tick/0 submit；60/120Hz 失唤醒竞态单测绿。 |
| **P3.2** | Wave 1 | 原生 `NSMenu`（含 `Cmd+M` 去重、IME 保护、`on_context_menu` 右键路径与 `Cancel(P)` 捕获清理）、非阻塞 `NSOpenPanel`/`NSSavePanel` + `DeterministicDialogPort`、`strip -S` 前置的可重现 `.app` 打包脚本 | **0 B / 0 函数** | 菜单点击/快捷键单次计数、左键按住时右键弹菜单先发 `Cancel(P)` 不卡按下且不吞下一次点击、宿窗关前 `cancelTracking`；文件面板取消/乱序/关窗不破坏终态 `Selected`；双不同绝对构建目录 `.app` 相对清单与签名后二进制哈希逐字节一致，`codesign --verify --strict` + `otool -L` 仅系统库。 |
| **P3.3** | Wave 2 | 单点 `EditOp` + `EditHistory` + `base::UndoableEditField`、`ClickTracker`、L1/L2 多行翻页 & L4 `Ctrl+Tab`、可变行高 `VirtualList`（`Scene` 独占列 + `flex_shrink=0/Auto` + 双 Fenwick 自适应 + 滑窗 `VarListEditLog` + `encode/decode_vl_anchor_var`） | **`<= +200 B` / 0 函数**（`<= 97,500 B` / 484） | 100k 定高与 `PersistSlice 1_999_000.1` 逐 bit 不变；IME 替换选区后丢弃组字 Undo 准确；50 行前插与上滚锚点漂移 `0 px`；`k=10` 3 帧内收敛；四后端 `dump_tree` 逐字节一致；产出 10k/100k/1M 文档基准。 |
| **P3.4** | Wave 2 | 静态泛型 `SurfacePort` + `MockSurfacePort`、专用 `push_surface_quad`（支持透明占位 + 节点圆角）、`NBEX` kind-3 严检 + 单一缓存 `host_caps` + 通用游标推进、强租约 Metal 3 槽环 + 逐消费端 `poll_surfaces` 标脏 + `surfacePSO` | **`<= +250 B` / 0 函数**（累计 `<= 98,200 B` / 484） | C/MoonBit kind-3 坏包（含 `icon_epoch=0`、`p3` 保留位）100% 一致；`icon→surface→icon` 与空裁剪对齐；多窗共享同一 `SurfaceRef` 发布新帧后双方均标脏重绘；`MTL_DEBUG_LAYER=1` 通过透明占位、1:1 像素交集、sRGB 半透明饱和色、圆角 SDF、在途销毁与无槽 `Retry` 零 pin 泄漏。 |
| **P3.5** | Wave 3 | `element/` AX 元数据 + `Scene::stable_ids_in_arena_order`、`element/ax_packet.mbt`（72B `NBAX` v1 + 不可变宿主值仓库四态分块 + 2 MiB/2 MiB 标签值双分池）、空闲零提交首帧物化与尾沿/30s 定时器、单窗 `NbAxElement` 缓存 + 账本无重入动作 | **0 B / 0 函数** | `test_ax_bridge.m` 验证坏包拒收、未变非聚焦字段保持可见、节流 `A→B→B` 与缓存重置后基线不复用 `A`、纯标签 9,000×256-CU 按钮触达 2 MiB 标签预算按 UTF-16 标量边界截断并置 `str_truncated`、256×64KiB 变更字段分块不超 16 MiB、包装器代际与销毁失效、负原点多屏翻转、空闲首帧即达、AX 动作零同步重入与双侧语义校验；`--script ax-tree` 四后端通过；`[manual-foreground]` VoiceOver + Accessibility Inspector 验收。 |
| **P3.6** | Wave 3 | 旗舰 `apps/workbench` v3、Opt-1..4 仪器与 `docs/phase3-gate-decisions.md`、`bench/run_bench.py` + `bench/electron-baseline/` + `docs/phase3-benchmark-report.md` | **0 B / 0 函数**（终态 `<= 98,200 B` / `<= 484` / `0` imports） | 原 9 条 + 新 4 条 `--script` 全绿；`MTL_DEBUG_LAYER=1` 全绿；PR CI 零墙钟门禁；进程树口径基准报告含完整披露块。 |

---

## 6. 编码前 4 项 macOS 真机探针实测结论（已于 2026-12-10 完成）
> **实测环境**：macOS `27.0.1`（`26A434`）、macOS SDK `27.2`、Apple M5 Max（`arm64`，`unifiedMemory=1`），全部探针使用 `-fobjc-arc -Wall -Wextra -Werror -O2` 编译执行。

1. **Live Resize 多窗与 App Menu 组字探针（P3.1/P3.2 前）— PASS（附人工前台边界）**：
   - 顶层 `NSApp.mainMenu` 子类覆写 `performKeyEquivalent:` 检测 `keyWindow.firstResponder` 的 `hasMarkedText == YES` 并返回 `NO` 后：**1 级子菜单（`File → Save`, `Cmd+S`）与 2 级嵌套子菜单（`File → Sub → Nested`, `Cmd+J`）均被完整阻断**（`saveCount=0`, `nestedCount=0`），`[NSApp sendEvent:]` 将原键直接送达 `view::keyDown:` → `interpretKeyEvents:`；`hasMarkedText == NO` 时菜单正常触发且不落入 `keyDown:`。
   - 宿窗挂载 Sheet（`beginSheet:completionHandler:`）且宿窗视图 `marked=YES` 时，`NSApp.keyWindow` 切换为 Sheet，顶层检查不会误阻断 Sheet 内快捷键（`pkeBlockedDelta=0`, `saveCount=1`）。
   - 非模态一次性退出令牌握手实测通过：首次 `Cmd+Q` 返回 `NSTerminateCancel` 并登记 `token`（零模态死锁），二次授权调用 `[app terminate:nil]` 命中 `NSTerminateNow` 并清空令牌。
   - 双 `Peer` 窗口（`releasedWhenClosed = NO`、`CAMetalLayer` `contentsGravity = kCAGravityResize`）程序化调窗独立触发 `windowDidResize:`；*(未验证边界：物理鼠标拖拽拉伸观感与真实中文输入法候选窗前台交互仍属 `[manual-foreground]`。)*
2. **AppKit `Ctrl+Tab` / `Shift+Tab` / `PageUp` / `PageDown` 探针（P3.3 前）— PASS（捕获 2 项落地修正）**：
   - `Ctrl+Tab` 与 `Ctrl+Shift+Tab` 均完整通过 `[NSApp sendEvent:]` 抵达 `keyDown:`（未被 `NSWindow` key-view loop 截胡），`interpretKeyEvents:` 产出 `doCommandBySelector:@selector(selectNextKeyView:)`，恰好被现有 `nb_selector_code_from_sel` 过滤为 `interps = []`，因此无需修改冻结 `HostEvent` 线格式即可在 L4 放行焦点逃逸。
   - **关键实测发现 #1**：`Shift+Tab`（无论 `\x19` 还是 `\t`）在 `interpretKeyEvents:` 中产出的是 **`insertTab:`** 而非 `insertBacktab:`；P3.3 反缩进必须同时匹配 `insert_backtab` 与 `insert_tab + mod_shift`。
   - **关键实测发现 #2**：`PageUp/Down`（`scrollPageUp:/Down:`）、`Shift+PageUp/Down`（`pageUp/DownAndModifySelection:`）、`Opt+PageUp/Down`（`pageUp:/Down:`）全部被现行 `nb_selector_code_from_sel` 过滤为 `interps = []`，P3.3 在 L1/L2 聚焦分支直接按 `keycode 116/121 + mods` 处理即可，零线格式变更。
3. **Metal sRGB 纹理与存储模式拆分探针（P3.4 前）— PASS**：
   - 在 `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` 下，`MTLPixelFormatBGRA8Unorm_sRGB` 的 `MTLStorageModeShared`（`ShaderRead`）与 `MTLStorageModePrivate`（`ShaderRead | RenderTarget`）及带 `MTLTextureUsagePixelFormatView` 的线性视图全部零报错/零警告通过。
   - 半透明饱和橙（线性 `(1.0, 0.2, 0.0)`，`A≈0.5`，`opacity=0.8`）叠底深蓝在 **1× 与 2×** 下读回均与解析线性混合值误差 `<= 1 LSB`（`Shared` straight-alpha 误差 `(0,0,0)`，`Private` GPU premul 误差 `(0,-1,0)`）。
   - **落地约束**：MSL 常量缓冲中含 `float4` 字段时须按 16B 对齐排布并在 C 侧用 `_Static_assert` 锁定结构体大小。
4. **AX 菜单项角色字符串探针（P3.5 前）— PASS（捕获 2 项落地修正，附 TCC 边界）**：
   - 确认全部标准常量：`AXGroup` / `AXButton` / `AXTextField` / `AXTextArea` / `AXStaticText` / `AXList` / `AXRow` / `AXMenu` / `AXMenuItem` / `AXDialog` / `AXSheet` / `AXPopover`；翻转视图（`isFlipped == YES`）经 `convertRect:toView:nil` + `convertRectToScreen:` 坐标换算零误差（实测 `548.0 == 548.0`）。
   - **关键实测发现 #1**：自定义 `NSAccessibilityElement` 设为 `AXMenuItem` 时 `accessibilityPerformPress` / `accessibilityTitle` / `accessibilityLabel` 均合法且描述为 `"menu item"`；P3.5 的 `NbAxElement` 需同时对 `AXMenuItem`/`AXButton` 提供 `accessibilityTitle` 与 `accessibilityLabel`。
   - **关键实测发现 #2**：`NSAccessibilityRoleDescription(AXGroup, AXDialog)` 返回 `"group"` 而非 `"dialog"`；P3.5 对 `AxRole::Dialog` 节点须显式覆写 `accessibilityRoleDescription` 返回 `"dialog"`（或对 Sheet 使用 `AXSheet`）。
   - *(未验证边界：无头终端无 Assistive Access TCC 权限，`AXUIElementCopyAttributeValue` 返回 `-25208 (kAXErrorAPIDisabled)`；真实 VoiceOver 朗读与 Accessibility Inspector 树检留待 P3.5 `[manual-foreground]` 验收。)*
