# P4.0c Web 探针裁决

Wave 0 选择了 Wasm-GC UTF-16 批量桥，完成 Chromium 字体与组字夹具验证。下文记录选型时的样本，包括仅计 Wasm 的体积和当时预览器的哈希。

**后续验证** · `94f6598` 的[桥接探针](https://github.com/z23cc/nativebit/actions/runs/48994700840/job/150697062038)、[Chrome 工作台](https://github.com/z23cc/nativebit/actions/runs/48994692913/job/150697030872)与 [WebKit 和 Chromium 回归](https://github.com/z23cc/nativebit/actions/runs/48994692913/job/150697030978)均通过。工作台按 Wasm、生产 JS 和入口 HTML 计量，共 528,944 B，gzip 后 188,264 B。零导入预览器单独计量。复测时用 [`release-check`](../phase7.md#合入前的-web-预览检查) 检查当前预览器，另按[工作台下载预算](../../README.mbt.md#web-size-budgets)统计完整站点。参见 [Web ABI](../../platform/web/WEB_ABI.md) 和 [Safari、中文 IME 与读屏验收](../phase4-spec.md#63-下一轮验证顺序)。

## P-WEB-1 批量桥

在 macOS 27.0.1 arm64 上，以 Moon 0.1.20261207 和 Node v24.22.2 跑真实 `workbench_app` 100,000 行定高 VirtualList。视口为 1,200 × 800 pt，每测量帧推进 2,000 pt。先用独立实例预热 100 帧，再测 1,000 个连续 Accepted 帧。三路 NBFP v1 全帧逐字节一致，包长最小 11,936 B，中位数、p95 和最大值均为 12,544 B。

| 路径 | Wasm B | gzip B | defined funcs | 二进制 imports / JS 宿主 imports | 每帧取包调用数，最小 / 中位 / p95 / 最大 | 取包 µs，中位 / p95 / 最大 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 基线 `wasm-gc` scalar u32 | 444,500 | 160,701 | 1,909 | 396 / 0 | 2,985 / 3,137 / 3,137 / 3,137 | 19.875 / 24.792 / 115.000 |
| 甲 `wasm-gc` UTF-16 批量 | 444,500 | 160,701 | 1,909 | 396 / 0 | 1 / 1 / 1 / 1 | 13.958 / 18.625 / 160.291 |
| 乙 `wasm` 线性内存视图 | 594,537 | 243,678 | 1,560 | 0 / 0 | 1 / 1 / 1 / 1 | 0.334 / 0.959 / 22.625 |

两条 GC 路径共用产物。计时包含甲案的 Wasm UTF-16 打包和 JS 解包，包含乙案的地址和长度解包及视图构造。包校验、布局、编码均在计时区间之外。滚动驱动每帧另有一次 JS → Wasm 调用。

- 甲案通过 `use-js-builtin-string` 启用工具链的 `fromCharCodeArray` 路径。Wasm 一次返回 JS 字符串，JS 按原始 UTF-16 code unit 写回 NBFP 字节。396 项二进制导入包括 390 个字符串常量和 6 个引擎内建函数，启用编译选项后无需 JS 导入对象。单测覆盖零字节、高位和孤立代理项。
- 乙案的 `export-memory-name = "memory"` 实际导出了线性内存。内联 `extern "wasm"` 取已持有的 `FixedArray[Byte]` 数据地址，以单个 i64 返回地址与长度。读取须在下一次可能替换包或增长内存的 Wasm 调用之前同步完成。测量期间观察到两次 `memory.grow` 使旧 buffer 脱离。直接视图还依赖当前 MoonBit Wasm 数组布局，JS 端必须只读。
- 两案都符合个位数调用门禁。乙案 p95 少 17.666 µs，冷下载多 150,037 B 原始或 82,977 B gzip。甲案保留这一下载优势，且返回的 JS 字符串可以跨帧持有。当时根据 444,500 B / 160,701 B 的 Wasm 样本建议将冷下载预算定为 **600,000 B 原始、225,000 B gzip**。后续[工作台脚本](../../scripts/build_web_workbench.py)已对整套部署资源执行这两个上限。

## P-WEB-2 字体、几何与组字

Headless Chrome 158.0.8127.109（CDP 1.3）通过 `WEB_PROBE_PASS`。编辑夹具用同步 Canvas2D `TextLayoutPort` 和真实 `step_window`，以 NBFP `DrawShape`、Accepted 命中和 AX 快照，以及 HostOutbound IME 坐标交叉验证。Chrome AX 树暴露了名为 `Probe editor` 的 `textbox`。

| 步骤 | Accepted generation / NBFP frame | font_epoch / shape_id | 编辑器宽度 pt | IME x pt |
| --- | ---: | ---: | ---: | ---: |
| 就绪系统 monospace 首帧 | 0 / 1 | 0 / 1 | 82.2461 | 88.2461 |
| Arial `loadingdone` 后首个 Accepted | 1 / 3 | 1 / 2 | 105.9414 | 111.9414 |
| CDP `ni` 进入 MarkedText | 2 / 4 | 1 / 3 | 124.6211 | 130.6211 |
| Times New Roman 就绪后，组字未结束 | 仍为 2 / 4 | 1 / 3 | 124.6211 | 130.6211 |
| `UnmarkText` | 3 / 5 | 1 / 3 | 124.6211 | 130.6211 |
| 下一次非重入 `step` | 4 / 6 | 2 / 4 | 124.9844 | 130.9844 |

首帧即发布真实浏览器字体测量的可编辑几何。Arial 的单次 epoch 更新走 Runtime 的 `NeedReshape` 分支，候选 2 经 `Retry` 后，查询仍读取 generation 0 和原 `shape_id` 的不可变度量。帧 3 同步更新几何、边界命中、DOM ARIA 与 IME bounds。组字期间维持原快照和同一个 IME session，`discard_ime = 0`。两个 `loadingdone` 各生效一次。提交回调内的递归 `step` 均被拒绝。

同一 Chrome 对两个输入路径执行 `Input.imeSetComposition("ni")` 后执行 `Input.insertText("ni")`。

| 路径 | 实测事件序 |
| --- | --- |
| EditContext | `compositionstart → textupdate → textformatupdate → textupdate → textformatupdate → compositionend` |
| 隐藏 textarea | `compositionstart → compositionupdate → beforeinput → input → compositionupdate → beforeinput → input → compositionend` |

textarea 的两对 `beforeinput/input` 均报告 `insertCompositionText` 和 `isComposing=true`。Chrome 为该路径产生的 `compositionend` 报告 `isTrusted=false`，其余采样均为 `true`。夹具没有分发合成 DOM 事件。此次提交文本和组字文本相同，EditContext 路径验证范围再映射到 `SetMarkedText/UnmarkText`，textarea 路径只取样。

该轮仅覆盖 Chrome 夹具。后续工作台回归已在 WebKit 与 Chromium 覆盖字体切换、模拟组字、触控滚动、多行输入和 NBEX 绘制。正式版 Safari、系统输入法候选窗与读屏操作仍需独立验收。

## 复跑与门禁

先选择测量对象。下列探针检查批量传输和字体行为。[工作台体积](../../README.mbt.md#web-size-budgets)包含生产 JS 和 HTML。[独立应用](../phase6.md#本地构建记录)按各自站点计量，Explorer 的两个导入模块也计入总量。要验证导入确实在 Worker 上运行，使用 [Explorer 回放](../../bench/web/README.md#explorer-replay)。

- `moon info && moon fmt` 通过。模块默认接口后端为 native，两个探针的接口从 `moon info --target wasm-gc experiments/web_probe experiments/web_probe/browser` 的生成结果保留。
- 分别执行 `moon check --deny-warn --target wasm-gc experiments/web_probe`、`moon check --deny-warn --target wasm experiments/web_probe` 及 `moon check --deny-warn --target wasm-gc experiments/web_probe/browser`。
- `moon test --target wasm-gc -p z23cc/nativebit_experiments/web_probe` 输出 `Total tests: 2, passed: 2, failed: 0.`。
- `python3 scripts/run_web_probe.py` 输出三路传输数据、Chrome 事件记录和 `WEB_PROBE_PASS`。可用 `CHROME_PATH` 指定 Chrome 可执行文件。
- `python3 scripts/check_core_semantic_purity.py` 输出 `CORE_SEMANTIC_PURITY_PASS`。
- Wave 0 当时的 `python3 bench/run_bench.py --mode ci --skip-native` 输出 `BENCH_CI_GATE_PASS`。重建的 `web_preview.wasm` 为 **97,412 B / 484 defined funcs / 0 imports**，SHA-256 `25fdd4eaaeeda245d571d43cd7fff54a2524982b33ba7c6e2cb07720bc901079`，与独立重建的 `186297b` 产物一致。
