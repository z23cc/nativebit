# Phase 7.6 · UI 检查和回放

在外部应用上用六条命令回答三个问题。当前渲染了什么，操作后的状态是否正确，同一环境的图像是否变化。开发者和自动化工具共用 CLI 与 JSON，应用无需提供调试服务器。

只想在 `moon test` 里按无障碍树按键、输入和断言，不比对截图时，用 [应用测试](testing.md) 的 `@testkit`，应用开在内存里，不需要浏览器。

## 从 Counter 开始

以下命令在 SDK 或源码仓库的父目录执行，假设目录名为 `SDK`。沿用[源码 SDK 的工具要求](sdk.md)。Web 检查另用 Node 24、npm 和 Playwright。新建独立依赖目录可以保持已锁定的 SDK 只读。首次安装需要下载依赖与浏览器。

```sh
mkdir tools
cp SDK/bench/web/package.json SDK/bench/web/package-lock.json tools/
npm ci --prefix tools --ignore-scripts --no-audit --no-fund
tools/node_modules/.bin/playwright install chromium webkit
export NODE_PATH="$PWD/tools/node_modules"
cli=SDK/scripts/nativebit.py
python3 -B "$cli" new Counter
python3 -B "$cli" snapshot Counter --out screen.png --size 1280x800 --scale 2
python3 -B "$cli" tree Counter --out tree.json
python3 -B "$cli" inspect Counter --actions --layout --damage --out frame.json
python3 -B "$cli" actions Counter
```

源码仓库也可直接在 `bench/web` 运行 `npm ci` 和 `npx playwright install chromium webkit`。使用解压的 SDK 时，在验证应用后运行 `python3 -B "$cli" pin Counter`，给后续六条命令加 `--locked`。SDK 校验先于构建和写入。项目、截图、输出目录和新基线均放在 SDK 外。输出只接受新路径。

将下列内容保存为 `Counter/tests/ui.json`，先建好 `tests` 目录。

```json
{
  "steps": [
    {"action":"click","target":"Add one. Clicks: 0"},
    {"action":"assert","target":{"role":"button","label":"Add one. Clicks: 1"}},
    {"action":"snapshot","name":"clicked"}
  ]
}
```

```sh
python3 -B "$cli" replay Counter --script Counter/tests/ui.json --out-dir run
python3 -B "$cli" test-ui Counter --record
python3 -B "$cli" test-ui Counter
```

先查看 `run/clicked.png` 和 `run/clicked.json`。确认正确后再录制。CI 应复用已审阅的基线。仓库的 CLI 自测会在临时项目中录制，并故意少点一次，确保错误图像会使测试失败。

## 发现和执行动作

`actions PROJECT` 输出 `{"actions":[...]}`，`inspect PROJECT --actions` 在原有结果顶层添加同一数组。未导出[动作目录](actions.md)的应用（如原版 Counter）返回空数组。语义节点内部的 actions 仍表示无障碍操作。

