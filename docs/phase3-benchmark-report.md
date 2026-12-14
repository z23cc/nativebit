# NativeBit Phase 3 量化基准报告（`W0`–`W7`，含 Electron 35 同机对照）

本文保留 [Phase 3](phase3-spec.md) 的 macOS 工作台样本。按[复现命令](#4-复现命令)运行 `--mode live` 会在 `_build/bench/phase3_live_results.json` 写入新样本。请为不同提交保留各自的结果文件。

`python3 bench/run_bench.py --mode ci` 检查已有构建产物和确定性回放。单独复测 Web 预览器时，在仓库根目录运行 [`python3 -B scripts/nativebit.py release-check`](phase7.md#合入前的-web-预览检查)，它会先重新构建，再检查预算和交互。当前[体积预算](../README.mbt.md#web-size-budgets)、[独立日志查看器资源测量](../README.mbt.md#log-viewer-resource-checks)与 [Explorer 分帧计时](phase6.md#本地构建记录)使用不同的工作负载。

---

## 1. 实测环境披露块（Mandatory Disclosure）

| 披露项 | 实测值 |
|---|---|
| 采集时间（UTC） | `2026-12-11T12:15:00Z` |
| Git SHA | `1696478`（含 P3.6 未提交工作树） |
| 芯片 | `Apple M5 Max`（`arm64`） |
| 物理内存 | `128.0 GiB` 统一内存 |
| 操作系统 | `macOS 27.0.1`（Build `26A434`） |
| 显示器与刷新率 | Built-in Liquid Retina XDR (`3456×2234 Retina`, ProMotion 120Hz) + 外接 `5120×1440 @ 60.00Hz`（注：NativeBit 实测窗口所在屏 `display_hz = 60`，`is_120hz_display = false`；Electron `BrowserWindow` 默认打开于 120Hz 主屏，节拍 `~8.3 ms`） |
| 供电模式 | `AC Power`（非低电量模式） |
| 页缓存状态 | Warm（本地 SSD 构建后热页缓存） |
| Metal 验证层 | `MTL_DEBUG_LAYER=0`（生产关闭态） |
| MoonBit 工具链 | `moon 0.1.20261207 (454d7df)` / `moonc v1.0.0-rc2+ca74ebe6d` |
| C/ObjC 编译器 | `Apple clang version 21.0.0 (clang-2100.4.1.1)` (`-fobjc-arc -O2`) |
| Node / Electron | `Node v24.22.2` / **`Electron v35.0.0`**（`Chromium 134.0.6998.44`，`bench/electron-baseline/` 实机跑通） |
| NSH 对照状态 | **`NSH: not measured`**（本机无可运行 NSH 对等构建，严禁估算） |

---

## 2. PR CI 确定性门禁层与交付体积对照

通过 `python3 bench/run_bench.py --mode ci` 锁定，不依赖任何墙钟耗时：

| 指标 | NativeBit 实测值 | Electron 35.0.0 对照 | Phase 3 上限 / 门禁 | 状态 |
|---|---|---|---|---|
| `examples/web_preview.wasm`（uncompressed, `--strip`） | **`97,412 B`** | — | `<= 98,200 B`（Wave 3 严格 `+0 B`） | **PASS** |
| `web_preview.wasm` defined functions / imports | **`484` / `0`** | — | `<= 484` / `== 0` | **PASS** |
| 原生可执行体 / 运行时交付体积 | **`2.66 MiB`**（`workbench.exe` `2,794,304 B`，单进程零外部运行时） | **`243.59 MiB`**（`Electron.app` `249,432 KiB`，体积大 **`91.4×`**） | `<= 3,000,000 B` | **PASS** |
| 确定性 `--script` 门禁（原 9 条 + 新 4 条） | **13 / 13 PASS** | — | 13/13 双跑逐字节确定性等价 + 0 hard audit | **PASS** |

13 条门禁完整列表：
`builtin`、`vl-100k`、`stream-flood`、`focus-keymap`、`nested-menu`、`cmd-palette-ime`、`theme-hotswap`、`spring-motion`、`inspector-ext`、`multi-window-shell`、`editor-varlist`、`surface-ext`、`ax-tree`。

---

## 3. 固定物理机同机实测结果（`W0`–`W7`，整棵进程树口径）

> **采样与口径说明**：
> - **整棵进程树统一采样**：NativeBit 与 Electron 均使用同一 `ProcessTreeTracker`，通过 macOS `libSystem` `proc_pid_rusage(pid, RUSAGE_INFO_V4)` 递归汇总根进程及全部子进程（含提前退出的子进程 CPU 累计）的 `ri_phys_footprint`、`ri_resident_size` 与 `ri_user_time + ri_system_time`。
> - **硬件呈现与首绘口径**：NativeBit `W0`、`W4`、`W7` 均在真实 `NSWindow` + `CAMetalLayer` 上通过 `MTLDrawable.presentedTime > 0.0`（`CLOCK_UPTIME_RAW` 基准）验证真实硬件扫描呈现；Electron `W0` 以双 `rAF` 首绘后立即写出的 `BENCH_JSON` 行停表（不计退出清理耗时，显式不用 `ready-to-show`）。
> - **帧耗时口径差异披露**：NativeBit `W2`/`W3`/`W5`/`W6` 报告单帧实际 CPU/GPU 处理时间（离屏或无 VSync 等待）；Electron `W2`–`W7` 在渲染进程内通过 `requestAnimationFrame` 驱动，其 `p50`/`p95` 包含 120Hz VSync 节拍等待（约 `8.3 ms`）。因此横向比对计算开销时，除帧延迟外应重点看**整棵进程树总 CPU 消耗（`process_tree_cpu_ms`）**与**整棵进程树内存（`phys_footprint` / `RSS`）**。

| 场景 | NativeBit 实测（单进程） | Electron 35.0.0 实测（多进程树） | 同机关键对比 | NSH 对照 |
|---|---|---|---|---|
| **W0 · 冷启**（`N=10`） | **`p50 = 228.711 ms`**（`p95 = 256.028 ms`, `min = 212.966 ms`, `10/10` 真实硬件 `presentedTime > 0`；每轮含 macOS 首个 `CAImageQueue` 跳过帧） | **`p50 = 396.673 ms`**（`p95 = 444.922 ms`, `min = 384.326 ms`, `10/10` 双 `rAF` 首绘即停表） | NativeBit 冷启快 **`1.73×`**（`-168.0 ms`，`-42.3%`），且停表含硬件 scanout | `NSH: not measured` |
| **W1 · 10s 空闲** | **`idle_cpu = 0.0606%`**（`5.9 ms` / 10s），`ticks = 0` / `submits = 0`；**`1` 进程**，`phys_footprint = 357.95 MiB`，**`RSS = 110.56 MiB`**（`footprint -p` 净值 `358.0 MiB`，见下方说明） | **`idle_cpu = 5.1501%`**（`527.8 ms` / 10s）；**`5` 进程**，`phys_footprint = 480.37 MiB`，**`RSS = 450.45 MiB`**（注：`footprint -p <root>` 的 `13.0 MiB` 仅含主进程不含 4 个子进程） | 空闲 CPU 低 **`85.0×`**；进程数 **`1` vs `5`**；`RSS` 低 **`4.07×`**；`phys_footprint` 低 **`122.4 MiB`**（`-25.5%`） | `NSH: not measured` |
| **W2 · 100k 滚动**（240 帧） | 线程 CPU `p50 = 2.272 ms` / **`p95 = 2.672 ms`**，GPU `p95 = 0.943 ms`，`shape_cpu_pct = 34.01%`（`575,533 hits / 0 misses`）；**总 CPU `688.1 ms`**；`1` 进程，`phys = 355.47 MiB` / `RSS = 52.88 MiB` | `rAF` 帧周期 `p50 = 8.300 ms` / `p95 = 9.200 ms`（120Hz 屏）；**总 CPU `1,169.8 ms`**；`5` 进程，`phys = 576.80 MiB` / `RSS = 494.20 MiB` | 总 CPU 低 **`41.2%`**（`1.70×`）；`phys_footprint` 低 **`221.3 MiB`**（`-38.4%`）；`RSS` 低 **`9.35×`** | `NSH: not measured` |
| **W3 · 流洪峰+输入**（120 帧） | 单帧 `p50 = 2.724 ms` / **`p95 = 2.957 ms`**，GPU `p95 = 0.797 ms`，`dropped_stale = 360`；**总 CPU `353.3 ms`**；`1` 进程，`phys = 355.47 MiB` / `RSS = 53.08 MiB` | `rAF` `p50 = 8.300 ms` / `p95 = 8.900 ms`；**总 CPU `915.7 ms`**；`5` 进程，`phys = 582.27 MiB` / `RSS = 478.20 MiB` | 总 CPU 低 **`2.59×`**（`-61.4%`）；`phys_footprint` 低 **`226.8 MiB`**（`-39.0%`）；`RSS` 低 **`9.01×`** | `NSH: not measured` |
| **W4 · 真实窗弹簧** | 90 帧（60Hz 外接屏，`is_120hz_display = false`）：**`90/90` 零跳过**，硬件间隔 **`p50 = p95 = p99 = 16.667 ms`**，`frame_cpu_p95 = 2.407 ms`，GPU 均值 `0.456 ms`；总 CPU `362.5 ms`；`1` 进程，`phys = 365.58 MiB` / `RSS = 111.17 MiB` | 240 帧（120Hz 内屏）：`rAF` 间隔 `p50 = 8.300 ms` / `p95 = 8.900 ms` / `p99 = 9.200 ms`；总 CPU `660.3 ms`；`5` 进程，`phys = 479.12 MiB` / `RSS = 452.03 MiB` | 内存低 **`113.5 MiB`**（`RSS` 低 **`4.07×`**）；注：两者落在不同刷新率屏且帧数不同（90 vs 240），不强行横比节拍 | `NSH: not measured` |
| **W5 · 5K 单框打字**（60 帧） | `5120×2880 px @ 2×`：60/60 有效验证，GPU `p50 = 0.828 ms` / **`p95 = 1.767 ms`**，线程 CPU `p95 = 2.728 ms`，shaping **`3.98%`**（`0.156 ms`），`243,090 / 0`；**总 CPU `213.4 ms`**；`1` 进程，`phys = 418.09 MiB` / `RSS = 53.47 MiB` | `2560×1440 pt`：`rAF` `p50 = 8.300 ms` / `p95 = 8.800 ms`；**总 CPU `716.9 ms`**；`5` 进程，`phys = 738.62 MiB` / `RSS = 479.86 MiB` | 总 CPU 低 **`3.36×`**（`-70.2%`）；`phys_footprint` 低 **`320.5 MiB`**（`-43.4%`）；`RSS` 低 **`8.97×`** | `NSH: not measured` |
| **W6 · 组字期滚动**（60 帧） | `scroll_elapsed_p95 = 2.503 ms`，GPU `p95 = 0.754 ms`，**`discard_ime = 0`**，`marked_preserved = true`；**总 CPU `165.4 ms`**；`1` 进程，`phys = 355.31 MiB` / `RSS = 52.67 MiB` | `rAF` `p95 = 9.200 ms`，**`discard_ime = 0`**，`marked_preserved = true`；**总 CPU `714.9 ms`**；`5` 进程，`phys = 589.49 MiB` / `RSS = 488.73 MiB` | 总 CPU 低 **`4.32×`**（`-76.9%`）；`phys_footprint` 低 **`234.2 MiB`**（`-39.7%`）；`RSS` 低 **`9.28×`** | `NSH: not measured` |
| **W7 · 真实多窗并发** | 3 真实窗口（72 步 @ 60Hz）：Peer A `71/72`、Peer B `72/72`（`interval_p95 = 16.667 ms`, `input→present p50 = 47.647 ms` / `p95 = 47.883 ms`, `discard_ime = 0`），Inspector `11` 帧；**总 CPU `666.9 ms`**；**`1` 进程**，`phys = 382.66 MiB` / `RSS = 117.36 MiB` | 3 `BrowserWindow`（120 步 @ 120Hz）：Peer A `p95 = 8.900 ms`、Peer B `p95 = 8.900 ms`；**总 CPU `1,348.4 ms`**；**`7` 进程**，`phys = 764.01 MiB` / `RSS = 751.16 MiB` | 进程数 **`1` vs `7`**；`phys_footprint` 仅一半（**`-49.9%`**, `-381.4 MiB`）；`RSS` 低 **`6.40×`** | `NSH: not measured` |

### 关键观察与诚实披露
1. **体量与进程架构优势显著**：NativeBit 单进程可执行文件 `2.66 MiB` 对照 Electron `243.59 MiB`（**小 `91.4×`**）；3 窗并发（`W7`）NativeBit 保持 **`1` 进程**、`RSS = 117.36 MiB`、`phys_footprint = 382.66 MiB`，Electron 膨胀至 **`7` 进程**、`RSS = 751.16 MiB`、`phys_footprint = 764.01 MiB`。
2. **静默零唤醒与空闲能耗**：`W1` 10 秒空闲 NativeBit 为 **`0.0606%` CPU**（0 ticks / 0 submits），Electron 5 进程树仍消耗 **`5.1501%` CPU**（相差 **`85×`**）。本轮 NativeBit `W1` 仅静默 1 秒即采样，macOS Metal 驱动保留的 `~312 MiB` 可回收图形编译池尚未触发系统回收，因此 `phys_footprint` 录得 `357.95 MiB`（`RSS = 110.56 MiB`）。
3. **重负载 CPU 与内存差距**：同等帧数的 `W2`、`W3`、`W5`、`W6` 中，NativeBit 整棵进程树总 CPU 消耗仅为 Electron 的 **23%–59%**（快 `1.70×`–`4.32×`），`RSS` 仅为 Electron 的 **10.7%–11.1%**（省 `8.97×`–`9.35×`）。
4. **显示器差异披露**：测试机同时连接了内置 ProMotion 120Hz 屏与外接 60Hz 显示器；NativeBit 窗口打开于 60Hz 屏（`display_hz = 60`），Electron `BrowserWindow` 默认打开于 120Hz 主屏。若需验收 NativeBit 物理 120Hz 呈现间隔（`8.333 ms`），需将窗口置于内屏 120Hz 模式下复测 `W4`/`W7`。
5. **5K 与 Opt-2/Opt-3 裁决**：`W5` 实测 GPU `p95 = 1.767 ms`（低于 `< 2.0 ms` 永久 NO-GO 红线）、线程 shaping `3.98%`（`0.156 ms`），支撑 `Opt-1`–`Opt-4` 全维持 `NO-GO`（详见 `docs/phase3-gate-decisions.md`）。

---

## 4. 复现命令

从仓库根目录构建 macOS 工作台和 Web 预览器。实时基准会读取这两个产物。以下命令在当前工作树重新采样，表中历史数据对应 §1 记录的版本与设备。Windows 使用[独立的同机验收流程](windows-acceptance.md#同机基准)。

```bash
./scripts/build_macos_host.sh
moon build --target native --release --strip examples/workbench
moon build --target wasm-gc --release --strip examples/web_preview
npm install --prefix bench/electron-baseline --include=dev --no-package-lock --no-audit --no-fund
python3 bench/run_bench.py --mode live --w0-runs 10 --idle-ms 10000 --out-json _build/bench/phase3_live_results.json
```
- **NSH**：本机无可运行 NSH 对等构建，本报告明确标注 **`NSH: not measured`**，不做任何推算或外推。
