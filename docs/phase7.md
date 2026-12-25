# Phase 7 · 窗口后台任务、HTTP、主题、代码排版与开发工具

> 历史说明：文中的 Elm 示例对应旧版 SDK。当前项目请参阅[升级到 Signal](README.md#升级到-signal)和[控件接口](../packages/nativebit/widgets/pkg.generated.mbti)。

[文档索引](README.md) · [HTTP](#71-http) · [主题](#72-主题与控件) · [代码排版](#73-代码排版与-json) · [SDK 快照](#74-开发命令与-sdk-快照) · [组合控件](#78-组合控件) · [并发任务组](#79-并发任务组) · [模块订阅](#710-模块订阅与任务归属) · [视图复用](#711-局部更新与子树复用) · [布局复用](#712-布局复用与工作量统计) · [Web 重绘](#713-web-局部重绘) · [Metal 重绘](#714-macos-metal-局部重绘) · [D3D11 重绘](#715-windows-d3d11-局部重绘) · [macOS 多窗口](#716-macos-多窗口) · [Windows 多窗口](#717-windows-多窗口) · [验证记录](#74-本地验证记录)

**已集成到 7.21**。[UI 回放指南](ui-testing.md)提供截图、语义断言和图像比对示例。开发项目可以从源码仓库运行，交付项目可以固定到解压后的 SDK。四套模板支持 macOS、Windows x64 和 Web。独立应用 RequestLab 只提供 macOS 与 Web 入口。设备验证仍按[预览条件](phase5-spec.md#55-开发者预览准备)执行。

Phase 7 从 Explorer 桌面入口提取了 [TaskSlot](../packages/nativebit/task/task_slot.mbt)。它在 UI 线程管理一个可替换的后台任务句柄，由宿主轮询。平台代码负责启动工作线程、读取结果和中断 I/O。它不会创建线程，也不改变现有帧协议。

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
moon test --target all packages/nativebit/task/task_slot_test.mbt
python3 -B scripts/nativebit.py new ../Explorer7 --template explorer
python3 -B scripts/nativebit.py check ../Explorer7
```

## 7.1 HTTP

在共享包导入 `z23cc/nativebit/http`。入口提供一个 [Port](../packages/nativebit/http/port.mbt)。Signal 应用在窗口挂载时用已有的 FrameWork 和根作用域绑定一次。每次发送由绑定分配票号，返回取消函数。请求作用域销毁也会取消，窗口关闭释放整个端口。

```mbt
let send = port.bind(work, root).unwrap()
let request = @http.Call::new(
  @http.Method::post(), "https://example.org/upload",
  headers=[("Content-Type", "application/octet-stream")],
  body=bytes, max_download=1024 * 1024,
)
let cancel = send(scope, request, receive).unwrap()
```

`receive` 依次接收 `Data(1UL, Head(status, headers))`、零或多个 `Data(seq, Chunk(bytes))` 和一次 `End(result)`。传输可在头前失败。4xx/5xx 仍有正文。进度 `Progress` 可合并，未知数量为 None。回调返回即确认消费。手写循环用正递增编号 `port.start(id, request)`，每次唤醒在 UI 线程反复 `poll()` 到 None。只在处理完每条 Data 后调用 `ack(id)`，每票以 1 MiB 为预读目标，达到后请求暂停读取。确认后同一帧可继续取至多 256 KiB 一块的已收数据，失败也会先交付已收字节。取消丢弃未交付事件，服务端可能已经处理请求。

GET 和 DELETE 不能带正文。文本用 `@utf8.encode` 和 [跨块解码](streams.md#resume-and-utf-8)，JSON 校验用 `@http.parse_json_body`。只接受无内嵌凭据的 HTTP(S) URL、合法头名和可打印 ASCII 值。禁止手填 Cookie、Host、Content-Length 等受控字段。默认上传 8 MiB、下载 16 MiB、每侧头 32 KiB，可用 `max_upload`、`max_download`、`max_headers` 按字节调整。默认静默 60 秒，背压期间停计，`total_ms` 默认无限。只记录状态、计数和耗时。

单次请求用 `call.manual()` 在第一次响应停下。桌面照常交付 `Head(status, headers)`、正文和结束。对 301、302、303、307、308，`part.location()` 返回单个非空 Location 原值，可能是相对地址。Web 返回 `Data(_, OpaqueRedirect)` 后正常结束，无法取得状态码、目标或正文。两种响应都要按原规则确认。穷举 `Part` 的应用需要补上 `OpaqueRedirect`。由应用检查目标、决定是否另发请求，避免把凭据或正文传给新的来源。此模式不影响原请求的跳数设置。

桌面端的 `controlled_redirects` 为 true，默认最多跟随 5 次跳转。`redirects=0`、超过次数或从 HTTPS 降为 HTTP 时返回 Redirect。303 和 POST 的 301、302 改用 GET 并去除正文及其相关头。其余 301、302 和 307、308 原样重发方法和字节。换源时只放行无正文的 GET，调用方的头只保留 Accept。每次重发计入上传限额，响应头和总时限跨跳累计，跳转响应声明的正文长度也占用下载限额。只交付最终响应，Head 不含最终地址。

### 客户端代理

创建端口时传入同一个配置，例如 `let proxy = @desktop_http.Proxy::http("proxy.example", 8080, username=user, password=secret, bypass=["localhost", ".example.org"])`，再用 `@desktop_http.port(bus, proxy~)` 或 `@desktop_http.sockets(bus, proxy~)`。省略时用 `Proxy::system()`。选 `Proxy::direct()` 直连，或将 `http` 换成 `socks5`。各端口独立，不改系统设置。

| 平台 | HTTP、SSE | WebSocket |
| --- | --- | --- |
| macOS | 系统、直连，14 起支持 HTTP CONNECT 和 SOCKS5 | 默认系统策略，14 起支持 HTTP CONNECT 和 SOCKS5。直连或命中绕过列表时返回 Unsupported |
| Windows | 系统、直连、HTTP Basic，SOCKS5 和强制代理回环目标返回 Unsupported | 同左 |
| Linux | 系统、直连、HTTP、SOCKS5 | 仅默认传输，传其他配置返回 Unsupported |
| Web | 浏览器决定，不提供代理参数 | 同左 |

macOS 和 Windows 的系统客户端可能自行绕过回环目标。指定代理访问回环地址时，HTTP 和 WebSocket 返回 `Unsupported`，允许直连时可把该主机加到 `bypass` 中（macOS WebSocket 不支持强制直连）。macOS 14 以前指定代理也返回 `Unsupported`。显式代理认证失败不会改走直连。HTTP 代理拒绝凭据时，HTTP 请求返回 `ProxyAuthentication`。用户名和密码仅交给系统的代理认证接口，不要把它们写进 URL 或请求头。

绕过规则只比较 URL 主机，每次重定向重新判断。忽略 ASCII 大小写及末尾的点，`example.org` 只匹配本身，`.example.org` 也匹配其子域，`*` 匹配全部。IP 按文本比较，IPv6 在配置中不加方括号。不解析 DNS、不匹配端口或网段。最多 128 条，配置共 8,190 字节以内。主机或规则最长 253 个 ASCII 字符。用户名和密码各最多 255 个可打印 ASCII 字符，用户名不含冒号。非法配置返回 `Invalid`。

### macOS

入口导入 `z23cc/nativebit/platform/desktop_http`，用[桌面服务队列](system.md)创建 `let port = @desktop_http.port(bus)`。启动时在 `run_signal` 传 `services=h => bus.attach(h)`，挂载后才发送。自管循环先处理服务队列，再轮询端口，退出时调用 `port.close()`。每个活动端口只占一个通知名额。每端口默认同时处理 6 个请求，可用 `capacity` 调整，另外按序等待至多 256 个。排队不计时。

每端口使用临时 NSURLSession，有绕过规则时另用一个直连会话。默认使用系统代理和信任链，不存储 Cookie、凭据或缓存。上传和下载都报告累计字节。自签名证书验证失败返回 Tls。取消会中断对应的网络任务，关窗不等后台任务退出。

macOS 的 `suspend` 只请求暂停。未读数据达到 1 MiB 后，系统仍可能交付更多数据。端口保留系统交付的 NSData，消费至低于 1 MiB 时恢复读取。未读字节最多 64 MiB，同时受 `max_download` 的剩余额度约束，SSE 只受未读上限约束。超额先交付已接收的前缀，再返回 Limit。大文件宜分块写入磁盘，内置文件目标将在后续提供。

### Windows

与 [macOS](#macos) 共用 `@desktop_http.port(bus)` 和服务队列。每端口共用一个异步 WinHTTP 会话，默认采用系统代理和证书校验，禁用 Cookie 和默认账户登录。只向指定代理提供调用方配置的 Basic 凭据，不回答源站的 401 质询。上传和下载都有进度。连接超时为 15 秒，归为 Network。证书校验失败返回 Tls。

每票只发起一个读取操作，长度不超过预读窗口剩余空间。未确认字节达到 1 MiB 就停止读取，消费确认腾出空间后恢复。等候确认期间暂停静默计时，总时限仍然有效。调用取消函数会关闭请求，工作引用保留到 WinHTTP 确认关闭。

### Web

入口导入 `z23cc/nativebit/platform/web_http` 并创建 `@web_http.port()`。在 `web/app.mjs` 用 `import { connectHttp } from "./js/http_client.mjs"`，给 startApp 传 `setup: connectHttp`，按需打包。移除原先按名导出的请求快照和 receive，见 [Web ABI](../platform/web/WEB_ABI.md#6-optional-http-transport)。

Fetch 不带 Cookie，默认不使用浏览器缓存，图片请求用 `browser_cache=true` 启用缓存。Fetch 只暴露浏览器可见头。不提供上传进度，带正文时收到响应头前不计静默，可设总时限。默认 `redirects=5`，Web 正数均由浏览器跟随，无法逐跳限制数量、转发头或降级。敏感自定义头建议设 `redirects=0`，遇跳转返回 Redirect。不同源仍受 CORS 限制。

### 文件上传

`@http.Call::new` 的 `upload` 可用于 POST、PUT 和 PATCH，不能同时传入非空 `body`。例如：

```moonbit
let request = @http.Call::new(
  @http.Method::post(), url,
  upload=Form([Field("caption", "冬日"), File("photo", "snow.jpg", source)]),
  max_upload=32 * 1024 * 1024,
)
```

- 上传整个文件用 `upload=File(source)`，从第 1,024 字节偏移处取 4,096 字节用 `upload=Range(source, 1024L, 4096)`。偏移从零起，越界返回 Invalid。
- 表单按数组顺序发送，最多 128 项。`File(字段名, 文件名, 来源)` 的文件内容类型为 `application/octet-stream`。名称按 HTML 规则处理换行和引号，表单元数据和文本不能含 NUL。框架生成 Content-Type 和随机边界。边界与内容冲突返回 Invalid。
- 桌面端传应用信任或用户选择的文件路径，后台打开文件并按块读取。长度包括表单包装，超过 `max_upload` 返回 Limit。307、308 重新读取并累计上传量，改用 GET 时去掉正文。文件长度变化会使请求失败，已经发出的字节无法撤回。进度表示送入传输层的字节数，不能证明服务器已经保存文件。
- Web 端传粘贴、拖入、选择文件或启动事件的一次性键。在 JS 入口给 `connectHttp` 提供取文件的函数，例如 `setup: ctx => connectHttp({ ...ctx, takeFile: key => handle.takePasteFile?.(key) ?? handle.takeLaunchFile?.(key) })`。这里的 `handle` 是 startApp 返回的句柄，使用启动文件时还需安装 launch 适配器。请求开始时取走键，浏览器用 File 和 Blob 发送，文件内容不经过 Wasm。Fetch 不报告上传进度，重定向由浏览器处理，可传 `redirects=0` 禁止跳转。

### 按需上传

macOS、Windows 和 Linux 支持 `upload=Stream(@http.Source::new(read, length=总字节数, replayable=true))`。长度未知时省略 `length`，进度里的 `upload_total` 为 `None`。Web 返回 `Unsupported`。匹配 `Upload` 时需处理新增的 `Stream`。

`read(offset, room, wake)` 在 UI 线程运行，必须立即返回。每次只索取一块，最多 64 KiB，macOS 另有 64 KiB 管道。返回 `Ok(Some(bytes))`，空块表示结束，已知长度提前结束为 `Invalid`，超过本次容量或累计上限为 `Limit`。还没有数据就返回 `Ok(None)`，准备好后在 UI 线程调用本次的 `wake()`，框架从同一偏移重试。重复或过期的唤醒无效。等待期间暂停空闲计时，`total_ms` 继续计时。

调用方用 `cancel`，来源用 `Err(Closed)` 取消，来源的其他错误原样交付。默认只发一次，要求重发正文时返回 `Redirect`。只有能从偏移零重新生成相同数据时才设 `replayable=true`。系统交付提前响应后停止取块。Linux 和 Windows 使用 `Expect: 100-continue` 让服务器可在读取正文前拒绝请求。若服务器在写入中途直接断开，系统可能只报告 `Network`。例如 Windows 在收到 413 和 `Connection: close` 后可能因连接重置丢失响应；若服务器保持连接并读完正文，仍能交付 413。

### WebSocket

桌面用 `@desktop_http.sockets(bus)`，每条连接占一个桌面服务名额。Web 用 `@web_http.sockets()`，从 `./js/socket.mjs` 导入 `connectSockets`，传给 startApp 的 `setup`。把得到的端口传给 `@http.connect(port, work, scope, url, receive, protocols=["chat"])`。用窗口的 FrameWork 和作用域，连接返回后再在 UI 线程交付事件。

只接受 ws 和 wss，`timeout_ms` 只限制握手（默认 30 秒），超时为 `Timeout(Total)`。连接建立后可以长时间静默。系统负责 TLS、ping 和 pong。桌面允许传 `headers`，沿用 Call 的头校验，拒绝重定向，不发送 Cookie 或系统保存的凭据。Web 自定义头返回 Unsupported，浏览器按自己的策略处理重定向并附带 Cookie。

- `Open(protocol)` 给出协商的子协议。之后用 `send(Text(s))` 或 `send(Binary(b))`，成功只表示已接收待发数据。用 `pending_bytes()` 查积压字节，超过 `max_pending`（默认 8 MiB）返回 Busy。
- `Received(message)` 按序交付消息。收发每条最多 `max_message`（默认 8 MiB），超限为 Limit。桌面每次只读一条，回调返回后再读。Web 不能暂停读取，收件箱另限 `max_pending` 字节和 1,024 条，溢出时关闭连接，交付已接收的消息后以 Busy 结束。可辨认的非法 UTF-8 为 Protocol。浏览器只报告 1006 时统一为 Network。
- `close(code=1000, reason="")` 排在已接收的发送请求之后，代码可用 1000 或 3000–4999，原因最多 123 个 UTF-8 字节。`End(Ok((code, reason)))` 给出关闭信息，无代码时为 1005。等待关闭超出 3 秒以 `Timeout(Total)` 结束。`cancel()`、销毁作用域或关窗会触发 `End(Err(Closed))`，可在回调内调用。每条连接只发一次 End，之后不再回调。重连由应用决定。

macOS 通过 Network.framework 建立连接。握手遭拒时，系统没有区分 401、404 和重定向，统一返回 Network。未指定代理时沿用系统默认代理策略，[preferNoProxies](https://developer.apple.com/documentation/network/nwparameters/prefernoproxies) 默认为 false。Apple 明确说明 [NSURLSession](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/connectionproxydictionary) 默认使用系统代理设置，但没有保证两者在 PAC、代理选择或认证方面行为一致。

macOS 能接收以空尾片结束的分片消息。若对端在帧中途正常结束 TCP 字节流，系统可能把已有字节当作一条消息交付，只有帧头时可能交付空消息，随后以 Network 结束。若系统明确报告连接重置或 TLS 错误，框架丢弃出错的消息。需要完整性保证的协议可在应用层校验长度。

### 服务器发送事件（SSE）

`let stop = @http.subscribe(send, driver, scope, url, on_event, done)` 使用上面的绑定发 GET。每个事件有 `id`、`event` 和 `data`，默认类型为 message。接受 200 和 text/event-stream，204 正常结束，其他状态或错误类型返回 Protocol。调用 `stop()` 或销毁作用域会取消请求和重试，不调用 done。

空行提交游标，空 id 清除，断开的半条丢弃。EOF、网络错误或静默 60 秒后用新票和 Last-Event-ID 重连。默认等待 3 秒，服务端 retry 限 250–30,000 毫秒。注释可保活。单行最多 64 KiB，单事件最多 1 MiB，不限累计下载量。活动连接占一个并发名额。

WebKit 会把高于 0x7F 的头字节再次编码，因此所有 Web 宿主都原样交付事件，但需要带非 ASCII ID 重连时以 Unsupported 结束，不发送错误游标。

### 独立验证

[RequestLab](https://github.com/z23cc/RequestLab) 是独立于 SDK 模板的 HTTP 客户端示例。其[锁定版本](../examples/README.md)使用旧版 SDK。迁移到 Signal 时，每窗口绑定一次 Port，每标签用独立作用域发送 Call，替换 macOS 轮询和 Web 请求导出。历史只保留最近五条方法、去掉查询参数与片段的 URL 和 HTTP 状态码，不保存请求头、请求正文或响应内容。该示例未提供 Windows 入口。

```sh
moon test --target all packages/nativebit/http
node --test scripts/test_http_group.mjs
# macOS 无窗口回环测试
bash scripts/build_macos_host.sh
python3 -B scripts/test_http_desktop.py
python3 -B scripts/test_package_app.py
```

## 7.2 主题与控件

应用可在创建 `Ui` 时选择 `Palette::light()` 或 `Palette::dark()`，控件共享配色与尺寸。参考[主题定义](../packages/nativebit/widgets/theme.mbt)、[自定义外观](headless.md)和 [Gallery](../apps/gallery_app/)。

### 局部主题与密度

用 `ui.set_theme(@widgets.Theme::new(palette, metrics))` 一次更新配色和尺寸。只改颜色时仍可调用 `set_palette`。布局只订阅 `ui.metrics`，这样换色不会触发重排。常规、紧凑和触控尺寸分别用 `Metrics::regular()`、`compact()` 和 `touch()`，触控预设的行高和标准按钮高度均为 44 pt。

```moonbit
let toolbar = ui.with_theme(scope, () => {
  let parent = ui.theme()
  if narrow.get() {
    { ..parent, metrics: @widgets.Metrics::compact() }
  } else {
    parent
  }
})
```

在同一个场景中创建子作用域，用返回的 `toolbar` 挂载其中的控件。它共享焦点和节点键分配，独立保存配色和尺寸。释放作用域时停止订阅。示例见 Gallery 的标签栏。

以 `metrics.space(Md)` 表示常规内边距，`metrics.radius(Square | Sm | Md | Lg | Pill)` 对应直角、小圆角、标准圆角、大圆角和胶囊形。自定义按钮可组合 `palette.control_style`、`paint` 与 `deltas`，输入框用 `palette.input_style` 设置错误边框。禁用态不响应悬停或按压，按压优先于悬停，键盘焦点轮廓独立显示。

## 7.3 代码排版与 JSON

[代码编辑器](editor.md)支持纯文本、MoonBit 着色和查找替换。编辑 JSON 时可以使用纯文本模式。原有 JSON 词元、错误定位和行号示例使用旧版控件，见[历史示例](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/phase7.md#73-代码排版与-json)。

## 7.4 开发命令与 SDK 快照

[从 0.1.0 升级到候选版](preview.md#升级与回退)需要更新应用的 SDK 依赖。同一个版本号也可能对应多份源码包。例如 7.2 与 7.3 都满足 RequestLab 的模块版本约束，只有后者提供 7.3 应用所需的 `CodeDocument`。交付应用时，把验证过的 `nativebit.lock` 和应用源码一起保存，并保留对应的 SDK ZIP。

| 要执行的操作 | `python3 -B scripts/nativebit.py` 后的参数 | 检查范围 |
|---|---|---|
| 创建应用 | `new PROJECT --template explorer` | 新建外部目录。模板还可选 `counter`（默认）、`gallery` 和 `logviewer` |
| 定位环境问题 | `doctor PROJECT` 或 `doctor PROJECT --target web` | 检查文件与工具路径，不调用编译器 |
| 验证共享逻辑 | `check PROJECT` | 四后端检查和应用测试，Explorer 还运行本机桌面测试 |
| 验证原生启动 | `probe PROJECT` | 仅适用于实现探针的入口，例如 Counter 和 RequestLab。Windows Counter 可加 `--warp` |
| 日常开发 | `run PROJECT` 或 `dev PROJECT` | 默认本机桌面，加 `--target web` 则启动本地 Web 服务。`dev` 在桌面重启应用，Web 在同一地址构建成功后刷新页面，失败时保留上次成功版本 |
| 构建交付物 | `package PROJECT --target web --out-dir DIR` | 指定 `macos`、`windows` 或 `web`，写入新目录 |
| 记录快照 | `pin PROJECT` | 按清单复核解压目录，写入项目锁文件 |
| 检查 Web 预览 | `release-check` | 在源码仓库执行，独立于应用验收 |

### 离线安装与恢复

在 [GitHub Actions](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) 中选择对应提交的成功运行，下载 `NativeBit-source-sdk`。解压外层文件，保留其中的 SDK ZIP。安装只需 Python 3.9+，不联网，不改 PATH。编译应用仍需本机工具链。也可以在仓库根目录执行 `python3 -B scripts/package_sdk.py`，从 `_build/dist/` 取得安装器和 ZIP。

在放有安装器和 ZIP 的目录执行。首次安装可使用下面的命令。目标目录必须尚不存在，父目录必须存在。

```sh
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip NativeBitSDK
cd NativeBitSDK
```

- 从可信来源取得安装器和 ZIP。CI 附带的 `SHA256SUMS` 用于核对传输结果。另有可信 ZIP 摘要时，可在安装命令后加 `--sha256 预期摘要`。Windows 可用 `python` 代替 `python3`。
- 安装器先校验压缩包，再在临时目录逐文件核对快照。校验通过后才将 SDK 移到目标位置。`new` 在生成项目之前也会检查已安装的快照。
- 恢复已有应用时，从下载目录执行下列命令，假设应用位于该目录下的 `MyApp`。即使模块版本相同，快照不匹配也会停止安装。安装器只读锁文件。

```sh
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip RestoredSDK --lock MyApp/nativebit.lock
python3 -B RestoredSDK/scripts/nativebit.py check MyApp --locked
```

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

- `doctor` 只读检查 `nativebit.json`、`moon.mod`、共享入口、SDK 及工具路径。不指定目标时检查共享测试所需的 MoonBit、Node.js 和 C 编译器。指定 `--target web|macos|windows` 时检查对应入口和该目标的构建工具。工具会列出 `app/moon.pkg` 和所选入口中找不到的 NativeBit 直接导入。桌面目标还会检查已有的 `desktop/moon.pkg`。工具在 PATH 中并不能保证工具版本、平台库和应用代码兼容。
- `pin` 是唯一写入或更新 `nativebit.lock` 的命令。写锁前会检查 `app`、`desktop`、`macos`、`windows` 和 `web` 中已有的 `moon.pkg`。若直接导入的 NativeBit 包缺失，命令列出入口和包名并保留原锁。它不解析传递依赖、不检查 API 签名，也不执行应用测试。仍需先运行 `check` 和各目标构建。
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

从新版工具目录运行 `python3 -B scripts/nativebit.py doctor ../MyApp --sdk ../OldSDK --locked`，可以只读比较指定目录，期间不会执行旧脚本。`--sdk` 只适用于 `doctor` 和 `pin`。构建命令使用脚本所在的 SDK。复建旧应用时先用新版 `doctor` 比较内容，再使用旧包自带的工具。若旧工具支持 `--locked`，复建时也要传入该参数。

若出现快照差异，先按提示核对记录的摘要、实际摘要和 SDK 路径。复现旧版须换回随项目交付的 SDK。升级时使用新版 SDK 运行普通检查和目标验证，确认后再执行 `pin`。损坏的锁文件须从项目版本库还原。`pin` 会拒绝无法识别的记录。以下情况应分别处理。

| 提示 | 处理 |
|---|---|
| `source checkout` | 在解压包根目录运行需要快照的命令。源码仓库中的日常构建省略 `--locked` |
| `no nativebit.lock` | 先查项目是否漏交锁文件。新项目完成首次验证后才执行 `pin` |
| `modified`、`missing` 或 `unexpected SDK file` | 重新解压可信 ZIP 到空目录。仅更新锁文件不能修复损坏的 SDK |
| `SDK packages unavailable` | 对照报错中的入口和包名检查依赖。比如 [RequestLab 的锁定版本](../examples/README.md) 使用 `base`、`element` 和旧 Web 宿主，仅改版本号无法升级。可恢复原 SDK 或按 [Signal 迁移说明](README.md#升级到-signal)修改界面和入口 |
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

- **共享包**。Debug 和 Release 各自在 Wasm、Wasm-GC 和 JS 通过 466 项。Native 各通过 449 项，运行器不支持另 17 项 panic 测试。命令见[共享包检查](development.md#pure-moonbit-packages)。
- **快照与复建**。固定 7.3 修复版后，`doctor --locked` 能区分同为 `0.1.0` 的 7.2、7.3 首版与修复版。普通模式提示差异且保留锁文件。`dev --locked` 在锁文件删除后停止本次构建，恢复记录后重新启动。重复打包到原目录被拒绝，原有 Wasm 摘要不变。
- **独立应用**。RequestLab 通过 macOS 启动探针和 4 项本机网络测试。Node.js 从打包站点加载 Fetch 适配器，覆盖 GET、JSON POST、非成功状态、空响应、容量限制、超时、取消与释放。此项不覆盖浏览器界面或真实剪贴板。
- **Web 预算**。7.3 首次合入时预览器有 485 个已定义函数，超过 484 的上限。[修复提交的 CI](https://github.com/z23cc/nativebit/actions/runs/49211229873)通过。7.4 本地复测为 95,605 B、477 个已定义函数、零导入。另计的工作台及其下载上限见[体积表](benchmarks.md#web-size-budgets)。

## 7.5 UI 检查和回放

[五条 CLI 命令](ui-testing.md)沿用 7.4 的项目检查和构建流程。Web 用打包时的 Wasm 和 JS 宿主，以浏览器虚拟时间驱动输入，读取已接受的 NBAX 状态和 NBFP 绘制帧。macOS 复用单窗运行时和 Metal 离屏目标，支持首帧截图。当前没有 Windows 原生截图或桌面脚本回放。

本地验收覆盖 Counter 点击、状态断言、输出保护、缺失基线与故意制造的像素差异。独立 RequestLab 在 Chromium 和 WebKit 回放 20 步，检查含 emoji 的长 JSON 错误定位、修正与格式化、深色外观和固定 POST 响应。每个浏览器分别录制三张基线，连续三次复验同环境像素差异为零。固定响应只验证应用流程，真实 HTTP 传输仍由独立网络测试覆盖。

## 7.6 动作目录与多标签应用

[命令面板与多标签应用](actions.md)说明如何使用稳定的命令编号和文档 ID 管理操作。

## 7.7 控件行为与设计系统

参阅[自定义控件外观](headless.md)和[控件接口](../packages/nativebit/widgets/pkg.generated.mbti)。

## 7.8 组合控件

[搜索和选择](headless.md#搜索和选择)介绍如何读取选择状态和过滤命令。[弹层与菜单](headless.md#弹层与菜单)介绍命令回调和焦点恢复。

## 7.9 并发任务组

一个新任务替换旧任务时继续用 [TaskSlot](../packages/nativebit/task/task_slot.mbt)。几个任务需要同时进行时，在 UI 线程持有一个 [TaskGroup](../packages/nativebit/task/task_group.mbt)。以下例子用整数模拟平台句柄，时间来自同一单调时钟。

```mbt
test "task group" {
  let released : Array[Int32] = []
  let tasks : @task.TaskGroup[Int32, String] = @task.TaskGroup::new(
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

旧版 RequestLab 的[工作区](https://github.com/z23cc/RequestLab/blob/main/app/workspace.mbt)每个标签允许一个在途请求。窗口统一分配编号，每次提供按编号升序排列的完整在途集合，包含等待空位的请求。删掉编号只取消对应任务，切换标签不会取消。请求完成后用原编号查找仍在等待的草稿，关闭或重新发送后不会接收原来的回复。

Port 默认同时运行 6 个请求，构造时可传 `capacity`。其余按先后等待，最多 256 个，再提交返回 Busy。排队不计时，取消会移出队列。长连接（含 SSE）一直占用运行名额。可用 `@http.fake` 留下每次启动的票、请求和 offer，启动返回后按测试的顺序发事件，见[四后端测试](../packages/nativebit/http/port_test.mbt)。

## 7.10 模块订阅与任务归属

[作用域与任务归属](actions.md#模块订阅与生命周期)决定关闭面板后仍需继续的工作。把任务交给 [FrameWork](../packages/nativebit/signal_work/tasks.mbt) 时传入对应的作用域。

## 7.11 局部更新与子树复用

Signal 控件在挂载时建立节点，读取信号的绑定会在值变化时更新。对照[组件示例](../apps/gallery_app/)和[回归测试](../tests/regression/)检查焦点、滚动与编辑状态。旧版 ViewMemo 和局部构建计数仅适用于[历史实现](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/phase7.md#711-局部更新与子树复用)。

## 7.12 布局复用与工作量统计

7.11 的 `ViewMemo` 节省应用构建视图的工作。7.12 在 [Scene 布局](../packages/nativebit/engine/layout.mbt) 中自动复用已经排好的容器，无需修改应用。即使按钮换了颜色或快捷键，布局仍可能复用。反过来，即使声明树相同，窗口变窄也可能需要重新换行。

- 引擎比较容器实际宽高和父级提供的百分比基准。子节点坐标相对父容器，整组平移时只需更新容器原点。布局属性、文本、子节点顺序和字体代次变化会沿用测量缓存的失效规则。重新测量可能替换文本形状，因此也会清除该容器的摆放记录。
- 每个槽位最多保留最近一次容器摆放的两个百分比基准和子树节点数。显式写入矩形时会让该节点和祖先重新布局。浮层的定位和必要的第二次约束计算仍然执行。
- `Scene::layout_work()` 返回累计的两个 `UInt64`，依次为实际计算位置的节点数和复用位置的节点数。命中时统计整棵子树一次。叠层的固定外框不参与 Flex 计算，浮层被多次摆放会分别计数。用两次读数的差值分析一段交互。测量缓存命中、布局调用次数以及帧提交次数各自独立。
- Web 可运行 `python3 -B scripts/nativebit.py inspect Counter --layout --out frame.json`。传入 `--script` 后会先执行回放。通过 `--updates` 可以同时观察应用层的构建次数。详见[回放指南](ui-testing.md)和[原生基准](benchmarks.md#engine-cpu-cost)。

布局复用只减少位置计算，仍需协调声明树、更新交互与无障碍信息，并按宿主协议绘制。节点数不能直接换算成帧率。

## 7.13 Web 局部重绘

例如光标移动时，[Canvas2D 宿主](../platform/web/js/nb_canvas_renderer.mjs)会把旧光标和新光标所在区域合并，重新绘制与该矩形相交的背景、文字和前景。这样既能擦掉原位置的光标，也能保留其下方的内容。应用继续提交完整 NBFP v1 和 NBEX v1 数据，macOS 和 Windows 默认按整帧绘制。

- 宿主先校验完整帧、文字形状和图标资源，再比较本帧与上一份已接受的绘制记录。比较覆盖绘制顺序、裁剪栈、文本行范围、颜色、透明度与图标。绘制项数量变化时，跳过相同的前缀和后缀，合并其余新旧边界。矩形向外取整并留出 1 个物理像素，最后限制在画布内。
- 局部更新按原顺序在离屏画布重建矩形内的内容，只向显示画布复制这个矩形。没有可见变化时跳过像素复制，仍正常接收帧、更新无障碍信息并释放旧资源。拒绝的帧不计入统计。
- 首帧、画布尺寸或缩放变化、清屏色或字体代次变化、上下文恢复后，以及更新面积超过画布 60% 时整帧绘制。带可见阴影、外部画布、超出图集尺寸的文字或指令与四边形合计超过 16,384 项的帧不保留复用记录，下一帧也会完整绘制。一个挂载中的画布应由宿主独占。

在 RequestLab 的 1024 × 768 测试视口，执行 `tests/edits.json` 连续替换 URL 20 次。Chromium 和 WebKit 各接受 42 帧，包含 1 次整帧和 41 次局部更新。若每帧整幅复制，共 33,030,144 像素。实测两端分别提交 936,778 和 937,408 像素。[重绘统计](ui-testing.md)衡量复制到显示画布的矩形面积。部分相交的曲线和文字仍会在离屏画布完整绘制，耗时需另行测量。

## 7.14 macOS Metal 局部重绘

在启动进程前设置 `NATIVEBIT_METAL_DAMAGE=1`，即可为 macOS 窗口和离屏目标启用局部重绘。每个目标独立记录绘制状态。关闭进程后，去掉环境变量再启动即可恢复默认设置。Windows 的开关见下节。应用仍提交完整的 NBFP v1 和 NBEX v1。

### 保留像素的条件

[Metal 宿主](../platform/apple/native/nb_apple_metal.m)只有在上一帧 GPU 命令成功完成后才复用像素。两端共用[重绘范围计算](../platform/common/nb_damage.h)。按绘制顺序逐项比较四边形和文字，忽略帧号、批次分界、色标和笔画在表中的位置。渐变、笔画或图片版本变化只更新对应区域。图片版本取自本帧实际采样的纹理槽。文本的范围来自实际字形实例。局部更新合并新旧边界，按物理像素设置裁剪矩形，先用清屏色覆盖旧像素，再按原顺序绘制。裁剪栈始终与更新区域求交。内容相同可跳过绘制。预检拒绝的帧不会替换基线。

显示纹理可能随每次呈现而变化。启用后宿主使用可复制的窗口纹理，并按需分配一张同尺寸私有纹理，5120 × 2880 的 BGRA8 数据约占 56.25 MiB。使用私有纹理的帧始终整张复制到目标，包括没有变化的帧。未消除的成本还包括数据包校验、字形准备、资源上传和命令提交。

窗口尺寸、缩放、清屏色、字体或图标代次、图集重建、设备、颜色空间、裁剪或无法对齐的指令结构变化，前帧尚未完成，或更新面积超过 60% 时，宿主直接整帧绘制。阴影、背景模糊、旋转组、离屏合成组、原生视图穿孔、没有清屏标记、指令和四边形合计超过 65,536 项、私有纹理或清屏管线不可用时也走原路径。失去基线后要先完整绘制才能复用。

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
moon build --target-dir "$out" --target native --release --strip apps/workbench
for mode in 0 1; do
  NATIVEBIT_METAL_DAMAGE=$mode _build/macos/metal_damage
  for workload in W5 W3 W6 W2; do
    NATIVEBIT_METAL_DAMAGE=$mode "$out/native/release/build/z23cc/nativebit_apps/workbench/workbench.exe" --bench-live "$workload"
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

[范围计算](../platform/common/nb_damage.h)在资源预检通过后比较同一目标的两份绘制数据。帧号可以变化。移动或换色时合并新旧四边形和 DirectWrite 字形的实际像素边界，向外留两个物理像素，再与视口相交。内容相同可以跳过绘制。局部更新用 [ClearView](https://learn.microsoft.com/en-us/windows/win32/api/d3d11_1/nf-d3d11_1-id3d11devicecontext1-clearview) 替换区域内的清屏色，在原有裁剪范围内按原顺序重画相交批次。透明内容也需要先清除原像素。

- 离屏目标直接保留纹理。窗口使用独立纹理保留图像，同一即时上下文按提交顺序处理绘制和复制。使用保留纹理时，即使图像没有变化，也要完整复制到本次交换链缓冲区。
- 首帧、尺寸、比例、清屏色、字体或图标代次、图集重建、设备、颜色空间、裁剪或无法对齐的指令结构变化，以及更新面积超过视口 60% 时整帧绘制。连续大范围变化时直接画到窗口目标。恢复小范围绘制前先完整填充保留纹理。
- 设备不提供局部清除能力、保留纹理分配失败、未指定清屏、有阴影、模糊、旋转组、离屏合成组、原生视图穿孔或指令和四边形共超过 65,536 项时走完整绘制路径。预检拒绝不会替换上一帧。呈现失败后放弃复用，设备恢复后重新建基线。

[Windows 验收步骤](windows-acceptance.md#局部重绘对照)区分范围测试、WARP 离屏像素和实体机呈现。Windows 和 macOS 的 `paintedPixels` 统计场景重画的矩形面积，不含整张纹理复制。Web 的 `inspect --damage` 统计复制到显示画布的面积。跨平台比较耗时需要分别实测。

## 7.16 macOS 多窗口

在 macOS 上从源码根目录启动[双计数器](../apps/peers_app/app.mbt)。

```sh
bash scripts/build_macos_host.sh
moon run --target native apps/peers
```

把较小的 B 窗口拖到一边。在 A 点 **Send +1 to B**，只有 B 的数字增加。关闭 B，回到 A 再按一次，新的 B 从 1 开始。关闭最后一个窗口或按 ⌘Q 退出。

[run_windows](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/macos/windows.mbt) 在主线程用一个 AppContext 驱动多个同类型的 App 实例。每个窗口有自己的状态、焦点、输入法会话、无障碍同步、渲染资源与刷新时钟。应用通过两个回调协调它们。

- 在 `start` 中调用 `manager.open(init, title~, width~, height~)`，保存它返回的窗口 ID。每个窗口都能传入自己的 `source` 和 `on_close`。窗口 ID 只在本次运行内有效。
- 在 `on_turn` 中用 `ids()` 枚举存活窗口，`state(id)` 读取状态，`post(id, msg)` 同步更新目标并请求绘制。本轮输入先于后台结果处理。空闲时事件循环可以无限等待，定期工作请用 [WindowSource](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/window_source.mbt)。
- `close(id)` 立即撤销地址，该 ID 的后续消息返回 `false`。离开回调后，宿主释放资源并将最终状态交给 `on_close`，可在这里清理该窗口的后台任务。原生关闭最后一个窗口后不会再调用 `on_turn`。启动或运行出错也会清理已打开的窗口。
- 只有 `start` 和 `on_turn` 可开窗、关窗或投递。不要从更新函数、后台线程或关闭回调重入管理器。应用可以在两个窗口使用相同的局部控件键。

[WindowGroup](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/window_group.mbt) 是可移植的分发层。宿主按严格递增的非零 ID 注册窗口，按原顺序投递输入与 AX 动作，每批只确认一次屏障。默认情况下，首个非零退出令牌停止整个窗口组。应用也可通过 [9.2 的关闭回调](phase9.md) 暂缓退出。原生拖动调整大小时只分发和绘制，待退出跟踪后再调用 `flush()` 销毁已关闭的窗口。宿主退出时调用 `dispose()`。

此入口面向普通同级窗口。命令绑定、文件收件箱和初始截图继续使用单窗入口。系统菜单、面板和对话框需要[工作台](../apps/workbench/)使用的底层宿主接口。Windows x64 从 7.17 开始支持同级窗口，RequestLab 的标签仍在同一个窗口内。

以下检查会实际打开并自动关闭窗口，需要有图形会话的 macOS。第一条检查双向投递和重开，第二条还覆盖后台源、回调边界和启动异常。

```sh
moon run --target native apps/peers -- --smoke
NATIVEBIT_TEST_PEERS=1 moon test --target native apps/peers/p716_windows_wbtest.mbt
```

## 7.17 Windows 多窗口

在 Windows x64 的 Visual Studio 开发者 PowerShell 中运行[双窗口示例](../apps/peers_win/main.mbt)。带 `--smoke` 的命令用 WARP 自动验证发送、关闭、重开与过期 ID，最后一条启动交互版。

```powershell
python scripts/build_windows_host.py --build-only
$env:MOON_CC = "cl"
moon run --target native --release apps/peers_win -- --smoke
moon run --target native --release apps/peers_win
```

Windows 与 macOS 使用同一个 [WindowManager](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/desktop/windows.mbt) 和[计数器应用](../apps/peers_app/app.mbt)。导入 `z23cc/nativebit/platform/windows` 后使用与 7.16 相同的 `run_windows`、`open`、`post` 和 `close`。Windows 还可传入 `warp=true` 选择软件绘制。

同一线程上的每个 Win32 窗口都有独立的交换链、DPI、TSF 和 UIA 状态。事件按 ID 分发，销毁窗口时清理它的待处理输入与焦点屏障。宿主共享一个消息队列，等待时间取各窗口帧、无障碍同步与后台源的最早期限。顺序呈现可能受到其他窗口的垂直同步影响。原有工作台和四套模板仍用单窗入口。硬件多屏、真实输入法和 Narrator 需要按[设备验收步骤](windows-acceptance.md)另行验证。

### 构造器写法迁移

Windows 宿主的绑定已移到不依赖 `element` 的 `platform/windows/core`，Signal 宿主 `platform/windows/signal` 只依赖它。`platform/windows` 用 `pub using` 再导出这些类型，类型名和方法不变。MoonBit 的 `pub using` 不再导出构造器的包限定名，因此以下 13 个名字不能再写成 `@win.X`，要改为 `@win.Type::X`。在类型已知的位置也可以省略限定，例如 `role: Peer`。

| 类型 | 构造器 |
|---|---|
| `WindowRole` | `Peer`、`AuxiliaryNonactivating` |
| `DomainPolicy` | `MainShared`、`NewIsolated` |
| `SurfaceStorageMode` | `Shared`、`Private` |
| `HostError` | `AppInitFailed`、`TargetInitFailed`、`WindowInitFailed`、`EventPollFailed`、`CommandPending`、`SavePngFailed`、`DialogBeginFailed` |

例如 `@win.Peer` 改为 `@win.WindowRole::Peer`，`@win.WindowInitFailed => ...` 改为 `@win.HostError::WindowInitFailed => ...`。`@win.WindowRole` 与 `@core.WindowRole` 是同一个类型，值和错误可以在两个包之间直接传递。[编译检查](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/windows/api_check/api_check.mbt)覆盖全部写法。

## 7.18 Dock and SplitView

拖动标签、调整分栏并保留面板身份。参见[接口和验证步骤](dock.md)。

## 7.19 Workspace snapshots

保存并恢复工作区布局。参见[接口和验证步骤](workspace.md)。

## 7.20 File tree and directory watches

异步列出目录并监听文件变化。参见[接口和验证步骤](files.md)。

## 7.21 Bounded streams

分批消费数据并从上次进度恢复。参见[接口和验证步骤](streams.md)。

## 摘要与随机数

导入 `z23cc/nativebit/digest`。用 `@digest.Sha256.hash(data)`、`@digest.Sha256.hmac(key, data)`，也可改用 `Sha512`。SHA-384 是两个单独的函数：`@digest.sha384(data)` 和 `@digest.hmac_sha384(key, data)`。用 `@digest.constant_time_equal(a, b)` 比较同长度的标签，长度公开。源码逐字节累积差异，不因内容提前返回；没有验证每个编译器及 JIT 的机器码耗时。 JS 端处理大文件耗时较长，建议把大文件摘要计算放在桌面端。

导入 `z23cc/nativebit/platform/entropy`。用 `@entropy.bytes(n)` 获取 0 至 65,536 字节，或用 `uuid_v4()`、`uuid_v7(unix_ms)`。v7 接收 48 位 Unix 毫秒，同毫秒内随机排列。无效参数或熵源失败返回 `None`。macOS 用 arc4random_buf，Windows 用 BCryptGenRandom，JS 用 Web Crypto。Web 的 Wasm 入口从 `./js/entropy.mjs` 导入 `connectEntropy` 作为 setup；已有 setup 时合并返回的 imports。

## 桌面 TCP

纯包 `z23cc/nativebit/tcp` 定义连接状态和可替换的 `Transport`。桌面端导入 `z23cc/nativebit/platform/desktop_tcp`，在窗口挂接服务后创建一个 `@desktop_tcp.Client::new(bus)`。用 `client.connect(host, port, Tls, done, timeout_ms=30000, keep_alive=true)` 取得连接，收到成功回调再读写。主机名使用 ASCII 域名或 IP 地址。每个客户端最多持有 64 条连接。自定义循环先排空服务队列。

- `Tls` 在连接时握手。macOS 用 Network.framework，Windows 用 Schannel，按主机名和系统信任链校验证书。失败会关闭连接。
- `Plain` 只发送明文。协议要求先协商时选 `StartTls`，明文写入总量最多 64 KiB。应用读完并验证对方的肯定答复，等读写都结束后调用 `start_tls(done)`，等握手成功再发敏感数据。
- 每次 `write(bytes, done)` 和 `read(done, max_bytes=16384)` 允许 1 至 16,384 字节。同一方向只接受一个在途操作，重复提交返回 `Busy`。每次操作单独计时，超时关闭连接。
- `finish_write(done)` 关闭写端，仍能读取回复。读取成功但字节为空表示对方关闭了写端。用完调用 `close()`，重复调用安全。窗口结束时关闭全部连接并丢弃待派发回调。