`inspect PROJECT --layout` 增加顶层 `layout` 字段。用 `passes` 看本次会话调用布局的次数，用 `computed` 和 `reused` 看实际计算和复用的节点数。记录从启动开始，包含脚本结束前的所有布局。旧 Web 入口未提供布局统计时该字段为 `null`。省略参数则不会增加字段。详见[布局计数范围](phase7.md#712-布局复用与工作量统计)。

`inspect PROJECT --damage` 在顶层增加 `damage`，可与 `--layout`、`--updates` 和 `--script` 一起使用，无需应用提供额外导出。省略参数时输出格式保持不变。

- `full`、`partial`、`unchanged` 分别统计整帧、局部和跳过像素复制的帧数，三者之和为 `paint.count`。
- `paintedPixels` 累加每次提交的矩形面积，`totalPixels` 累加各帧完整画布面积。用 `1 - paintedPixels / totalPixels` 计算节省的提交面积。
- `last.kind` 和 `last.reason` 记录最近一次决定。`last.rect` 为画布左上角起算的物理像素矩形 `{x,y,w,h}`，没有复制时为 `null`。详见[局部重绘范围](phase7.md#713-web-局部重绘)。

`inspect PROJECT --updates` 读取应用导出的[视图构建统计](phase7.md#711-局部更新与子树复用)，可以和 `--actions` 及 `--script` 一起使用。每次命令都会新建会话，统计从启动累计到最后一步。未导出统计时返回 `"updates":[]`，未传这个选项时沿用原有输出。计数不包含控件内容，但完整的 inspect 文件含语义树和绘制信息，请只使用测试数据。

两个命令均可加 `--script scene.json` 先执行交互再读取结果。脚本会实际执行动作，省略 snapshot 文件写入。用于请求的场景应提供固定响应。以下示例适用于单独交付的 RequestLab。

```sh
python3 -B "$cli" actions RequestLab --locked
python3 -B "$cli" inspect RequestLab --actions --updates --script RequestLab/tests/workspace.json --locked --out result.json
```

`invoke` 按字符串 ID 调用，未知、禁用、无调用导出或被应用拒绝都会失败。异步结果要用 `waitFor` 验证。已导出目录的应用在回放快照 JSON 顶层携带当时的动作数组。

## 输入、时间与输出

- 六条命令默认使用 Web，`--browser chromium|webkit`、`--size 1024x768`、`--scale 1`、`--theme light|dark`、`--at 64` 控制浏览器、逻辑视口、像素比、系统配色偏好与启动后推进的虚拟毫秒数。比例在 1–3 之间，物理边长至多 4096，时间为 0–10000 的整数。配色偏好只作用于响应系统设置的应用。RequestLab 通过点击 Dark mode 切换应用主题。
- `snapshot` 必须给出 `--out`，导出应用画布 PNG。另可在 macOS 运行 `python3 -B "$cli" snapshot Counter --target macos --size 640x480 --out native.png`。标准单窗入口用 CoreText、Metal 以 1 倍比例生成首个接受帧。无需浏览器，无窗口事件、后台任务或交互脚本。目标文件系统须支持硬链接。自定义应用在调用宿主之前的初始化仍会运行。
- `tree` 和 `inspect` 默认把 JSON 写到标准输出，可用 `--out` 写文件。树含 revision、focused 和节点数组。id 与 parent 来自 NBAX，适用于本次运行。节点给出 role、label、value、actions、disabled、focused、bounds 和适用的状态。bounds 相对画布，以逻辑点计。selection 为 UTF-16 起止偏移，末端不含在范围内。
- `inspect` 另含环境、布局警告与最后接受的 NBFP 绘制帧。paint.frame.quads 以物理像素记录尺寸、圆角、填充和边框等，颜色为打包的 RGBA8。commands 保留 tag 和原始 words。语义节点与绘制指令没有一对一关系，不能据此反推完整样式表。
- `replay` 需要 `--script`。`test-ui` 默认读项目的 `tests/ui.json`，要求至少一个 snapshot。两者接受 `--out-dir`，省略时在项目的 `_build` 下新建目录。每个快照保存 PNG 和同名语义 JSON。标准输出与 `report.json` 给出 ok、运行环境、步骤编号（从 1 开始）和结果。执行失败返回非零并尽可能保存 `failure.png` 和 `failure.json`。参数、脚本校验或构建失败可能发生在报告创建前。输出可能包含完整输入值，请使用测试数据。
- `test-ui` 默认读取 `tests/baselines/<平台>-<浏览器>-<宽>x<高>@<比例>-<配色>` 下的同名 PNG，或指定 `--baseline-dir`。`--record` 仅在步骤全部成功后创建新基线目录。缺图、尺寸不同、解码失败或任意 RGBA 像素不同均失败。同尺寸差异图 `*.diff.png` 用洋红色标出变化。固定操作系统、浏览器版本与字体后再比较，换环境时单独审阅和录制。布局警告仅检查启用控件相对视口的无效、越界、部分裁切，滚动内容可能触发警告，不推断祖先裁切或遮挡。

## 脚本约定

脚本对象有非空 steps 数组，可带 responses。target 用精确标签、当前节点 id 或对象 `{"role":"tab","label":"JSON"}`。同名对象必须消除歧义。下面每行给出一步的写法。

| 操作 | 示例 |
| --- | --- |
| 点击与替换 | `{"action":"click","target":"POST"}`，`{"action":"fill","target":"JSON body","value":"{}"}` |
| 插入与按键 | `{"action":"type","text":"中文"}`，`{"action":"key","key":"Enter"}` |
| 滚动与拖动 | `{"action":"scroll","target":"List","deltaY":320}`，`{"action":"drag","from":"Start","to":"End"}` |
| 断言 | `{"action":"assert","target":"JSON body","focused":true,"selection":[7,7]}` |
| 等待 | `{"action":"waitFor","text":"HTTP 200","timeoutMs":1500}`，`{"action":"wait","ms":32}` |
| 执行动作 | `{"action":"invoke","id":"tab.new"}` |
| 取样 | `{"action":"snapshot","name":"response"}` |

fill 可用 text 代替 value。fill 和 type 省略目标时操作已聚焦的编辑器。指针点击使用节点与可见画布交集的中心。assert 和 waitFor 可匹配 value、text、focused、selection、checked、selected、disabled、visible 和 inViewport。text 精确匹配标签或值，省略目标时搜索整棵树。仅指定目标时检查存在。visible 检查几何尺寸，inViewport 另检查视口相交。waitFor 默认 2000 ms，按最多 32 ms 推进，单次等待上限 10000 ms。快照名用字母或数字开头，允许中划线和下划线，最多 64 个字符，大小写不区分，禁止重复及 failure、report。

Web 运行器在全新浏览器上下文加载打包使用的站点文件，拦截 HTTP 请求，缺省中止站点外请求。可在脚本顶层提供固定 Fetch 响应，例如 `"responses":[{"method":"GET","url":"https://nativebit.test/api/status","status":200,"body":"{}"}]`。只接受虚拟站点的 /api/ 路径和 GET 或 POST，按方法及完整 URL 匹配。默认在浏览器微任务内返回。为单条响应添加 `"delayMs":350` 可推迟 350 毫秒，使用与 `wait` 相同的虚拟时钟，接受 0 到 60000 的整数。可据此构造后发先到的响应，等待期间取消 Fetch 会撤销计时。真实网络、系统输入法与读屏器需另行验证。请只构建和执行可信项目。

## 设计依据

- [NSH 的测试与追踪](https://github.com/longbridge/nsh/blob/5d7c37b268119ba23f282ad4245dc8bb477836a0/website/docs/testing-and-trace.md)启发统一工程入口。六条命令共用已有 SDK 校验、独立工作目录和应用构建，按平台声明支持范围。
- [Rune 的开发工具](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune/README.md#L362)启发截图、语义定位和脚本组合。工具直接读已提交的 NBAX，输入通过浏览器送入真实应用。自动化工具可以先读树再生成步骤。
- [GPUI 的视觉回归工作流](https://github.com/zed-industries/gpui/blob/b0c463b31c2548c3387f92b499a9b180a73968be/.github/workflows/visual.yml)启发同环境图像比对和可审阅的差异。NativeBit 在绘制提交处采集帧，macOS 复用现有离屏宿主。运行时、平台适配和脚本驱动各自独立，NBFP 与 NBAX 版本保持不变。

## 工作台 Inspector

在 macOS 源码仓库中运行 `moon run --target native apps/workbench`，按 Option+Command+I 打开独立检查窗口。再按一次关闭并释放采集记录。也可以运行 `moon run --target native apps/workbench_gates -- --script inspector-ext` 检查快照和窗口隔离。

1. 在工作台点击一个控件，进入 **Trace**。最新输入排在上方。选择一条记录即可暂停到事件分派时最近一次被宿主接受的帧。排队输入记录的是实际分派时的帧。目标存在时会打开 **Box & Props**。
2. 在 **Tree** 选择组件，或点击 **Box & Props** 中的缩略图查看布局、呈现和裁剪矩形（[示例截图](inspector-geometry.png)）。缩略图按快照几何选取节点。它不保存屏幕像素。
3. 用 **Previous** 和 **Next** 比较相邻帧，查看 **Perf & Audit** 中的节点数、活动弹簧和审计明细。带节点的检查项可以跳到对应组件。按 **Live** 恢复跟随。暂停只固定检查窗口中的快照，工作台继续运行。
4. 若事件对应的帧已淘汰，检查窗口会提示该帧不可用。重新触发操作即可。不要把其他帧中相同下标的节点当作原目标。

采集默认关闭。`SignalInspector::set_capture(true)` 后，`frames()` 按时间顺序列出最多 8 帧。合计超过 8192 个节点或 65536 个圆角裁剪浮点数时会提前淘汰旧帧，始终保留最新帧。`frame(id)` 返回独立副本，`issues(id)` 最多返回前 64 项，计数仍按完整报告显示。拒绝提交不会写入历史。关闭采集会清空缓存。

工作台用 `InputTrace` 保留最近 128 条输入。连续命中同一目标的滚轮事件或拖动移动合并为一条，记录首个事件的帧号。事件只含序号、类型、帧号、目标和可选的组件键，不含输入文本、按键码或剪贴板内容。事件数量仍可反映输入频率。快照本身可能含组件的文本预览。

## Signal 回放查询

使用 `@signal_replay.eval_agent_line(replay, cursor, line)`，为每个回放会话保留一个 `AgentCursor`。示例中的坐标以逻辑点表示。

```text
trace on
frame 1000 accepted
query inspector
query pick 130 10
frame 2000 accepted
ptr down x=130 y=10
query trace
trace clear
trace off
```

有效查询会先提交尚未结束的回放帧。重复查询空闲场景不会触发新提交。`query inspector` 返回帧号和统计，`query pick` 返回节点身份、键及呈现矩形，未命中时返回 `pick=none`。没有已接受帧或场景已变化时，这两个查询返回错误。`query trace` 按时间顺序输出最近 64 条事件。追踪控制命令不会提交帧。`clear` 清空记录并继续编号，`off` 释放该会话持有的追踪器。

## 桌面卡顿

在 macOS、Windows 或 Linux 的 UI 线程上调用 `z23cc/nativebit/platform/stall` 的
`@stall.watch(limit_ms=200, e => println(e.duration_ms))`。每进程只开一个，阈值至少 50 毫秒。
成功得到 `Ok(stop)`，退出时调用 `stop()`。默认不开线程。

一次事件处理超时，观察线程立即向标准错误写入 `NB_UI_STALL`，记录当时正在处理输入、应用回调、
布局、绘制还是提交。该轮结束时写入 `NB_UI_RESUMED`，并在 UI 线程回调，给出
`stage`、单调时钟上的恢复时刻 `resumed_ms` 和整轮耗时 `duration_ms`。
等待输入和原生菜单不计时。自行打开同步模态窗口时用 `@stall.modal(() => ...)` 包住调用。
观察线程约每 8 毫秒采样，采样间隔超过 40 毫秒会重新计时，以排除休眠和进程暂停。
