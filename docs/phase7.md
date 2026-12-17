# Phase 7 · 窗口后台任务、HTTP、主题、代码排版与开发工具

[文档索引](README.md) · [HTTP](#71-http) · [主题](#72-主题与控件) · [代码排版](#73-代码排版与-json) · [SDK 快照](#74-开发命令与-sdk-快照) · [组合控件](#78-组合控件) · [并发任务组](#79-并发任务组) · [模块订阅](#710-模块订阅与任务归属) · [视图复用](#711-局部更新与子树复用) · [布局复用](#712-布局复用与工作量统计) · [Web 重绘](#713-web-局部重绘) · [Metal 重绘](#714-macos-metal-局部重绘) · [D3D11 重绘](#715-windows-d3d11-局部重绘) · [macOS 多窗口](#716-macos-多窗口) · [Windows 多窗口](#717-windows-多窗口) · [验证记录](#74-本地验证记录)

**已集成到 7.21**。[UI 回放指南](ui-testing.md)提供截图、语义断言和图像比对示例。开发项目可以从源码仓库运行，交付项目可以固定到解压后的 SDK。四套模板支持 macOS、Windows x64 和 Web。独立应用 RequestLab 只提供 macOS 与 Web 入口。设备验证仍按[预览条件](phase5-spec.md#55-开发者预览准备)执行。

Phase 7 从 Explorer 桌面入口提取了 [TaskSlot](../task/task_slot.mbt)。它在 UI 线程管理一个可替换的后台任务句柄，配合 [WindowSource](../element/window_source.mbt) 轮询。平台代码负责启动工作线程、读取结果和中断 I/O。它不会创建线程，也不改变现有帧协议。

## 生命周期

每个独立的任务流创建一个 slot。窗口退出时用 `defer slot.clear()` 释放最后的句柄。任务编号由调用方分配，从 1 开始严格递增，同一个 slot 不得重用编号。

- `slot.start(id, open)` 先释放旧句柄，再调用一次 `open()`。同号轮询和旧号请求都不会重新启动。即使启动失败返回 `None`，也会消耗该编号，重试要换新编号。
- `slot.ticket()` 是最后一次尝试的编号，初始值为 0。它不代表任务仍在运行。只有 `slot.get(id)` 返回 `Some(handle)` 才能读取该句柄。
- 完成回调使用 `slot.clear(ticket=id)`。迟到的旧回调不会影响新任务。用户主动取消或窗口关闭时使用 `slot.clear()`。两者均可重复调用。
- `open` 和释放回调必须快速返回，不能重入 slot。释放前先将结果复制到应用拥有的内存。线程仍在退出时，原生适配器应保留它自己的引用。工作线程不得访问 MoonBit 堆。
- 若消息已经进入队列，应用更新函数仍须核对编号和取消状态。Web 的异步回调继续使用 `WebDriver::post_message` 和宿主唤醒。

## 接入与验证

[Explorer 适配器](../templates/explorer/desktop/desktop.mbt.in)的 `begin`、`poll` 和 `dispose` 给出完整接法。读取完成后，文件的分行和整批提交可能还在运行，因此 [窗口是否需要唤醒](../templates/explorer/desktop/session.mbt.in) 仍由应用判断。对照生成项目时同时更新这两个文件和 SDK。

```sh
moon test --target all element/task_slot_test.mbt
python3 -B scripts/nativebit.py new ../Explorer7 --template explorer
python3 -B scripts/nativebit.py check ../Explorer7
```

## 7.1 HTTP

应用在共享包的 `moon.pkg` 导入 `"z23cc/nativebit/http"`。使用 [Request::new](../http/request.mbt) 校验草稿，成功后才为请求分配编号。GET 和 DELETE 禁止非空正文。POST、PUT 和 PATCH 可发送空正文或原始 JSON，缺少 Content-Type 时自动填充 `application/json`。手动调用 `@http.format_json` 可生成两空格缩进的文本并保留数字字面量。

```mbt
let request = @http.Request::new(
  @http.Method::post(),
  "http://127.0.0.1:36491/status",
  headers="X-Test: nativebit",
  body="{\"message\":\"hello\"}",
)
```

地址须以 HTTP 或 HTTPS 开头，不接受 URL 内嵌凭据。请求头每行一个 `Name: value`，支持 LF 或 CRLF，输入最多 16 KiB。值为非空可打印 ASCII，名称不区分大小写，禁用重复字段以及 Host、Content-Length 等传输控制字段。JSON 不接受重复键。请求正文与响应内容各限 256 KiB，超时 15 秒。HTTP 4xx 和 5xx 仍交付状态码、毫秒耗时和 UTF-8 解码的正文，传输错误返回 `Err`。取消时服务端可能已经处理请求。

### macOS

在入口包导入 `"z23cc/nativebit/platform/macos/http_client"`，将 `-lcurl` 加入可执行文件链接参数。每个窗口用 `@http_client.Client::new()` 创建客户端，退出时 `defer client.dispose()`。在 WindowSource 的 poll 中调用 `client.poll(pending)`，active 回调返回 `client.active()`。

- `pending` 为 `Some((id, request))` 时开始或继续请求，`None` 取消当前任务。新编号会替换旧任务。
- 返回 `None` 表示本轮没有消息，返回 `Some((id, result))` 时将结果转成应用消息。同一编号只交付一次。底层使用系统 libcurl，不跟随重定向。

### Web

在入口 `web/app.mjs` 使用 `import { connectHttp } from "./js/http_client.mjs"`。运行与打包脚本按这个固定路径复制[网络模块](../platform/web/http_client.mjs)，其他项目不增加站点文件。把 `startApp` 的 setup 上下文传给 `connectHttp(context)`，每帧调用返回对象的 `beforeStep()`，卸载时调用 `dispose()`。接口和消息顺序见 [Web HTTP 约定](../platform/web/WEB_ABI.md#6-optional-http-transport)。

Wasm 入口导出 `request_ticket()`（空闲时 0）、`request_url()`、`request_headers()`、`request_body()` 和 `request_method()`，分别返回编号和校验后的字符串。方法字符串由 `request.verb.as_str()` 提供。导出 `receive(id, status, ms, text)` 将结果送入 `WebDriver::post_message`，成功入队返回 1 以请求唤醒。状态码 0 表示传输错误。Fetch 不附带浏览器凭据，拒绝重定向，跨域请求仍需服务端允许。

### 独立验证

[RequestLab](https://github.com/z23cc/RequestLab) 是独立于 SDK 模板的 HTTP 客户端示例。它通过公开接口实现请求编辑、发送、取消和历史复用。历史只保留最近五条方法、去掉查询参数与片段的 URL 和 HTTP 状态码，不保存请求头、请求正文或响应内容。Windows 还没有 HTTP 传输适配器。

```sh
moon test --target all http
python3 -B scripts/test_package_app.py
```

## 7.2 主题与控件

应用将外观偏好保存在自己的状态里。每次构建视图时，调用 [Theme::resolve](../base/appearance.mbt) 根据偏好生成主题值。已有的 `Theme::light()`、`Theme::dark()` 和 `Theme` 字段保持原样。

```mbt
let theme = @base.Theme::resolve(Dark, density=Compact, accent=Indigo)
let method_picker = @base.segmented_control(
  "Method",
  [@base.RadioOption::new(11UL, "GET", 1), @base.RadioOption::new(12UL, "POST", 2)],
  11UL, theme, 10UL,
)
let status = @base.status_badge("HTTP 200", Highlight, theme)
let row = @base.row([method_picker, status], gap=theme.space(Md))
```

- `Light` 和 `Dark` 分别提供浅色和深色方案。`Teal`（默认）和 `Indigo` 控制主色、焦点环、选区与输入法下划线。切换颜色不会修改布局尺寸。
- `Regular`（默认）和 `Compact` 决定字号、列表行高、圆角与内边距。`theme.space(Xs/Sm/Md/Lg/Xl)` 在常规模式依次为 4、8、12、16、24 点，紧凑模式依次为 3、6、9、12、18 点。按钮与选项仍保留至少 34 点的默认高度。
- [分段选择](../base/checkable.mbt)使用单选组语义。选中值是选项的稳定键。应用收到消息后更新选中键。Tab 进入，方向键、Home 和 End 移动并触发选择，跳过禁用项。
- `status_badge` 支持 `Neutral`、`Highlight`、`Negative` 三种样式，状态文字同时作为无障碍名称。`text_input_view` 传入 `show_label=false` 可隐藏可见标题，保留 `label` 对应的读屏名称。使用上述全部控件的宿主入口要启用 `nbax_v4=true`。
- 独立应用 RequestLab 在宽度达到 800 点时并排显示请求和响应。macOS 使用 CFPreferences，Web 使用 localStorage。外观单独保存，切换时保留编辑内容、进行中的请求和响应原文。

```sh
moon test --target all base/appearance_test.mbt
```

## 7.3 代码排版与 JSON

在 `@element.text`、`@element.text_input` 或 `@base.text_input_view` 传入 `code=[]` 可请求等宽排版。传入 [TextSpan](../engine/text_port.mbt) 数组还可以设置局部前景色。省略该参数沿用原有排版。下面的例子让 JSON 草稿在输入期间也有高亮。

```mbt
let t = @base.Theme::resolve(Light)
let draft = @base.TextInputModel::new(text="{\"items\":[1,true]}")
let doc = @base.CodeDocument::json(draft.edit.edit.text)
let input = @base.text_input_view(
  draft, event => event, t, 212UL,
  label="JSON body", multiline=true, code=doc.spans(t),
)
```

- `TextSpan.start` 和 `end` 是从零开始的 UTF-16 偏移，区间左闭右开。依次传入有序、不重叠的区间。越界、空、重叠或切断代理对的区间会被跳过，空隙使用原文字色。输入期间应使用包含组字的当前文本计算区间，提交时才取 `committed_text()`。
- [CodeDocument](../base/code.mbt) 保留与颜色无关的词元。使用 `CodeDocument::plain` 可处理普通文本。`doc.rows(80, query="items")` 返回匹配的显示行和非重叠命中数。查询区分大小写，同一原文行可以跨折行匹配。无查询时返回所有行，使用 `row.spans(t)` 获取局部颜色。宽度按近似显示单元计数，不能代替字形测量。行号从 1 开始，续行沿用原行号。
- [Request::prepare 与 format_json_detailed](../http/request.mbt) 返回结构化诊断。存在位置时 `JsonIssue.offset` 可直接用于编辑器，面向用户的行号和 Unicode 码点列号都从 1 开始。大小与深度限制没有位置。校验使用系统 JSON 解析器，词法高亮不能判定输入是否有效。原有 `Request::new` 与 `format_json` 保留字符串错误接口。
- macOS 用 CoreText 排版，通过 Metal 绘制每段颜色。Web 在 Canvas 上使用等宽字体，对双向混排行保留统一字色。两端共用光标、选区和组字的排版结果，NBFP 帧协议版本不变。请一起更新 Web 的 Wasm 和宿主脚本，并重建 macOS 静态库。未实现 `shape_code` 的宿主（包括 Windows）回退到普通文本。

```sh
moon test --target all base/code_document_test.mbt element/p73_code_text_test.mbt http/json_diagnostics_test.mbt
node platform/web/js/test_web_js_unit.mjs
bash scripts/build_macos_host.sh --run-tests
```

## 7.4 开发命令与 SDK 快照

同一个 `z23cc/nativebit@0.1.0` 可能对应多份源码包。例如 7.2 与 7.3 都满足 RequestLab 的模块版本约束，只有后者提供 7.3 应用所需的 `CodeDocument`。交付应用时，把验证过的 `nativebit.lock` 和应用源码一起保存，并保留对应的 SDK ZIP。

| 要执行的操作 | `python3 -B scripts/nativebit.py` 后的参数 | 检查范围 |
|---|---|---|
| 创建应用 | `new PROJECT --template explorer` | 新建外部目录。模板还可选 `counter`（默认）、`gallery` 和 `logviewer` |
| 定位环境问题 | `doctor PROJECT` 或 `doctor PROJECT --target web` | 检查文件与工具路径，不调用编译器 |
| 验证共享逻辑 | `check PROJECT` | 四后端检查和应用测试，Explorer 还运行本机桌面测试 |
| 验证原生启动 | `probe PROJECT` | 仅适用于实现探针的入口，例如 Counter 和 RequestLab。Windows Counter 可加 `--warp` |
| 日常开发 | `run PROJECT` 或 `dev PROJECT` | 默认本机桌面，加 `--target web` 则启动本地 Web 服务。`dev` 在保存后冷重启 |
| 构建交付物 | `package PROJECT --target web --out-dir DIR` | 指定 `macos`、`windows` 或 `web`，写入新目录 |
| 记录快照 | `pin PROJECT` | 按清单复核解压目录，写入项目锁文件 |
| 检查 Web 预览 | `release-check` | 在源码仓库执行，独立于应用验收 |

### 首次验证与固定

从解压后的 SDK 根目录执行。应用目录在 SDK 之外。已有格式 1 的应用跳过 `new`。先完成所需目标的构建和运行，再执行 `pin`。

```sh
python3 -B scripts/nativebit.py new "../MyApp" --template explorer
python3 -B scripts/nativebit.py doctor "../MyApp"
python3 -B scripts/nativebit.py doctor "../MyApp" --target web
python3 -B scripts/nativebit.py check "../MyApp"
python3 -B scripts/nativebit.py package "../MyApp" --target web --out-dir "../Trial"
# 打开本地地址验证应用，按 Ctrl+C 停止服务
python3 -m http.server 8000 --bind 127.0.0.1 --directory "../Trial"
python3 -B scripts/nativebit.py pin "../MyApp"
python3 -B scripts/nativebit.py check "../MyApp" --locked
python3 -B scripts/nativebit.py package "../MyApp" --target web --out-dir "../Release" --locked
```

- `doctor` 只读检查 `nativebit.json`、`moon.mod`、共享入口、SDK 及工具路径。不指定目标时检查共享测试所需的 MoonBit、Node.js 和 C 编译器。指定 `--target web|macos|windows` 时检查对应入口和该目标的构建工具。先检查应用入口，再检查当前宿主。共享检查通过的 RequestLab 仍缺少 `windows/moon.pkg`。工具在 PATH 中并不能保证工具版本、平台库和应用代码兼容。
- `pin` 是唯一写入或更新 `nativebit.lock` 的命令。它校验 SDK 并记录快照，不执行应用测试。`new` 保留 `nativebit.json` 格式 1，已有项目无须改依赖或添加记录即可继续开发。
- `doctor`、`check`、`probe`、`run`、[`dev`](dev-restart.md) 和 [`package`](package-app.md) 支持 `--locked`。严格模式在创建构建目录或运行编译器前拒绝缺失或不匹配的记录。保存重启会在每次重新构建前检查。普通模式允许试用另一份完整快照，提示摘要差异，保留原记录。打包始终要求新的输出目录。
- 验证提取目录时按该包自己的 `nativebit-sdk.json` 逐文件检查。文件被修改、缺失或增加源码时，重新解压原 ZIP 到空目录。快照标识是完整清单的规范 JSON（按键排序、紧凑分隔、保留 Unicode、UTF-8 编码）的 SHA-256，与路径、压缩方式和时间无关。它只能核对内容，不能认证发布者。没有清单的仓库源码可以日常开发，不能固定或用于严格复建。

### 校验依据

| 文件 | 归属 | 用途 |
|---|---|---|
| `moon.mod` | SDK 与项目各一份 | 项目显式导入 SDK 的模块名和精确版本 |
| `nativebit.json` | 项目 | 标明入口格式，现为 `{"format": 1}` |
| `nativebit-sdk.json` | 解压后的 SDK | 记录模块、版本、目标和逐文件 SHA-256，供[校验器](../scripts/sdk_snapshot.py)复核 |
| `nativebit.lock` | 项目 | 记录 `format`、`module`、`version` 和清单的 `sha256`，可随应用提交到版本库 |

ZIP 文件的摘要用于核对收到的压缩包。锁文件的摘要用于核对解压后的快照。重新压缩相同内容可以改变 ZIP 摘要。改动清单内的文档也会改变快照摘要。请将应用、构建输出和日志放在解压目录外。锁文件不包含应用源码、开发机路径或工具链版本，复现时请另记提交号和工具链。

### 比较旧版与升级

从新版工具目录运行 `python3 -B scripts/nativebit.py doctor ../MyApp --sdk ../OldSDK --locked`，可以只读比较指定目录，期间不会执行旧脚本。`--sdk` 只适用于 `doctor` 和 `pin`。构建命令使用脚本所在的 SDK。旧版脚本仍按原逻辑构建，无法执行 `--locked`。复建旧应用时先用新版 `doctor` 比较内容，再使用旧包自带的工具。

若出现快照差异，先按提示核对记录的摘要、实际摘要和 SDK 路径。复现旧版须换回随项目交付的 SDK。升级时使用新版 SDK 运行普通检查和目标验证，确认后再执行 `pin`。损坏的锁文件须从项目版本库还原。`pin` 会拒绝无法识别的记录。以下情况应分别处理。

| 提示 | 处理 |
|---|---|
| `source checkout` | 在解压包根目录运行需要快照的命令。源码仓库中的日常构建省略 `--locked` |
| `no nativebit.lock` | 先查项目是否漏交锁文件。新项目完成首次验证后才执行 `pin` |
| `modified`、`missing` 或 `unexpected SDK file` | 重新解压可信 ZIP 到空目录。仅更新锁文件不能修复损坏的 SDK |
| `missing windows/moon.pkg` | 检查应用支持的目标。RequestLab 只支持 macOS 和 Web |
| `output path already exists` | 选择父目录已存在的新路径，已有产物保持原样 |

### 合入前的 Web 预览检查

在源码仓库运行 `python3 -B scripts/nativebit.py release-check`。本地和 Ubuntu CI 共用 [同一脚本](../scripts/check_web_preview.py)，重新检查、测试并构建去除调试信息的 Wasm-GC release。门槛维持 98,200 字节、484 个已定义函数、零导入，另用 Node.js 验证帧包、按键、主题切换与滚动收敛。该命令写入仓库 `_build/`，与应用包的 `--locked` 复建分开。

## 7.4 本地验证记录

2026-12-13，macOS arm64，MoonBit `0.1.20261207`、Python `3.14.7`、Node.js `24.22.2`。以下数据对应 NativeBit `3df7303` 的源码 SDK。文档随包分发，后续打包时按实际清单重新核对摘要。Windows 实机和 Safari 的检查另见[设备手册](device-evidence.md)。

在含中文和空格的外部项目路径下，从只读 SDK 运行四套模板的 `check --locked` 并分别打包 macOS 和 Web。每个应用的共享测试数按单个后端计，Explorer 另有 24 项 macOS 桌面测试。macOS 列只统计 `.app` 内的可执行文件。Web 列为整个站点，gzip 按文件以级别 9 分别压缩再求和。

| 应用 | 每后端通过 | macOS 可执行文件 | Web 文件数 | Web 原始 | Web gzip |
|---|---:|---:|---:|---:|---:|
| Counter | 1 | 1,458,344 B | 9 | 492,830 B | 176,955 B |
| Gallery | 16 | 1,576,936 B | 9 | 535,894 B | 194,663 B |
| Logviewer | 6 | 1,518,904 B | 9 | 517,824 B | 187,397 B |
| Explorer | 49 | 1,682,312 B | 11 | 590,723 B | 214,115 B |
| RequestLab（独立项目） | 13 | 1,675,224 B | 10 | 618,306 B | 233,315 B |

- **共享包**。Debug 和 Release 各自在 Wasm、Wasm-GC 和 JS 通过 466 项。Native 各通过 449 项，运行器不支持另 17 项 panic 测试。命令见[共享包检查](../README.mbt.md#pure-moonbit-packages)。
- **快照与复建**。固定 7.3 修复版后，`doctor --locked` 能区分同为 `0.1.0` 的 7.2、7.3 首版与修复版。普通模式提示差异且保留锁文件。`dev --locked` 在锁文件删除后停止本次构建，恢复记录后重新启动。重复打包到原目录被拒绝，原有 Wasm 摘要不变。
- **独立应用**。RequestLab 通过 macOS 启动探针和 4 项本机网络测试。Node.js 从打包站点加载 Fetch 适配器，覆盖 GET、JSON POST、非成功状态、空响应、容量限制、超时、取消与释放。此项不覆盖浏览器界面或真实剪贴板。
- **Web 预算**。7.3 首次合入时预览器有 485 个已定义函数，超过 484 的上限。[修复提交的 CI](https://github.com/z23cc/nativebit/actions/runs/49211229873)通过。7.4 本地复测为 95,605 B、477 个已定义函数、零导入。另计的工作台及其下载上限见[体积表](../README.mbt.md#web-size-budgets)。

## 7.5 UI 检查和回放

[五条 CLI 命令](ui-testing.md)沿用 7.4 的项目检查和构建流程。Web 用打包时的 Wasm 和 JS 宿主，以浏览器虚拟时间驱动输入，读取已接受的 NBAX 状态和 NBFP 绘制帧。macOS 复用单窗运行时和 Metal 离屏目标，支持首帧截图。当前没有 Windows 原生截图或桌面脚本回放。

本地验收覆盖 Counter 点击、状态断言、输出保护、缺失基线与故意制造的像素差异。独立 RequestLab 在 Chromium 和 WebKit 回放 20 步，检查含 emoji 的长 JSON 错误定位、修正与格式化、深色外观和固定 POST 响应。每个浏览器分别录制三张基线，连续三次复验同环境像素差异为零。固定响应只验证应用流程，真实 HTTP 传输仍由独立网络测试覆盖。

## 7.6 动作目录与多标签应用

[动作与模块指南](actions.md)说明如何用一个 MVU 更新函数处理多个子模块。SDK 提供 `ActionCatalog` 和 `ModuleSet`。Web CLI 增加 `actions`、`inspect --actions` 和脚本步骤 `invoke`。这些接口保留原有帧协议，旧应用可继续使用原有 UI 命令。

独立应用 RequestLab 在 macOS 与 Web 共享四标签工作区、命令面板与快捷键。每份草稿保留自己的请求、响应和搜索状态。7.6 的窗口只有一个在途请求，[7.9](#79-并发任务组) 起每份草稿可独立发送。切换标签不会取消，关闭请求所属标签会取消客户端等待。草稿仅驻留内存。原生系统菜单、Windows 版 RequestLab 和多窗口运行时不在本阶段范围内。

## 7.7 控件行为与设计系统

[自定义控件外观](headless.md)介绍独立的 headless 包和基于 Theme 的控件样式。按钮、复选框、开关、单选组、分段选择和标签页保留原 base 接口，底层共用键盘和无障碍行为。headless 只依赖 element 与 engine，沿用现有帧协议。平台检查和源码 SDK 已包含此包。

在同一台 Mac 上，用 7.7 SDK 运行未改动的 RequestLab 7.6，借助 Chromium 和 WebKit 回放三个场景，16 张画布截图与各自的 7.6 基线逐像素一致。RequestLab 7.7 改用自定义工具栏和带请求方法的标签页，单独记录视觉基线。

## 7.8 组合控件

[搜索和选择](headless.md#搜索和选择)示例展示如何用 `ComboBoxModel` 管理查询、高亮和分页。Select、菜单、对话框、提示和状态通知共享无样式行为。新增的 [Popover](headless.md#弹层与菜单) 可锚定到任意带键控件。原有 base 接口和 NBAX 协议不变。

独立应用 RequestLab 在 **Jump to** 中按请求名称、方法或地址切换草稿。34 步回放覆盖过滤、键盘与指针选择、空结果、外部点击和焦点恢复。Chromium 和 WebKit 均已通过。另用新框架运行未修改的 RequestLab 7.7，同机回放原有三个场景，16 张画布截图均与各自的 7.7 基线逐像素一致。这些检查不覆盖系统输入法的真实候选窗和读屏器。

## 7.9 并发任务组

一个新任务替换旧任务时继续用 [TaskSlot](../task/task_slot.mbt)。几个任务需要同时进行时，在 UI 线程持有一个 [TaskGroup](../task/task_group.mbt)。以下例子用整数模拟平台句柄，时间来自同一单调时钟。

```mbt
test "task group" {
  let released : Array[Int] = []
  let tasks : @element.TaskGroup[Int, String] = @element.TaskGroup::new(
    2, handle => released.push(handle),
  )
  defer tasks.dispose()
  assert_true(tasks.start(1, () => 41, timeout=(5000UL, "timeout")))
  assert_true(tasks.start(2, () => 42))
  assert_true(tasks.post(1, Progress("10%")))
  assert_true(tasks.post(1, Progress("80%")))
  assert_true(tasks.post(2, Event("first chunk")))
  assert_eq(tasks.poll(100UL), Some((1, Progress("80%"))))
  assert_eq(tasks.poll(101UL), Some((2, Event("first chunk"))))
  assert_eq(tasks.poll(5000UL), Some((1, Complete("timeout"))))
  assert_true(tasks.cancel(2))
  assert_eq(released, [41, 42])
}
```

- **启动**。每组使用正整数递增编号。满员时 `start` 返回 false，不调用启动函数，也不占用编号。应用保留等待中的任务并按编号顺序重试。容量小于等于零时不接收任务。启动失败可用可空句柄表达，在读取时返回错误消息作为终态，释放时跳过空句柄。
- **持续事件**。每个任务最多暂存一条消息。`Progress` 可被任何后续消息替换。`Event` 和 `Complete` 占用槽位时继续投递会返回 false。需要区分原因时用 `post_status`。它与运行时的追加流复用 `StreamPostResult`，`Accepted` 表示已接收，`Backpressured` 表示普通事件尚未消费，稍后可重试。未知、已取消或已有终态的任务返回 `Dropped`，停止投递。不要用进度传递不可丢失的文本分片。
- **轮询**。`poll(now_ms, read=...)` 轮流访问任务，一次最多返回一条带编号的消息。只有没有暂存消息且未到期的任务才会调用可选的非阻塞读取函数。它可返回 `None`、持续事件、进度或终态。每个任务选用一种消息来源，避免持续推送遮住同一任务的读取回调。
- **超时**。`timeout` 为绝对毫秒截止时间和终态消息。到期由轮询观察，已入队的终态优先，已接收的普通事件先交付、下一轮再给出超时，进度可以丢弃。取消会直接丢弃待处理消息。交付终态前、取消时或销毁组时释放句柄，每个句柄只释放一次。`dispose` 后不能重新启动。
- **宿主**。任务组不创建线程或定时器。平台工作线程只操作平台资源，回调不能阻塞或重入任务组。桌面用 `WindowSource` 在处理输入后轮询，按 `active()` 决定是否需要定时唤醒。Web 回到 UI 线程后再投递，按需唤醒宿主。应用更新时还须核对编号，拒绝离开任务组后才失效的消息。

### 并发 HTTP

RequestLab 的[工作区](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt)每个标签允许一个在途请求。窗口统一分配编号，每次提供按编号升序排列的完整在途集合，包含等待空位的请求。删掉编号只取消对应任务，切换标签不会取消。请求完成后用原编号查找仍在等待的草稿，关闭或重新发送后不会接收原来的回复。

macOS 创建 `@http_client.ClientGroup::new(4)`，用 `client.poll(requests)` 处理 `Array[(Int, @http.Request)]`。返回值、唤醒与清理方式同 [单请求客户端](#macos)。Web 使用 [connectHttpGroup](../platform/web/WEB_ABI.md#concurrent-requests)，通过 `request_count()` 和五个按索引读取的函数提供同一快照。每个请求沿用 15 秒传输超时和 256 KiB 响应上限，等待空位的时间不计入传输超时。取消不会撤回服务端已处理的操作。

[共享测试](../element/task_group_test.mbt)覆盖轮询、截止时间、容量与资源释放。`node --test scripts/test_http_group.mjs` 验证 Fetch 乱序、补位、取消与旧接口。独立应用的 [`tests/concurrent.json`](https://github.com/z23cc/RequestLab/blob/main/tests/concurrent.json) 使用 [延迟响应](ui-testing.md) 在两个浏览器复现并发和独立取消。

## 7.10 模块订阅与任务归属

[ModuleSet](../element/modules.mbt) 根据子状态维护主题和回执索引。下面的例子让第一个标签在后台接收消息，关闭它后，宿主同步一次就可以释放资源。

```mbt
test "closing an inactive module releases its handle" {
  let tabs = @element.ModuleSet::subscribed(1UL, ticket => {
    [@element.Topic("window"), @element.Ticket("load", ticket)]
  }).open(2UL)
  let released : Array[Int] = []
  let tasks : @element.ModuleTasks[Int, String] = @element.ModuleTasks::new(
    "load", 2, handle => released.push(handle),
  )
  defer tasks.dispose()
  assert_true(tasks.start(tabs, 1, () => 41))
  assert_true(tasks.post_status(tabs, 1, Event("data")) is Accepted)
  guard tasks.poll(tabs, 0UL) is Some((owner, 1, Event("data"))) else {
    fail("expected a background update")
  }
  assert_eq(tabs.resolve(owner), Some(1UL))
  let next = tabs.close(owner.id)
  tasks.sync(next)
  assert_eq(next.resolve(owner), None)
  assert_eq(released, [41])
}
```

[ModuleTasks](../element/module_tasks.mbt) 复用 7.9 任务组的容量、超时、公平轮询和背压规则。模块状态更新是纯操作，释放宿主资源发生在同步时。订阅变化或打开、关闭模块会重建路由索引，普通编辑只重新计算被替换模块的订阅。此阶段没有改变视图重建和绘制策略。详见[订阅约定](actions.md#模块订阅与生命周期)。

## 7.11 局部更新与子树复用

把构建代价较高、依赖明确的区域拆成独立函数。每个窗口为每个区域保留一个 [ViewMemo](../element/view_memo.mbt)，放在创建 App 时捕获的闭包里。每次调用 `render` 都提供不可变的输入快照。输入相等时跳过构建函数，返回一个可以单独修改的根节点，子节点保持封存。每个实例只保存最近一份输入和声明树。

```mbt
test "only rebuild the title when it changes" {
  let title : @element.ViewMemo[String, Unit] = @element.ViewMemo::new(
    value => @element.text(value),
  )
  ignore(title.render("Inbox").w_pt(180.0))
  ignore(title.render("Inbox").w_pt(240.0))
  ignore(title.render("Archive"))
  let stats = title.stats()
  assert_eq((stats.builds, stats.reuses), (2UL, 1UL))
  assert_eq(stats.last, Some(@element.InputsChanged))
  title.clear()
  assert_eq(title.stats().last, None)
}
```

- `ViewMemo::new` 使用输入类型的 `Eq`。用 `ViewMemo::by(build, same)` 自定义比较时，判等必须保证显示、事件目标和无障碍语义都相同。不要就地修改缓存输入。依赖项由应用显式提供，包含构建时读取的主题、选区、焦点请求和禁用状态等。
- 视图向模块发送消息时，可把 `ModuleSet::active_ref()` 放入输入。不同窗口里编号相同的模块具有不同身份。在返回的根节点上绑定当前帧的快捷键和尺寸。调用 `clear()` 释放上次输入和子树，保留累计次数。
- [RequestLab](https://github.com/z23cc/RequestLab) 将请求编辑区与响应区分别缓存。只改 URL 时，两张卡片都可复用。后台响应改变历史记录时，打开的历史面板需要重建。切换标签时，两张卡片都要更新消息目标。
- `stats()` 记录构建数、复用数和最近一次决定。Web 应用可用 `view_updates_json` 将具名统计通过 [Web 导出](../platform/web/WEB_ABI.md#8-optional-view-counters) 交给 [inspect --updates](ui-testing.md)。计数发生在构建视图时。运行时仍对整个声明树执行协调，按原有流程处理布局、绘制和无障碍快照，计数不能直接换算为帧率。

## 7.12 布局复用与工作量统计

7.11 的 `ViewMemo` 节省应用构建视图的工作。7.12 在 [Scene 布局](../engine/layout.mbt) 中自动复用已经排好的容器，无需修改应用。即使按钮换了颜色或快捷键，布局仍可能复用。反过来，即使声明树相同，窗口变窄也可能需要重新换行。

- 引擎比较容器实际宽高和父级提供的百分比基准。子节点坐标相对父容器，整组平移时只需更新容器原点。布局属性、文本、子节点顺序和字体代次变化会沿用测量缓存的失效规则。重新测量可能替换文本形状，因此也会清除该容器的摆放记录。
- 每个槽位最多保留最近一次容器摆放的两个百分比基准和子树节点数。显式写入矩形时会让该节点和祖先重新布局。浮层的定位和必要的第二次约束计算仍然执行。
- `Scene::layout_work()` 返回累计的两个 `UInt64`，依次为实际计算位置的节点数和复用位置的节点数。命中时统计整棵子树一次。叠层的固定外框不参与 Flex 计算，浮层被多次摆放会分别计数。用两次读数的差值分析一段交互。测量缓存命中、布局调用次数以及帧提交次数各自独立。
- Web 可运行 `python3 -B scripts/nativebit.py inspect Counter --layout --out frame.json`。传入 `--script` 后会先执行回放。通过 `--updates` 可以同时观察应用层的构建次数。详见[回放指南](ui-testing.md)和[原生基准](../README.mbt.md#engine-cpu-cost)。

布局复用只减少位置计算，仍需协调声明树、更新交互与无障碍信息，并按宿主协议绘制。节点数不能直接换算成帧率。

## 7.13 Web 局部重绘

例如光标移动时，[Canvas2D 宿主](../platform/web/js/nb_canvas_renderer.mjs)会把旧光标和新光标所在区域合并，重新绘制与该矩形相交的背景、文字和前景。这样既能擦掉原位置的光标，也能保留其下方的内容。应用继续提交完整 NBFP v1 和 NBEX v1 数据，macOS 和 Windows 默认按整帧绘制。

- 宿主先校验完整帧、文字形状和图标资源，再比较本帧与上一份已接受的绘制记录。比较覆盖绘制顺序、裁剪栈、文本行范围、颜色、透明度与图标。绘制项数量变化时，跳过相同的前缀和后缀，合并其余新旧边界。矩形向外取整并留出 1 个物理像素，最后限制在画布内。
- 局部更新按原顺序在离屏画布重建矩形内的内容，只向显示画布复制这个矩形。没有可见变化时跳过像素复制，仍正常接收帧、更新无障碍信息并释放旧资源。拒绝的帧不计入统计。
- 首帧、画布尺寸或缩放变化、清屏色或字体代次变化、上下文恢复后，以及更新面积超过画布 60% 时整帧绘制。带可见阴影、外部画布、超出图集尺寸的文字或指令与四边形合计超过 16,384 项的帧不保留复用记录，下一帧也会完整绘制。一个挂载中的画布应由宿主独占。

在 RequestLab 的 1024 × 768 测试视口，执行 `tests/edits.json` 连续替换 URL 20 次。Chromium 和 WebKit 各接受 42 帧，包含 1 次整帧和 41 次局部更新。若每帧整幅复制，共 33,030,144 像素。实测两端分别提交 936,778 和 937,408 像素。[重绘统计](ui-testing.md)衡量复制到显示画布的矩形面积。部分相交的曲线和文字仍会在离屏画布完整绘制，耗时需另行测量。

## 7.14 macOS Metal 局部重绘

在启动进程前设置 `NATIVEBIT_METAL_DAMAGE=1`，即可为 macOS 窗口和离屏目标启用局部重绘。每个目标独立记录绘制状态。关闭进程后，去掉环境变量再启动即可恢复默认设置。Windows 和移动端探针没有启用该路径。应用仍提交完整的 NBFP v1 和 NBEX v1。

### 保留像素的条件

[Metal 宿主](../platform/apple/native/nb_apple_metal.m)只有在上一帧 GPU 命令成功完成后才复用像素。它比较指令、四边形和扩展数据，忽略帧号。文本的范围来自实际字形实例。局部更新合并新旧边界，按物理像素设置裁剪矩形，先用清屏色覆盖旧像素，再按原顺序绘制。裁剪栈始终与更新区域求交。内容相同可跳过绘制。预检拒绝的帧不会替换基线。

显示纹理可能随每次呈现而变化。启用后宿主使用可复制的窗口纹理，并按需分配一张同尺寸私有纹理，5120 × 2880 的 BGRA8 数据约占 56.25 MiB。使用私有纹理的帧始终整张复制到目标，包括没有变化的帧。未消除的成本还包括数据包校验、字形准备、资源上传和命令提交。

窗口尺寸、缩放、清屏色、字体代次、裁剪或指令结构变化，前帧尚未完成，或更新面积超过 60% 时，宿主直接整帧绘制。阴影、外部画布、没有清屏标记、指令和四边形合计超过 16,384 项、私有纹理或清屏管线不可用时也走原路径。失去基线后要先完整绘制才能复用。

释放目标时，标准错误的 `NB_METAL_DAMAGE` 行按已提交帧累计 `full`、`partial` 和 `unchanged`。用 `paintedPixels / totalPixels` 衡量场景绘制的矩形面积比例，整张纹理复制另计。Web 的 `inspect --damage` 衡量的是写入显示画布的面积，二者口径不同。

### 同机对照

以下命令在源码仓库根目录执行。单独指定新的构建目录，确保链接新编译的静态库。

```sh
bash scripts/build_macos_host.sh --run-tests
clang -fobjc-arc -Wall -Wextra -Werror -O2 -I. bench/metal_damage.m \
  platform/apple/native/tests/nb_apple_test_stubs.m _build/macos/libnb_apple_shared_macos.a \
  -framework Foundation -framework Metal -framework QuartzCore -framework CoreText \
  -framework CoreGraphics -framework ImageIO -o _build/macos/metal_damage
out=$(mktemp -d)
moon build --target-dir "$out" --target native --release --strip examples/workbench
for mode in 0 1; do
  NATIVEBIT_METAL_DAMAGE=$mode _build/macos/metal_damage
  for workload in W5 W3 W6 W2; do
    NATIVEBIT_METAL_DAMAGE=$mode "$out/native/release/build/examples/workbench/workbench.exe" --bench-live "$workload"
  done
done
```

在 M5 Max 上用 `1454ec5` 交替切换先后顺序跑五轮，取每轮对应分位数的中位数。单位为毫秒。4K 网格基准含 2,100 个方块和一个光标，预热 20 帧后同步测量 100 帧。工作台使用离屏目标，结果不包含屏幕刷新等待。

| 场景 | 指标 | 默认 | 开启 |
|---|---|---:|---:|
| 5K 输入 W5 | GPU p50 | 0.639 | 0.152 |
| 5K 输入 W5 | 帧 CPU p50 | 2.150 | 2.166 |
| 流式更新中输入 W3 | GPU p95 | 0.684 | 0.345 |
| 组字期间滚动 W6 | GPU p95 | 0.680 | 0.679 |
| 10 万行虚拟列表滚动 W2 | GPU p50 | 0.164 | 0.192 |
| 4K 光标移动 | GPU p50 | 0.116 | 0.054 |
| 4K 光标移动 | 提交线程 CPU p50 | 0.012 | 0.034 |
| 4K 内容不变 | GPU p50 | 0.116 | 0.044 |
| 4K 整网格滚动 | GPU p50 | 0.117 | 0.117 |

小区域编辑降低了 GPU 耗时，同时增加了比较开销。滚动占主导的窗口建议继续使用默认路径。另一次临时构建在每次等待完成后回读全部 RGBA，W2、W3、W5、W6 分别对照了 260、122、77、63 帧，包含预热帧，两种模式逐帧摘要一致。回读未参与计时。

## 7.15 Windows D3D11 局部重绘

启动 Windows x64 工作台或模板前设置 `NATIVEBIT_D3D11_DAMAGE=1`。默认仍整帧绘制。应用继续提交完整的 NBFP v1 和可选的 NBEX v1，无须提供脏矩形。RequestLab 目前只提供 Web 和 macOS 入口。

[范围计算](../platform/windows/native/nb_win_damage.h)在资源预检通过后比较同一目标的两份绘制数据。帧号可以变化。移动或换色时合并新旧四边形和 DirectWrite 字形的实际像素边界，向外留两个物理像素，再与视口相交。内容相同可以跳过绘制。局部更新用 [ClearView](https://learn.microsoft.com/en-us/windows/win32/api/d3d11_1/nf-d3d11_1-id3d11devicecontext1-clearview) 替换区域内的清屏色，在原有裁剪范围内按原顺序重画相交批次。透明内容也需要先清除原像素。

- 离屏目标直接保留纹理。窗口使用独立纹理保留图像，同一即时上下文按提交顺序处理绘制和复制。使用保留纹理时，即使图像没有变化，也要完整复制到本次交换链缓冲区。
- 首帧、尺寸、比例、清屏色、字体或图标代次、裁剪、指令结构或扩展条目变化，以及更新面积超过视口 60% 时整帧绘制。连续大范围变化时直接画到窗口目标。恢复小范围绘制前先完整填充保留纹理。
- 设备不提供局部清除能力、保留纹理分配失败、未指定清屏、有可见阴影或外部画布、指令和四边形共超过 16,384 项时走完整绘制路径。预检拒绝不会替换上一帧。呈现失败后放弃复用，设备恢复后重新建基线。

[Windows 验收步骤](windows-acceptance.md#局部重绘对照)区分范围测试、WARP 离屏像素和实体机呈现。Windows 和 macOS 的 `paintedPixels` 统计场景重画的矩形面积，不含整张纹理复制。Web 的 `inspect --damage` 统计复制到显示画布的面积。跨平台比较耗时需要分别实测。

## 7.16 macOS 多窗口

在 macOS 上从源码根目录启动[双计数器](../examples/peers_app/app.mbt)。

```sh
bash scripts/build_macos_host.sh
moon run --target native examples/peers
```

把较小的 B 窗口拖到一边。在 A 点 **Send +1 to B**，只有 B 的数字增加。关闭 B，回到 A 再按一次，新的 B 从 1 开始。关闭最后一个窗口或按 ⌘Q 退出。

[run_windows](../platform/macos/windows.mbt) 在主线程用一个 AppContext 驱动多个同类型的 App 实例。每个窗口有自己的状态、焦点、输入法会话、无障碍同步、渲染资源与刷新时钟。应用通过两个回调协调它们。

- 在 `start` 中调用 `manager.open(init, title~, width~, height~)`，保存它返回的窗口 ID。每个窗口都能传入自己的 `source` 和 `on_close`。窗口 ID 只在本次运行内有效。
- 在 `on_turn` 中用 `ids()` 枚举存活窗口，`state(id)` 读取状态，`post(id, msg)` 同步更新目标并请求绘制。本轮输入先于后台结果处理。空闲时事件循环可以无限等待，定期工作请用 [WindowSource](../element/window_source.mbt)。
- `close(id)` 立即撤销地址，该 ID 的后续消息返回 `false`。离开回调后，宿主释放资源并将最终状态交给 `on_close`，可在这里清理该窗口的后台任务。原生关闭最后一个窗口后不会再调用 `on_turn`。启动或运行出错也会清理已打开的窗口。
- 只有 `start` 和 `on_turn` 可开窗、关窗或投递。不要从更新函数、后台线程或关闭回调重入管理器。应用可以在两个窗口使用相同的局部控件键。

[WindowGroup](../element/window_group.mbt) 是可移植的分发层。宿主按严格递增的非零 ID 注册窗口，按原顺序投递输入与 AX 动作，每批只确认一次屏障。默认情况下，首个非零退出令牌停止整个窗口组。应用也可通过 [9.2 的关闭回调](phase9.md) 暂缓退出。原生拖动调整大小时只分发和绘制，待退出跟踪后再调用 `flush()` 销毁已关闭的窗口。宿主退出时调用 `dispose()`。

此入口面向普通同级窗口。命令绑定、文件收件箱和初始截图继续使用单窗入口。系统菜单、面板和对话框需要[工作台](../examples/workbench/)使用的底层宿主接口。Windows x64 从 7.17 开始支持同级窗口，RequestLab 的标签仍在同一个窗口内。

以下检查会实际打开并自动关闭窗口，需要有图形会话的 macOS。第一条检查双向投递和重开，第二条还覆盖后台源、回调边界和启动异常。

```sh
moon run --target native examples/peers -- --smoke
NATIVEBIT_TEST_PEERS=1 moon test --target native examples/peers/p716_windows_wbtest.mbt
```

## 7.17 Windows 多窗口

在 Windows x64 的 Visual Studio 开发者 PowerShell 中运行[双窗口示例](../examples/peers_win/main.mbt)。带 `--smoke` 的命令用 WARP 自动验证发送、关闭、重开与过期 ID，最后一条启动交互版。

```powershell
python scripts/build_windows_host.py --build-only
$env:MOON_CC = "cl"
moon run --target native --release examples/peers_win -- --smoke
moon run --target native --release examples/peers_win
```

Windows 与 macOS 使用同一个 [WindowManager](../platform/desktop/windows.mbt) 和[计数器应用](../examples/peers_app/app.mbt)。导入 `z23cc/nativebit/platform/windows` 后使用与 7.16 相同的 `run_windows`、`open`、`post` 和 `close`。Windows 还可传入 `warp=true` 选择软件绘制。

同一线程上的每个 Win32 窗口都有独立的交换链、DPI、TSF 和 UIA 状态。事件按 ID 分发，销毁窗口时清理它的待处理输入与焦点屏障。宿主共享一个消息队列，等待时间取各窗口帧、无障碍同步与后台源的最早期限。顺序呈现可能受到其他窗口的垂直同步影响。原有工作台和四套模板仍用单窗入口。硬件多屏、真实输入法和 Narrator 需要按[设备验收步骤](windows-acceptance.md)另行验证。

### 构造器写法迁移

Windows 宿主的绑定已移到不依赖 `element` 的 `platform/windows/core`，Signal 宿主 `platform/windows/signal` 只依赖它。`platform/windows` 用 `pub using` 再导出这些类型，类型名和方法不变。MoonBit 的 `pub using` 不再导出构造器的包限定名，因此以下 13 个名字不能再写成 `@win.X`，要改为 `@win.Type::X`。在类型已知的位置也可以省略限定，例如 `role: Peer`。

| 类型 | 构造器 |
|---|---|
| `WindowRole` | `Peer`、`AuxiliaryNonactivating` |
| `DomainPolicy` | `MainShared`、`NewIsolated` |
| `SurfaceStorageMode` | `Shared`、`Private` |
| `HostError` | `AppInitFailed`、`TargetInitFailed`、`WindowInitFailed`、`EventPollFailed`、`CommandPending`、`SavePngFailed`、`DialogBeginFailed` |

例如 `@win.Peer` 改为 `@win.WindowRole::Peer`，`@win.WindowInitFailed => ...` 改为 `@win.HostError::WindowInitFailed => ...`。`@win.WindowRole` 与 `@core.WindowRole` 是同一个类型，值和错误可以在两个包之间直接传递。[编译检查](../platform/windows/api_check/api_check.mbt)覆盖全部写法。

## 7.18 Dock and SplitView

拖动标签、调整分栏并保留面板身份。参见[接口和验证步骤](dock.md)。

## 7.19 Workspace snapshots

保存并恢复工作区布局。参见[接口和验证步骤](workspace.md)。

## 7.20 File tree and directory watches

异步列出目录并监听文件变化。参见[接口和验证步骤](files.md)。

## 7.21 Bounded streams

分批消费数据并从上次进度恢复。参见[接口和验证步骤](streams.md)。
