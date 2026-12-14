# Phase 7 · 窗口后台任务、HTTP、主题、代码排版与开发工具

第一步从 Explorer 桌面入口提取了 [TaskSlot](../element/task_slot.mbt)。它在 UI 线程管理一个可替换的后台任务句柄，配合 [WindowSource](../element/window_source.mbt) 轮询。平台代码负责启动工作线程、读取结果和中断 I/O。它不会创建线程，也不改变现有帧协议。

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

应用在共享包的 `moon.pkg` 导入 `"z23cc/nativebit/http"`。使用 [Request::new](../http/request.mbt) 校验草稿，成功后才为请求分配编号。GET 不接受正文。POST 发送原始 JSON，缺少 Content-Type 时自动填充 `application/json`。手动调用 `@http.format_json` 可生成两空格缩进的文本并保留数字字面量。

```mbt
let request = @http.Request::new(
  Post,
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

在入口 `web/app.mjs` 使用 `import { connectHttp } from "./js/http_client.mjs"`。运行与打包脚本按这个固定路径复制[网络模块](../platform/web/http_client.mjs)，其他项目不增加站点文件。把 `startApp` 的 setup 上下文传给 `connectHttp(context)`，每帧调用返回对象的 `beforeStep()`，卸载时调用 `dispose()`。

Wasm 入口导出 `request_ticket()`（空闲时 0）、`request_url()`、`request_headers()`、`request_body()`，分别返回编号和校验后的字符串，正文为空表示 GET。导出 `receive(id, status, ms, text)` 将结果送入 `WebDriver::post_message`，成功入队返回 1 以请求唤醒。状态码 0 表示传输错误。Fetch 不附带浏览器凭据，拒绝重定向，跨域请求仍需服务端允许。

### 独立验证

RequestLab 在 SDK 外单独交付。它通过公开接口实现请求编辑、发送、取消和历史复用。历史只保留最近五条方法、去掉查询参数与片段的 URL 和 HTTP 状态码，不保存请求头、请求正文或响应内容。Windows 还没有 HTTP 传输适配器。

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

### 首次验证与固定

从解压后的 SDK 根目录执行。应用目录在 SDK 之外。已有格式 1 的应用跳过 `new`。先完成所需目标的构建和运行，再执行 `pin`。

```sh
python3 -B scripts/nativebit.py new "../MyApp" --template explorer
python3 -B scripts/nativebit.py doctor "../MyApp"
python3 -B scripts/nativebit.py doctor "../MyApp" --target web
python3 -B scripts/nativebit.py check "../MyApp"
python3 -B scripts/nativebit.py package "../MyApp" --target web --out-dir "../Trial"
python3 -B scripts/nativebit.py pin "../MyApp"
python3 -B scripts/nativebit.py check "../MyApp" --locked
python3 -B scripts/nativebit.py package "../MyApp" --target web --out-dir "../Release" --locked
```

- `doctor` 只读检查 `nativebit.json`、`moon.mod`、共享入口、SDK 及工具路径。不指定目标时检查共享测试所需的 MoonBit、Node.js 和 C 编译器。指定 `--target web|macos|windows` 时检查对应入口和该目标的构建工具。先检查应用入口，再检查当前宿主。共享检查通过的 RequestLab 仍缺少 `windows/moon.pkg`。工具在 PATH 中并不能保证工具版本、平台库和应用代码兼容。
- `pin` 是唯一写入或更新 `nativebit.lock` 的命令。它校验 SDK 并记录快照，不执行应用测试。`new` 保留 `nativebit.json` 格式 1，已有项目无须改依赖或添加记录即可继续开发。
- `doctor`、`check`、`probe`、`run`、[`dev`](dev-restart.md) 和 [`package`](package-app.md) 支持 `--locked`。严格模式在创建构建目录或运行编译器前拒绝缺失或不匹配的记录。保存重启会在每次重新构建前检查。普通模式允许试用另一份完整快照，提示摘要差异，保留原记录。打包始终要求新的输出目录。
- 验证提取目录时按该包自己的 `nativebit-sdk.json` 逐文件检查。文件被修改、缺失或增加源码时，重新解压原 ZIP 到空目录。快照标识是完整清单的规范 JSON（按键排序、紧凑分隔、保留 Unicode、UTF-8 编码）的 SHA-256，与路径、压缩方式和时间无关。它只能核对内容，不能认证发布者。没有清单的仓库源码可以日常开发，不能固定或用于严格复建。

### 比较旧版与升级

从新版工具目录运行 `python3 -B scripts/nativebit.py doctor ../MyApp --sdk ../OldSDK --locked`，可以只读比较指定目录，期间不会执行旧脚本。`--sdk` 只适用于 `doctor` 和 `pin`。构建命令使用脚本所在的 SDK。旧版脚本仍按原逻辑构建，无法执行 `--locked`。复建旧应用时先用新版 `doctor` 比较内容，再使用旧包自带的工具。

若出现快照差异，先按提示核对记录的摘要、实际摘要和 SDK 路径。复现旧版须换回随项目交付的 SDK。升级时使用新版 SDK 运行普通检查和目标验证，确认后再执行 `pin`。损坏的锁文件须从项目版本库还原。

### 合入前的 Web 预览检查

在源码仓库运行 `python3 -B scripts/nativebit.py release-check`。本地和 Ubuntu CI 共用 [同一脚本](../scripts/check_web_preview.py)，重新检查、测试并构建去除调试信息的 Wasm-GC release。门槛维持 98,200 字节、484 个已定义函数、零导入，另用 Node.js 验证帧包、按键、主题切换与滚动收敛。该命令写入仓库 `_build/`，与应用包的 `--locked` 复建分开。
