# Phase 3 门控优化决策记录（Opt-1 .. Opt-4）

本页记录 [Phase 3 规范](phase3-spec.md) §4.2 的四项决策。现行 [`nativebit.py dev`](dev-restart.md) 在保存后终止并重建应用，未启用 Opt-4 的双进程状态迁移。`--locked` 核对 SDK 快照，窗口状态仍由应用自行保存。评估是否重启某项实验时，请用[同机对照流程](../bench/electron-baseline/README.md)重新采样，并逐项对照下表的触发条件。

> **实测日期**：2026-12-11（UTC `2026-12-11T12:15:00Z`）
> **测试基线**：Git `1696478` + P3.6 工作树（`Apple M5 Max`, `128.0 GiB`, `macOS 27.0.1 (26A434)`, `AC Power`, `MTL_DEBUG_LAYER=0`，同机对照 `Electron v35.0.0 / Chromium 134.0.6998.44`）
> **总裁决**：**Opt-1、Opt-2、Opt-3、Opt-4 全部维持 `NO-GO`**。Phase 3 主线仅落地测量仪器、基准脚本与裁决证据，不在缺乏客观触发证据的前提下引入额外复杂度。

---

## 裁决总览

| 门控项 | Phase 3 落地仪器 | 本机实测值 | 客观触发门槛 | 裁决 |
|---|---|---|---|---|
| **Opt-1 · 触控板橡皮筋** | 边界滚动脚本 + A/B 盲测协议 | 尚未开展 `N >= 6` 外部试测者盲测 | `N >= 6` 独立试测者在 120Hz 触控板 A/B 盲测（对比原生 `NSScrollView`）中 `>= 2/3` 主动指出边界生硬 | **NO-GO** |
| **Opt-2 · 宿主 ASCII 快路径** | 域级 `nb_host_domain_shape_stats`（`CLOCK_THREAD_CPUTIME_ID` 线程 CPU + 墙钟双口径） | 5K 稳态打字 `W5`: shaping 占帧线程 CPU **`3.98%`**，`shape_cpu_p95 = 0.156 ms/帧`（`glyph_hits = 243,090 / 0 misses`）；100k 整屏跳滚 `W2`: `34.01%`（`shape_cpu_p95 = 0.968 ms/帧`），属每帧 ~22 个全新冷行构建而非稳态热缓存 | 稳态热缓存下 shaping 占帧 CPU **`>= 25%`** **且** **`p95 >= 1.0 ms/帧`**，且需 100% `CTLine` 差分一致 + 端到端提速 `>= 15%` | **NO-GO** |
| **Opt-3 · 4K/5K 离屏脏区缓存** | `nb_host_offscreen_wait_timing` / `nb_host_domain_gpu_stats`（完成回调采集 `GPUEndTime - GPUStartTime` + commit-to-completed） | 5K（`5120×2880 px`）单输入框打字 `W5`（60/60 有效样本）：`gpu_p50 = 0.828 ms`，**`gpu_p95 = 1.767 ms`**，`commit_complete_p95 = 2.131 ms` | 5K 单输入框打字 **GPU `p95 > 4.0 ms`**、中位变化面积 `< 15%` 且 scissor-only 原型回收 `>= 50%` GPU 耗时（`< 2 ms` 永久 NO-GO） | **NO-GO** |
| **Opt-4 · 双进程热重载** | 旗舰工作台 `W0` 真实硬件呈现冷启实测 + `PersistRestoreReport`（`--script editor-varlist`） | `W0` 全流程 `posix_spawn` → 真实 `MTLDrawable.presentedTime > 0` **`p50 = 228.711 ms`**（10/10 有效呈现；同机 Electron 35 为 `396.673 ms`）；`PersistSlice` 往返 `version_mismatch = false, app_restored = true` | 接入真实 PTY/LSP 后重启→可交互 **`p50 > 2000 ms`**，或每周 `>= 3` 次 `LiveState` 丢失阻塞且日均重启 `> 20` 次 | **NO-GO**（归 Phase 4 专题） |

---

## 逐项实测分析与重新触发条件

### Opt-1 · 触控板橡皮筋（Overscroll Rubber-Banding）
- **仪器与协议**：
  1. 滚动脚本门禁：`apps/workbench --script vl-100k` 与 `--script editor-varlist` 覆盖 100k 定高与可变行高列表边界停止与锚点保持；
  2. 强迫选择 A/B 盲测协议：在同一台 120Hz ProMotion Mac 上并排运行原生 `NSScrollView` 列表与 `NativeBit.app` 工作台，由 `N >= 6` 位独立试测者在未告知实现差异的前提下分别做顶部/底部快速惯性轻扫，记录是否**主动**指出边界生硬。
- **裁决**：当前尚未观察到用户或试测者反馈边界生硬，维持 **NO-GO**。

### Opt-2 · 宿主 ASCII 文本整形快路径
- **落地仪器**：
  - 原生 C API：`nb_host_domain_shape_stats(domain_or_app_handle, out4)`（`CLOCK_THREAD_CPUTIME_ID` 线程 CPU）、`nb_host_domain_shape_wall_ns`（墙钟对照）与 `nb_host_domain_shape_stats_reset`，输出 `[shape_calls, shape_cpu_total_ns, glyph_cache_hits, glyph_cache_misses]`（当前见 [Apple 资源域](../platform/apple/native/nb_apple_context.m)与[文本图集](../platform/apple/native/nb_apple_text_atlas.m)）；
  - MoonBit 封装：`AppContext::shape_stats()` / `AppContext::shape_wall_ns()` / `NativeWindow::shape_stats()`（`packages/nativebit/platform/macos/host_stats.mbt`）。
- **实测证据（`MTL_DEBUG_LAYER=0`, `AC Power`, `CLOCK_THREAD_CPUTIME_ID`）**：
  - **稳态热缓存单输入框打字（`W5`, 5K `5120×2880`, 60/60 有效帧）**：
    - `shape_calls = 60`（精确每帧仅整形修改的 1 个输入框）
    - `shape_cpu_total_ms = 5.934 ms`（墙钟 `5.942 ms`），**`shape_cpu_p95_ms = 0.156 ms/帧`**
    - **`shape_cpu_pct = 3.98%`**（远低于 `>= 25%` 门槛）
    - `glyph_cache_hits = 243,090`、`glyph_cache_misses = 0`（**100.0% 字形缓存命中**）
  - **极端 100k 列表整屏跳跃滚动（`W2`, 240/240 有效帧, 每帧跳 +420 pt）**：
    - `shape_calls = 5,288`（每帧 ~22 个全新行文本首次构建）
    - `shape_cpu_total_ms = 189.801 ms`（`shape_cpu_pct = 34.01%`, `shape_cpu_p95_ms = 0.968 ms`），整帧 `cpu_p50 = 2.272 ms` / `cpu_p95 = 2.672 ms`（仍远低于 8.33 ms 120Hz 预算，且热字形缓存 `575,533 hits / 0 misses`）
- **裁决**：稳态热缓存工作负载 `W5` 的 shaping 仅占线程 CPU **`3.98%`**（`p95 = 0.156 ms`），远未触发门槛；维护第二套与 CoreText 逐字符差分对齐的 ASCII 整形器风险高于收益，维持 **NO-GO**。若后续 Phase 4 出现真实长日志/代码高频重排使稳态热缓存 `shape_cpu_pct >= 25%` 且 `shape_cpu_p95 >= 1.0 ms`，可凭同套仪器重新立项。

### Opt-3 · 4K/5K 离屏脏区缓存（Damage Rect / Partial Redraw）
- **落地仪器**：
  - 原生 C API：`nb_host_domain_gpu_stats(domain_or_app_handle, out7)`（`addCompletedHandler` 采集 `GPUEndTime - GPUStartTime`、commit-to-completed 墙钟与 `addPresentedHandler:` 首次真实呈现时间戳）以及零 CPU 回读的 `nb_host_offscreen_wait_timing(target_handle, out2)`（当前见 [Apple Metal 渲染器](../platform/apple/native/nb_apple_metal.m)）；
  - MoonBit 封装：`AppContext::gpu_stats()` / `NativeWindow::gpu_stats()` / `OffscreenTarget::wait_timing()`。
- **实测证据（`MTL_DEBUG_LAYER=0`, `AC Power`, `5120×2880 px @ 2.0×`）**：
  - `W5`（60/60 有效提交 + 60 字符真实编辑验证 + 60/60 有效正值 GPU 样本）：**`gpu_p50 = 0.828 ms`**，**`gpu_p95 = 1.767 ms`**，`gpu_p99 = 2.176 ms`；
  - `commit_complete_p50 = 1.294 ms`，`commit_complete_p95 = 2.131 ms`；
  - 低于 `< 2.0 ms` 永久 NO-GO 红线，更远低于 `gpu_p95 > 4.0 ms` 的触发门槛。
- **裁决**：全帧 Metal 管线在 5K 分辨率下已轻松跑进 120Hz（8.33 ms）预算之内，引入脏区保留缓冲会增加显存占用、多窗口损坏同步和圆角/阴影溢出复杂度，维持 **NO-GO**。

### Opt-4 · 双进程热重载（Hot Reload Daemon）
- **落地仪器**：
  - `W0` 冷启端到端测量（`posix_spawn` → 首帧 `Accepted` 且 `MTLDrawable.presentedTime > 0.0`）与 `PersistRestoreReport`（`--script editor-varlist` 验证 `export_persist_slice` / `restore_persist_slice` 往返无损）。
- **实测证据**：
  - 旗舰工作台冷启 `W0`（`N=10`，10/10 真实硬件呈现）：**`p50 = 228.711 ms`**（`p95 = 256.028 ms`，比同机 Electron 35 快 `1.73×`，远低于 `2000 ms` 触发门槛，差距 ~8.7×）；
  - `PersistSlice` 状态恢复：`version_mismatch = false`, `app_restored = true`。
- **裁决**：当前无真实 PTY/LSP 长驻状态丢失痛点且重启速度极快，维持 **NO-GO**，保留至 Phase 4 接入真实终端/LSP 生态后再按实测数据评估。
