# 系统服务

[文档目录](README.md) · [组件对照表](parity.md) · [操作接口](../packages/nativebit/services/pkg.generated.mbti) · [链接与文件](../packages/nativebit/services/links/pkg.generated.mbti)

本页四项桌面操作都能用 `moon run`，无需应用包、注册或修改安装配置。先按[开发指南](development.md)编译当前平台的宿主静态库。应用需要有权访问目标，系统也可能另行询问用户。Web 只有打开链接可用。

| 操作 | macOS | Windows | Web |
|---|---|---|---|
| `open_url` 打开链接 | NSWorkspace | ShellExecuteExW | 用户手势内调用 window.open |
| `open` 打开文件或文件夹 | NSWorkspace | ShellExecuteExW | 不支持 |
| `reveal` 在文件管理器中定位 | Finder | 资源管理器 | 不支持 |
| `trash` 移到废纸篓 | NSFileManager | ITransferSource::RecycleItem | 不支持 |

## 从应用调用

共享应用只导入 `z23cc/nativebit/services/links` 为 `@links`，接收入口传入的 `@links.Links`。每项操作都是独立的 `Op[请求, 回执]`。可先用 `(links.open.status)()` 查询，缺少适配器时传入 `@links.Links::absent()`，调用会返回 `Err(Absent(Unsupported))`。

```moonbit
let url = @links.Url::new("https://example.org")
let cancel = (links.open_url.call)(url, done)
scope.on_cleanup(cancel)
```

`done` 接收 `Result[@links.Receipt, @services.Failure]`。`Ok(Submitted)` 表示系统接受请求，不保证目标程序显示或页面加载成功。参数无效、弹窗受阻、队列已满和系统失败分别返回 Invalid、Blocked、Busy 和 Os。取消只撤销回调，系统已接收的操作仍可完成。输入错误或缺少服务可以当场答复。

`Os(code)` 保存有符号的原生失败状态。Windows 统一返回失败的 HRESULT，Win32 错误用 HRESULT_FROM_WIN32 转换，缺少错误详情时返回 E_FAIL。Windows 仅在 RecycleItem 成功并返回回收站中的项目时报告成功。macOS 保留 NSError.code 或 errno，缺少错误详情时返回 EIO。请勿用这些系统码跨平台判定错误类别。

- 默认只接受 http、https、mailto。单次允许额外协议可写 `@links.Url::new("zoommtg://join", allow=["zoommtg"])`。file 和 javascript 始终拒绝。不要把外部输入直接当作允许列表。
- 路径或链接中的空字符、未配对的 UTF-16 代理项以及链接中的双引号都会返回 Invalid。
- 打开、定位和回收均直接传入现有文件或文件夹的绝对路径。**`(links.open.call)(path, done)` 和双击一样可能运行程序、脚本或应用，因此只传入应用自己创建或用户选择的路径。** Windows 使用 open 动词，路径不拼进命令行。系统的隔离和来源检查照常生效。
- Windows 上，文件或文件夹超过回收站容量时会返回错误，原件留在原处。回收失败不会改为永久删除。沙盒限制、没有回收站的卷、不可访问的路径都可能导致失败。

## 文件选择器

在按钮或快捷键回调里直接调用 `driver.begin_file_dialog(scope, driver.window_id(), kind, spec, done)`。画布把指针和键盘事件同步交给应用，Web 在同一轮用户操作中打开选择器。不要等下一帧或异步任务完成后再调用。模板已经接线。自建 Web 入口在初始化前调用 `entry.with_files()`，按 `templates/counter/web` 导出文件结果和复制结果，并给 `startApp` 传 `pastePng`。

`OpenOne`、`OpenMany` 按 `allowed_extensions` 过滤，如 `["png", "jpg"]`。指定 `can_choose_directories=true` 时，macOS、Windows 和 Linux 只允许选择文件夹，Web 递归返回所选目录内匹配的文件。桌面 `Selected` 返回路径，Web 返回一次性键。用 `driver.web_file(key)` 查名称、类型和字节数，像粘贴文件一样从 JS 调用 `handle.takePasteFile(key)` 取得 `File`。每个窗口最多保留 4096 个未取文件，关闭时释放。取消或没有选中文件返回 `Cancelled`。浏览器不报告取消时，窗口重新获得焦点或收到下一次输入后再判断。

`Save` 使用 `default_name`，在 `Selected([key])` 后调用 `driver.write_web_file(key, bytes, done)`。Web 在写入完成后才关闭写入流，写入失败就中止，保留原文件。没有系统选择器时用文件输入框（目录用 `webkitdirectory`）和下载，下载的 `Done` 只表示已发起下载。浏览器决定标题、按钮和起始目录，不能指定本机路径。

## 拖入文件

用 `driver.on_text_drag(node, handler)` 接收从其他应用拖入的纯文本和网址。进入、移动和离开规则与文件相同，`Drop(x, y, text)` 交付字符串。网址不会自动打开。文件和文本同时存在时优先处理文件；文本不会交给文件回调。宿主命令新增 `TextDropped`。

用 `driver.on_file_drag(node, handler, accept=[".txt", "image/*"])` 给节点接收文件。不写 `accept` 就接收所有类型。每个文件都要匹配其中一项，整批交给指针下最近的匹配节点。子节点不收时逐层询问父节点，最后交给窗口的 `on_files_dropped`。光标显示复制或拒绝。浏览器在放下前可能隐藏文件名或类型，未知条件等放下时再核对。

进入时收到 `Enter` 和 `Over(x, y)`，移动时继续收到 `Over`。坐标以窗口左上角为原点，单位为点。离开或取消时收到 `Leave`，放下时收到 `Drop(x, y, files)`，两者都结束这次访问。节点随作用域销毁后不再收到回调。桌面返回路径，Web 返回与文件选择器相同的一次性键。自建 Web 入口还要按模板导出 `nb_wb_file_drag`。

### 放下后才生成的文件

桌面在服务钩子中用 `platform/services/promises` 的 `open(app)` 建立一个端口，每轮调用 `port.drain()`，退出前调用 `port.close()`。共享代码导入 `services/promises`。Web 用 `Port::unsupported()`，返回 `Absent(Unsupported)`。

`port.receive(driver, node, handler, max_bytes=1073741824L)` 接收邮件附件等。进入时 `Enter(items)` 给出已知信息，未知名称和类型为空，大小未知为 `None`。macOS 放下前只有类型。离开收到 `Leave`，放下收到 `Drop(batch)`，随后每项一次 `File(index, result)`。成功返回临时路径，名称带序号。用完调用 `batch.close()`，节点销毁或窗口关闭也会删除文件。需要保留的文件请先复制。

每次最多 128 项，总量默认 1 GiB。超限返回 `Invalid`，磁盘或来源错误返回 `Os`。连续 60 秒没有新增字节或完成项目时取消未完成项。macOS 由发送方写入暂存目录，限额限制交付量，无法阻止发送方短暂写入更多数据。macOS 上文件夹和 `.pages`、`.app` 等包返回 `Os`。Windows 接收 IStream 或 HGLOBAL，不接收 IStorage。

Linux 没有通用的待生成文件格式。`receive` 只认 NativeBit 应用拖出的文件，每次一个。其他程序放下后才写好的文件走普通的拖入文件，放下前没有名称和大小。不支持 XDS。

同一次拖动同时提供待生成文件和路径或网址时，优先交给指针下的待生成文件区域。区域不接收时，按原规则尝试路径或文本。

### 拖出待生成文件

在拖动手势中调用 `port.offer(driver, scope, info, write, done)`，成功时返回取消函数。用 `Info::new("report.pdf", file_type="com.adobe.pdf", size=1234L)` 描述文件。只传文件名，类型和字节数都可省略。macOS 使用 UTI，Windows 按扩展名识别。

目标接受并请求内容后才调用 `write(reply)`。可以异步生成，完成后调用一次 `reply(Ok(本地绝对路径))` 或 `reply(Err(原因))`。文件由应用保管到 `done`，运行中的生成任务没有超时。目标不取内容时不会生成文件，未认领请求最多保留 60 秒。取消或源窗口关闭后迟到的答复无效，`done` 分别收到 `Err(Cancelled)` 或 `Err(Closed)`。仅允许复制。

Linux 上任何接收文件的程序都能取走，X11 和 Wayland 相同。内容先复制到临时目录再交出路径，`done` 后保留 5 分钟，应用退出时删除，因为文件管理器可能稍后才读取。文件名的 UTF-8 编码超过 240 字节时返回 `Refused`。X11 目标取走内容后又放弃，`done` 仍收到 `Ok`。放下后目标 60 秒没有索取，或拿到文件后 60 秒没有结束，`done` 收到 `Cancelled`。应用生成文件的时间不限。

## 剪贴板的应用格式

共享代码使用 `services/clipboard` 的 `Clipboard`。桌面在服务钩子中调用 `platform/services/clipboard` 的 `open(app)`，每个应用一次，返回剪贴板和每轮调用的 `drain`。关闭前调用 `board.close()`。Web 在 `startApp` 的 `setup` 接入 `platform/web/clipboard.mjs` 的 `connectClipboard`，在 MoonBit 调用 `platform/web_services/clipboard` 的 `open()`，读写放在用户手势中。

- `board.write("example.editor", bytes, text="ab", html="<b>ab</b>", done)` 一次写入三种表示，HTML 可省略。`board.read("example.editor", done)` 只读附加数据，`Ok(None)` 表示没有该格式，应用可按普通方式粘贴。名称限 1 到 96 个小写英文字母、数字、点或连字符。附加数据最多 16 MiB。名称只用于区分格式，任何程序都能读写，使用前须校验。
- `board.copy_secret(text, clear_after_ms=30000, done)` 请求历史工具忽略这次复制，不能阻止其他程序读取。macOS 写入 ConcealedType 和 TransientType，Windows 使用 [ExcludeClipboardContentFromMonitorProcessing](https://learn.microsoft.com/en-us/windows/win32/dataxchg/clipboard-formats)，Linux 使用 KDE 的口令提示。到期或关闭时只清除仍由本次复制持有的内容。Web 无法保证，返回 `Absent(Unsupported)`。
- `board.watch(changed)` 成功返回取消函数。通知会合并，不读取内容。Windows 和 Linux 监听系统事件，macOS 只在订阅期间每 250 毫秒检查变化计数。Web 依赖 [clipboardchange](https://developer.mozilla.org/en-US/docs/Web/API/Clipboard/clipboardchange_event)，受焦点和权限限制，可能包含本页复制。浏览器缺少相应能力返回 `Absent(Unsupported)`，访问被拒返回 `Blocked`。

## 连接宿主

桌面入口另导入 `z23cc/nativebit/platform/services` 为 `@desktop` 和 `z23cc/nativebit/platform/services/links` 为 `@native`。每个应用上下文新建一条队列。下面的 `driver` 是窗口的 SceneDriver。

```moonbit
let bus = @desktop.Desktop::new(f => {
  driver.push_app_input(driver.root_scope(), f) |> ignore
})
let links = @native.links(bus)
```

在 `run_signal` 或 `run_signal_windows` 传 `services=h => bus.attach(h)`。在窗口挂载后使用服务。多窗口应用的 `post` 只收到一个无参闭包，没有窗口信息。先让一个仍存活的窗口通过 `push_app_input` 执行闭包，再由每次请求的 `done` 根据捕获的目标窗口分发结果。自管循环时，用 `let drain = ctx.attach_services(h => bus.attach(h))` 安装，在每轮 poll_dispatch 处理完输入并确认屏障后调用 `drain()`，没有窗口也能等到工作线程唤醒。上下文销毁时断开队列。每代最多 64 个待处理请求，包括已取消但尚未返回的请求。取出回执时立即释放名额，即使窗口随后丢弃闭包也不影响后续请求。

Web 入口导入 `z23cc/nativebit/platform/web_services/links` 为 `@web_links`。在 app.mjs 从 `./js/links.mjs` 导入 connectLinks，给 startApp 传 `setup: connectLinks`，打包时按引用加入模块。每次会话新建 `@services.Pump::new()` 并在清理时调用 `pump.close()`。用 `@web_links.links(pump, f => entry.post(_ => f()) |> ignore)` 连接 SignalWebEntry。仅在浏览器仍认可用户手势时打开，弹窗被拦截时返回 Blocked。

## 无副作用测试

`@links.fake((action, value) => log.push((action, value)))` 记录请求并立即答复。组件目录第 313 页 `system` 的四个按钮使用此替身，不会打开外部应用或改动文件。GitHub 托管的桌面测试会打开临时文件夹，定位并回收同一临时目录下的测试文件。Windows 另在临时目录所在卷的用户回收站设置中将容量调为 1 MiB，验证回收 20 MiB 文件及其所在文件夹时均返回错误，文件内容保持完整，随后恢复设置。目标应用、文件选中效果和手动恢复仍需人工确认。

## 启动、文件关联与再次打开

在项目根目录的 `nativebit.json` 中给格式 1 增加可选的 `launch` 和 `app`。构建不会安装或注册任何处理程序。

```json
{
  "format": 1,
  "app": {"name": "笔记", "identifier": "org.example.notes", "build": "42"},
  "launch": {
    "schemes": ["web+notes"],
    "types": [
      {"name": "Notes", "extensions": ["note"], "mime": "application/x-note"}
    ]
  }
}
```

桌面和 Web 的启动适配器都提供 `app_info()`，读取名称、版本、构建号、标识符和资源目录。默认用 `moon.mod` 的模块末段、版本、构建号 `"1"` 和由模块名转换的标识符。`nativebit run` 和打包使用同一份配置。macOS 包的 `Contents/Resources` 下有 `nativebit.info`，Windows 打包时如启用了图标、文件或更新则嵌在 EXE 中，其他 Windows 包和未打包运行时放在可执行文件旁。Web 接入 `connectLaunch` 后从页面读取信息，资源目录是页面所在目录的 URL。直接用 `moon run` 等方式绕过准备步骤时，缺少信息会返回 `Absent(NeedsPackage)`。

| 到达事件 | macOS | Windows | Web |
|---|---|---|---|
| Url | AppKit 的 openURLs | 注册命令的 --nb-url 参数 | 协议模板的 nb-url 参数 |
| Files | 同一次请求的文件路径 | 注册命令的 --nb-file 参数 | launchQueue 提供的文件句柄键 |
| Args | 参数和启动目录，单实例用 Unix 域套接字 | 参数和启动目录，单实例用本机命名管道 | 无 |
| Reopen | Dock 再次点击，布尔值表示当前有可见窗口 | 无 | 无 |

[Linux](linux.md#启动与关联) 从程序旁的 `nativebit.info` 读取应用信息，使用会话 D-Bus 转交 Args。无参数再次启动还会发出 Reopen。URL 和文件参数与 Windows 相同。

Linux 的系统保活使用 login1 的 `sleep` 阻止锁，也会阻止用户主动请求的睡眠。macOS 和 Windows 仅阻止空闲睡眠。

共享应用导入 `z23cc/nativebit/services/launch`，接收 `@services.Events[@launch.Arrival]`。桌面入口另导入 `z23cc/nativebit/platform/services/launch` 为 `@startup`。先选主，再创建宿主和窗口。将下例的 `run` 换成应用入口，向 `run_signal` 或 `run_signal_windows` 传递 `services=h => session.attach(h)`。在窗口挂载时订阅，用 `scope.on_cleanup((events.listen)(on_arrival))` 解除订阅。

```moonbit
match @startup.start(schemes=["web+notes"], single_instance="org.example.notes") {
  Ok(None) => ()
  Ok(Some(session)) => {
    defer session.close()
    run(session.events, services=h => session.attach(h))
  }
  Err(error) => report(error)
}
```

运行时的 schemes 应与清单一致，默认拒收所有 URL。首个参数为 `--nb-url` 或 `--nb-file` 时只接受紧随其后的单个值，缺失或多余的参数会使整条消息被丢弃，绝不会转成 Args。浏览器和系统交给应用的内容均为外部数据，框架不执行、不打开，应用仍须校验路由和路径。首次订阅会在当前 UI 线程立即取出积压事件，后续在 UI 轮次中分发。缓冲区最多 64 条、共 1 MiB，满时拒收新事件，在已收事件后报告一次 Overflow。监听多个窗口时先在应用层订阅一次，再分发给目标窗口。

省略 single_instance 时不创建锁、套接字或管道。指定同一用户内唯一的固定标识（1 至 40 个 ASCII 字母、数字、点、下划线或连字符）后，再次启动只转交参数和工作目录。主进程确认入队后，第二个进程收到 Ok(None) 并退出。超过约 3 秒或转交失败时记录错误并独立启动。确认丢失时两端可能都收到事件，应用应避免重复执行。确认表示已入内存队列，不保证进程崩溃后恢复。

`moon run` 可以测试参数、单实例及 Mac 的 Dock 再次打开。系统关联需要安装。macOS 包在 Info.plist 声明协议和文档类型。Windows 的 associations.reg 仅供用户检查后导入，作用于当前用户，引用打包时的绝对路径，移动程序后需重新生成。关联文件会出现在“打开方式”中。

Web 入口导入 `z23cc/nativebit/platform/web_services/launch` 并调用 `events(schemes=["web+notes"])`。在 app.mjs 从 `./js/launch.mjs` 导入 connectLaunch，传 `setup: connectLaunch`。支持相应能力的浏览器安装应用后读取 app.webmanifest，仅为 web+ 后接小写字母的协议生成处理程序。普通页面仅解析 `./index.html?nb-url=%s` 模板。Files 中的键通过 startApp 返回对象的 takeLaunchFile(key) 一次性取出 FileSystemFileHandle，最多保留 4096 个未取句柄，关闭时释放。需在安全上下文中按浏览器要求提供安装图标并获得用户同意。

## 站内历史与离开确认

每个窗口创建一个历史。共享代码导入 `z23cc/nativebit/services/history`。位置含路径、查询和片段，如 `/orders/42?sort=date#paid`。读 `h.current()`，在 `scope.effect` 里读即可监听变化。`h.push(path)` 新增一项并清除前进分支，`h.replace(path)` 替换当前项。写入只接受以单个斜杠开头的站内路径。完整 URL、反斜杠、控制字符和路径中的点段都被拒绝。被拒绝或触发浏览器限频时返回 false，不改位置。

- 原生用 `@history.memory(scope, initial=restored)`，省略时从 `/` 开始。内存保留最近 1,000 项。跨进程只需在应用的恢复数据中保存当前位置。
- Web 导入 `z23cc/nativebit/platform/web_services/history` 为 `@web`，挂载时调用 `@web.history(scope, leave~)`。地址栏优先于保存的位置。在 app.mjs 中从 `./js/history.mjs` 导入 `connectHistory`，传 `setup: connectHistory`。若还接收启动事件，传 `setup: ctx => connectHistory(ctx, { setup: connectLaunch })`。
- 在路由页自己的作用域调用 `@web.page_head(page_scope, "收件箱", canonical="/inbox", description="邮件", keywords="收件箱", robots="noindex", language="zh")`。地址是同源的规范网址，不跳转；无效或跨源时返回 false 且不改页面。标题、简介、网址也写入 Open Graph。每项取最后挂载的非空文本，作用域释放时恢复上一页。
- 站点更新：把应用自己注册的 ServiceWorkerRegistration 传给 `connectHistory(ctx, {registration})`，在应用根作用域调用 `@web.on_update(scope, waiting)`。有等待中的新版时调用 waiting（可能在注册时立即调用），不支持或重复监听返回 false。用户同意后调用 `@web.take_update()`，版本失效或重复请求返回 false。工作线程用 `self.addEventListener("message", e => { if (e.data === "nb:activate") e.waitUntil(self.skipWaiting()) })` 响应。仅请求的标签页在该版本接管后刷新一次。释放作用域取消监听和待刷新请求。
- 子目录部署时，在入口页的其他资源前写 `<base href="/app/">`。适配器读取时去掉此前缀，写入时补回，前缀外读为 `/`。也可在 setup 中传 `base: "/app/"` 指定历史前缀。未指定时依次采用文档 base 和入口所在目录。打包和本地服务对引用此适配器且未声明 base 的入口补上根目录 `/`。部署服务器须把子目录内找不到的文档导航送回入口页，静态资源仍按文件提供并保留 404。

已有 `launch.events` 时，窗口挂载后先用 `h.launch(events, handle)` 接收启动事件。`handle` 接收原来的 `Arrival`，把认可的协议映射为站内路径并返回 Some，文件等其他事件照旧处理后返回 None。冷启动的 URL 替换当前位置，运行中的 URL 新增一项。没有冷启动 URL 时，回调收到一次 `Url(h.current())`。外部链接仍使用 `links.open_url`。

给 `Ui::nav_stack` 的 pages 传 `() => decode(h.current())`，返回回调传 `ids => h.back(parent=encode(ids))`，编解码由应用提供。若前项与目标父页不符或直接从深链接进入，返回会替换成父页。普通历史按钮用 `h.back()`、`h.forward()`。网页上等待位置变化后再更新界面。

共享绑定 `let leave = @history.Leave::new(() => buffer.is_dirty(), confirm)`。原生入口传 `on_close=() => leave.allow()`，脏时由 confirm 决定是否允许关闭或退出，也可以返回 false 并打开保存对话框。Web 只在脏时监听 `beforeunload`，保存和销毁时解绑。刷新、关页或离开文档时是否显示提示由浏览器决定，通常要求先有用户操作。站内切页不会触发此事件。

## 安全区与键盘边距

共享层导入 `z23cc/nativebit/services/insets`：`Source::watch` 给每个窗口一组信号，值是手机盖住页面的部分，单位为点：上、右、下、左的安全区和盖住画布的软件键盘高度。值只在变化时发布，应用按键盘高度给页面留出底部空间即可。测试可以直接向 `Source` 发布快照，目录 313 演示了模拟键盘。

Web 入口在 app.mjs 的 setup 里加入 `./js/insets.mjs` 的 `connectInsets`，MoonBit 侧用 `z23cc/nativebit/platform/web_services/insets` 的 `source()` 取共享源。安全区通过隐藏元素的计算样式读 `env(safe-area-inset-*)`，只有与画布重叠的部分算数；键盘高度由 `visualViewport` 与布局视口的差得到，缩放比例偏离 1 时按捏合缩放处理而不报键盘。没有 `visualViewport` 时键盘为 0。页面要报出非零安全区，viewport 元标签必须带 `viewport-fit=cover`，例如 `width=device-width, initial-scale=1, viewport-fit=cover`；不写时浏览器不把刘海区域交给页面，读到的恒为 0。事件只唤醒宿主，每帧最多读一次，不轮询。桌面宿主不提供这组值，纯包给出的恒为 0，快照里的桌面应用直接用 `Snapshot::zero()` 建源。

## 系统通知和应用图标

共享层分别导入 `z23cc/nativebit/services/notify` 和 `services/indicators`。目录 313 用 `@notify.fake` 和 `@indicators.fake` 演示，不接触系统。

| 功能 | macOS | Windows | Web |
|---|---|---|---|
| 通知和权限 | .app 内的 UNUserNotificationCenter | 安装后用 WinRT Toast，权限由系统设置决定 | 安全上下文的 Notification 和活动的 Service Worker |
| 点击与按钮 | 委托，支持文字回复 | 协议激活，无回复 | notificationclick，按钮受 maxActions 限制，无回复 |
| 角标 | Dock 数字 | 任务栏覆盖图标，超过 99 显示 99+ | 有 Badging API 时可用，显示取决于安装状态 |
| 进度和请求注意 | Dock 进度条、图标跳动 | 任务栏进度条、闪烁 | 不支持 |

`(notes.permission.call)(Read, done)` 只查询。仅显式传入 Request 才请求授权，Web 须在用户手势中调用。Windows 的 Request 只读系统开关。结果为 Undecided、Granted 或 Denied。发送前也会查询，未授权时原样返回权限状态，不弹窗。Granted 表示系统已接受提交，不保证用户看见。用 `notes.replies is Available` 判断能否添加 Reply。

```moonbit
(notes.show.call)({
  id: "sync-1", title: "同步完成", body: "已保存",
  actions: [Button("view", "查看")],
}, done) |> ignore
```

ID 和动作键为 1 到 64 个 ASCII 字母、数字或 `._-`，同一通知中键不得重复。标题、正文、动作标签分别最多 128、1024、48 个 UTF-16 单元，均为纯文本，仅正文可空。最多两个动作。每次会话最多保留 32 个 ID，同 ID 替换。点击后仍计入，调用 `(notes.withdraw.call)(One("sync-1"), done)` 或传 All 释放。一次只处理一个请求，重叠或超额返回 Busy。取消只放弃回调，关闭会撤回本会话的通知并停止回调。异常退出可能留下通知。

点击通过启动队列到达，匹配 Arrival 的新增分支 `Notification(Click(id))`、`Notification(Action(id, key))` 或 `Notification(Reply(id, key, text))`，穷举匹配的应用需补上该分支。回复最多 4096 个 UTF-16 单元。协议、网页参数和回复均可来自外部，不能据此授权或执行命令。声明过的协议保留 `nb-toast/ID[/动作键]` 路径。

桌面入口分别导入 `platform/services` 为 @desktop、`platform/services/notify` 为 @native_notify。在上节取得 session 后、启动宿主前创建一次。应用级回调在 UI 线程执行，在回调内再路由到存活的窗口。

```moonbit
let bus = @desktop.Desktop::new(f => f())
let notes = @native_notify.notifications(bus, aumid="org.example.notes", scheme="web+notes")
let services = h => {
  let (arrive, end) = session.attach(h)
  let (drain, stop) = bus.attach(h)
  (() => { drain(); arrive() }, () => { (notes.close)(); stop(); end() })
}
```

将 services 传给宿主入口。macOS 由应用独占通知中心委托和分类。裸可执行文件（包括 moon run）返回 Absent(NeedsPackage)。Windows 缺少下列安装条件也返回 NeedsPackage。安装程序须在当前用户的开始菜单 Programs 目录提供 `<AppUserModelID>.lnk`，目标是本程序，属性包含同一 AppUserModelID 和占位 ToastActivatorCLSID。另须注册与 launch.start 一致的协议，命令为 `"程序绝对路径" --nb-url "%1"`。常规构建和运行都不会写快捷方式或注册表。要回到原进程需启用单实例。旧系统无法保存完整标签时拒绝发送，不截断 ID。

### 静音、历史和免打扰

需要这些能力时用 `@native_notify.center(bus, aumid~, scheme~)` 创建一个中心，Web 用 `platform/web_services/notify` 的 `center()`。`let notes = center.notifications` 取得上述接口。所有操作共用一次请求和同一组 ID。

- `(center.silent.call)(notice, done)` 只让本条通知静音。Windows 和 Web 显式要求静音，macOS 原本就不指定声音。Linux 向桌面通知服务传 suppress-sound 提示，是否遵守取决于服务。只有门户或浏览器没有静音功能时返回 `Absent(Unsupported)`。
- `(center.delivered.call)((), done)` 返回系统仍列出的本应用通知 ID，包括上次会话遗留的通知。结果为空表示查询成功。用 `(center.clear_history.call)((), done)` 在退出账号时清理历史。macOS 清空本应用的待发和已送达通知，Windows 清理当前 AppUserModelID 的 NativeBit 组，Web 清理当前注册下的 `nb:` 标签。Linux 未提供跨会话枚举和清理，返回 `Absent(Unsupported)`。普通的 `withdraw(All)` 继续只撤回本次会话。
- `(center.interruptions.call)((), done)` 查询系统是否允许打扰。false 表示当前应静默，与通知授权分开。Windows 读取 Shell 状态，Linux 查询通知服务的 Inhibited 属性。macOS 12 起要求应用已有 NSFocusStatusUsageDescription 和专注状态授权，此调用不会申请权限。Web 和无法获知状态的桌面返回 `Absent(Unsupported)`。

Windows 开发时可显式调用 `@native_notify.register_development(bus, "notes")` 取得中心。仅接收 1 到 100 位 ASCII 字母、数字或 `._-`。在当前用户的开始菜单创建 `NativeBit.Dev.notes.lnk`，不覆盖同名项，不注册协议，不支持按钮和点击回调。退出前调用 `(center.notifications.close)()` 删除本次创建的快捷方式。崩溃后遗留的快捷方式会使下次注册返回 Busy，确认归属后可手动删除。其他桌面返回 `Absent(Unsupported)`。

Web 入口使用 `platform/web_services/notify` 的 notifications() 和上节的 events()。显式注册 `./notify-worker.mjs` 并等待 navigator.serviceWorker.ready，已有工作线程的应用应把点击处理并入现有脚本。由 `./js/notify.mjs` 导入 connectNotifications，传 `setup: ctx => connectNotifications(ctx, registration)`，其中已包含 connectLaunch。点击会聚焦现有 index.html 或打开 `index.html?nb-notice=…`。

进度和请求注意无须通知授权。macOS 角标是否显示取决于系统通知设置中该应用的“标记”开关。显式调用 Request 时会一并请求提醒和角标权限。桌面在 services 钩子中用 `platform/services/indicators` 的 `indicators(h)` 创建，多窗口的 Windows 应指定 window，窗口显示后再调用。Web 由 `./js/indicators.mjs` 导入 connectIndicators，传 `setup: connectIndicators`，再调用 `platform/web_services/indicators` 的 indicators()。badge 接受非负数，0 清除。progress 接受 Some(0) 到 Some(100)，None 清除。attention 传 true 请求，false 取消。每个应用创建一份，宿主销毁前调用 close 清除。

## 读屏状态与节点动作

下节的窗口偏好另有只读值 `prefs.screen_reader.get()`。macOS 跟随 VoiceOver，Windows 读取 `SPI_GETSCREENREADER`，Linux 订阅会话总线的 `org.a11y.Status.ScreenReaderEnabled`。系统报告开启或关闭时分别为 `Some(true)` 和 `Some(false)`。Web、尚无初值或系统不提供状态时为 `None`。第三方读屏器可能不更新系统标志。始终提供无障碍信息，勿按此值隐藏操作。测试用 `source.publish_reader(Some(true))`。

给节点注册一次动作列表，名称取自应用译文。例如：

```moonbit
driver.on_ax_actions(row, () => [
  @signal.AxAction::new(1UL, pin_label(), pin),
  @signal.AxAction::new(2UL, archive_label(), archive),
]) |> ignore
```

同一节点内用固定编号表示同一动作，排序和翻译可变。超过 16 项、名称为空或编号重复时整组不发布。执行时再次检查节点、记录和动作，已撤销的请求不能触发替代动作。看板卡片以目标列和位置命名上移、下移和移入下一列的操作。

macOS 显示为 VoiceOver 自定操作。Windows 的 [UIA Invoke](https://learn.microsoft.com/en-us/windows/win32/winauto/uiauto-implementinginvoke) 每个控件只提供一个操作，因此将每项发布为可单独导航并调用的子按钮。Linux 使用带 AT-SPI Action 的按钮，Web 将同级按钮放在控件之后，以免浏览器合并控件内部的语义。这些按钮不增加 Tab 停靠点。

注册 `on_keys` 或 `on_action` 的本地按键后调用一次 `ui.expose_shortcuts(node)`。它从绑定中读取可表示的单个组合键，响应改绑，禁用时不发布。快捷键与控件名称分开，分别对应 AXKeyShortcuts、UIA AcceleratorKey、[GTK KeyShortcuts](https://docs.gtk.org/gtk4/enum.AccessibleProperty.html) 对应的 AT-SPI 键绑定和 Web 的 `aria-keyshortcuts`。不推断应用级多段序列。

## 窗口偏好

导入 `z23cc/nativebit/services/settings`。每个宿主提供一个 `Source`，用 `source.snapshot()` 读取当前值，`source.changes()` 只发送变化后的完整快照。每个窗口挂载时调用一次 `let prefs = source.watch(sc)`，作用域销毁时自动退订。下列七个只读信号同时更新，应用自己决定哪些跟随系统。

- `languages` 按偏好顺序排列的语言标签，`region` 是地区代码，未知时为空。可将语言列表交给 [Texts::preferred](language.md)。
- `first_day` 从周一的 1 到周日的 7。`hour24` 表示使用 24 小时制。
- `text_scale` 为正文相对默认大小的倍数，不含屏幕像素倍率。`reduced_motion` 和 `increased_contrast` 分别表示减少动态效果和增强对比度。

度量单位另用 `source.units(sc)` 读取，得到一个随系统变化的 `Memo[Units]`：`measure` 是 `Metric`、`Us` 或 `Uk`，`temperature` 是 `Celsius` 或 `Fahrenheit`。macOS 两项都读系统设置。Windows 只有公制和美制，没有温度设置，英国地区的公制报告为 `Uk`。Linux 读 `LC_MEASUREMENT`，温度跟着它走。系统没有给出的一项按地区的习惯（CLDR）推断，Web 两项都是推断。测试用 `source.publish_units(Some(Us), None)`。

另有 `overlay_scrollbars`，表示系统只在滚动时显示滚动条。macOS 读取“显示滚动条”，Windows 读取“自动隐藏滚动条”，Linux 读取 GTK 的 `gtk-overlay-scrolling`。Web 为 `None`。跟随系统时这样写：

```moonbit
ui.scroll_area(sc, parent, 20UL, height=240.0,
  auto_hide=() => prefs.overlay_scrollbars.get().unwrap_or(true)) |> ignore
```

`Ui::scrollbar` 的 `auto_hide` 用法相同。测试用 `source.publish_scrollbars(Some(false))`。

桌面入口导入 `z23cc/nativebit/platform/services/settings` 为 `@native_settings`。主线程上用 `@native_settings.Session::new()` 读取偏好，成功时传 `services=h => session.attach(h)` 给 `run_signal` 或 `run_signal_windows`，窗口使用 `session.source`。宿主收到设置通知或重回前台时再读。macOS 按系统正文字号估算文字比例，Windows 读取文字缩放设置。

Web 入口导入 `z23cc/nativebit/platform/web_services/settings` 为 `@web_settings`，在 app.mjs 从 `./js/settings.mjs` 导入 `connectSettings`，向 startApp 传 `setup: connectSettings`。用 `@web_settings.source()` 获取来源。地区、周首日和时制来自浏览器的 Intl 格式环境；若不支持周信息，按常用地区估算，缺省周一。文字大小用 CSS medium 相对 16px 估算，高对比度也包括强制颜色模式。

初始化返回 None 时可使用应用默认值。组件目录的 System 页使用 `@settings.Source::new(initial)` 和 `source.publish(next)` 模拟偏好切换，不会修改系统。

## 字符串与密钥

`signal_persist` 保存整份界面状态，`services/store` 按名称保存少量普通文本。桌面用 `platform/services/store` 的 `open(应用私有数据目录)` 打开已有目录内的 nativebit-store.json，先写同目录临时文件再替换。Web 使用 `platform/web_services/store` 的 `open()`，从 `./js/store.mjs` 导入 connectStore，传 `setup: ctx => connectStore(ctx, "org.example.notes")`，同源窗口通过 storage 事件同步。

每个应用打开一次，所有窗口共享。调用 get、names 同步读取，set、remove、clear 串行保存，成功后才更新 `store.watch(scope, name)` 返回的信号。最多 256 项，序列化后不超过 64 KiB，名称 1 至 128、值 0 至 32767 个 UTF-16 单元，不能含 NUL。超额报 Limit，空间不足报 DiskFull，关闭后报 Closed。文件损坏时保留带 .broken. 后缀的副本，从空表开始，recovered 为 Some(BrokenFile)。多进程或多标签同时写入时最后一次完整保存生效。

桌面用 `platform/services/secrets` 的 `secrets("org.example.notes")`，按应用服务名和键访问钥匙串或 Windows 凭据管理器。两种名称均限 1 至 64 个 ASCII 字母、数字或 `._-`。用 `(vault.set.call)((name, @secrets.Secret::new(bytes)), done)` 写入最多 2560 字节。get 缺失返回 Ok(None)，只在需要时调用 reveal()，remove 可重复。调用同步完成，系统可能要求解锁。Failure 新增 Locked、Refused 和 Cancelled。Web 无等价的安全存储，返回 Unsupported。测试用 `@store.fake()` 和仅记录键名的 `@secrets.fake(record)`。

## 设备状态

共享代码导入 `services/machine`。桌面入口导入 `platform/services/machine` 为 `@device`，每个应用创建一个 `let source = @device.source()`，把 `services=h => @device.attach(source, h)` 交给运行器。首次接入时读现状并安装观察者，退出时停止。每个窗口通过 `let view = source.watch(scope)` 读取 `session`、`power`、`network`、`layout` 四个 Memo，未取得或不支持的值为 `None`。回调不在系统通知里执行。`scope.on_cleanup((source.events().listen)(on_event))` 按顺序接收睡眠、唤醒、屏幕和会话切换。每次最多积压 256 条，溢出或系统读取失败报告 `Unavailable`。macOS 的会话事件指用户切换，Windows 还报告锁屏。

`power.on_battery` 表示正由电池供电，台式机没有电池或电量未知时 `percent` 为 `None`。网络在线不保证服务器可达，费用和流量限制未知时为 `None`。`layout.printed('A')` 以美式键盘字母、数字的位置查询无修饰字符，例如法语 AZERTY 会得到 `q`。Windows 用布局标识和本地化语言名。

`source.keep_awake(scope, Display, "正在演示")` 或 `System` 成功时返回租约。`lease.state.get()` 读取状态，`(lease.release)()`、作用域销毁或服务关闭均能释放。Web 入口把 `./js/machine.mjs` 的 `connectMachine` 交给 `startApp` 的扩展钩子，使用 `platform/web_services/machine` 的 `source()`。Web 仅报告网络及浏览器允许读取的键位（不提供标识和名称），系统休眠事件与电源不可用。只可请求屏幕防休眠，状态从 `Pending` 到 `Held` 或 `Denied`，页面隐藏时为 `Suspended`，再次显示时重试。页面隐藏不算系统休眠。

### 强调色、内存压力与退出

用 `source.accent()` 读取 0xRRGGBB，没有值时用应用配色。`scope.on_cleanup((source.changes().listen)(changed))` 订阅 `Accent(rgb)`、`MemoryPressure(critical~)` 和 macOS 的 `SpaceChanged`。macOS 读取控件强调色，Windows 读取 DWM 颜色，Linux 先读 GTK 主题，桌面门户提供强调色时优先采用。内存压力来自 macOS 调度源、Windows 低内存通知和 GLib 内存监视器。Windows 只报告警告，Linux 需要桌面提供监视服务。Web 不提供这些系统状态。

在退出投票中读 `source.quit_reason()`。普通退出为 `Interactive`，macOS 可以报告 `Logout`、`Shutdown` 和 `Restart`，Windows 可识别注销，其他关机或重启请求合为 `SessionEnd`。Linux 门户只报告会话结束。未接入时为 `None`。在桌面事件处理中调用 `@device.restart(manager, failed=on_error)`，若可执行文件不存在，返回 false 并保留窗口。返回值表示是否开始投票。所有窗口同意并正常结束后，释放单实例服务，以原可执行文件无参数启动新进程。新进程启动失败时调用 on_error，原窗口已关闭。

在 nativebit.json 设置 `"launch": {"folders": true}`，打包时给 Finder 声明 public.folder，给 Windows 的 associations.reg 增加文件夹右键命令，给 Linux 的桌面入口声明 inode/directory。安装后按打开文件的路径接收文件夹。Web 没有这项关联。

macOS 的 `@device.find_text()`、`@device.set_find_text(text)` 读写独立的查找剪贴板，最多 65536 个 UTF-16 单元。`@device.characters()` 打开字符检视器。其他桌面返回 `Absent(Unsupported)`。

## 全局快捷键与登录启动

`source.double_tap(scope, id, Control)` 在系统双击时间内单独按下并松开两次同一种修饰键，第二次松开时发出一次 `Shortcut(id)`。可选 `Shift`、`Control`、`Alt`（⌥）或 `Meta`（⌘、Windows 键）。其他按键、鼠标按下、按住过久都会取消。与普通快捷键共享 id，释放函数或作用域销毁时注销。系统仍会收到原按键。

macOS 用被动事件监听，未获“输入监控”授权返回 `Failure(Blocked)`，不弹授权框。Windows 在注册期间使用低级键盘和鼠标钩子。Linux 需要 X11 和 XInput 2，Wayland 和 Web 返回 `Failure(Absent(Unsupported))`。宿主只识别修饰键，其他按键仅中断匹配，不向应用转发键值。

`source.shortcut_hold(scope, id, chord, edge)` 除原来的 Shortcut 事件外，还用 true 和 false 通知按下和松开。注销、停用会话、睡眠或事件丢失时结束按住状态。Windows 只在注册键按下后每 16 毫秒检查该键，极快的松开再按可能合并。Linux 只支持 X11。

桌面服务接入后，调用 `source.shortcut(scope, id, chord)` 注册菜单和命令使用的组合键。除 F1 至 F12，必须带修饰键。占用返回 `Taken`，缺修饰键返回 `NeedsModifier`。成功返回提前释放函数，作用域销毁或服务关闭也会注销。按键通过 `source.events()` 的新增分支 `Shortcut(id)` 发送。字符按注册时的键盘布局定位，切换布局后可重新注册。

`source.login(Read)` 只读，返回 Off、On、NeedsApproval 或 Unavailable。仅在用户选择后调用 Set(true) 或 Set(false)。OpenSettings 打开系统设置，返回后再读一次。macOS 13 起使用应用包的 SMAppService，裸程序不可用。Windows 读取当前用户 Run 项，值为加引号的程序绝对路径，需稳定安装路径，不覆盖同名的其他程序。状态只表示注册结果，不保证系统允许启动。Linux 上全局快捷键要求 X11。登录项位于 `$XDG_CONFIG_HOME/autostart/<应用标识>.desktop`，缺省配置目录为 `~/.config`。只管理由本程序写入且路径匹配的文件。其他程序的同名项和 OpenSettings 返回 Unavailable。Web 不支持这两项。

## 托盘与图标窗口

每个应用创建一个 `services/tray` 的 `Source::new()`，在 services 钩子中调用 `platform/services/tray` 的 `attach(source, h)`。无窗口时用 `manager.hold()` 保持运行，退出前调用它返回的函数。接入后 `source.show(scope, icon, on_event)` 返回一个 Item，`(item.update)(icon)` 原位更新，`(item.remove)()`、作用域销毁或服务关闭都会移除。

图标使用不超过 512 像素的正方形 `@engine.PixelBuffer`，提示文字最多 127 个 UTF-16 单元。macOS 支持 template 蒙版和图标旁的 title。Windows 按任务栏 DPI 取小图标尺寸。菜单复用 `MenuRow`，可用 `standard_menu` 配合 `Ui::menu_word` 生成退出、隐藏和全部显示。右键打开，已打开的菜单保持原样，选择时收到 `Pick(id)`。Windows 隐藏和全部显示对应最小化和还原。

`Click(rect)` 和 `Secondary(rect)` 与 `Restore` 同坐标，macOS 用点，Windows 用像素。找到 bounds 与图标相交的显示器，靠上时用图标底边作窗口顶边，靠下时用顶边减窗口高度，再用 Restore 将窗口限制在工作区。Windows 的 WindowSetting 新增 `Taskbar(false)` 隐藏任务栏按钮。带系统标题栏的窗口会改用较小的工具窗口标题栏，建议配合无边框窗口使用。

Linux 通过 StatusNotifierItem 接收点击位置，桌面未给出图标大小，按点定位。X11 可以用 Restore 移动窗口，Wayland 由合成器安排位置。详见 [Linux 桌面](linux.md)。

菜单栏应用把 nativebit.json 的 `app.accessory` 设为 true，macOS 包写入 LSUIElement。开发运行时在 services 中显式调用 `accessory(h)`。这类应用不显示 Dock 图标，也不进入 Cmd+Tab 列表。

## 启动菜单与最近文档

先接入 launch，在桌面 services 钩子内由 `platform/services/recents` 的 `recents(h)` 取得端口。`tasks(rows)` 接收 MenuRow 数组，空数组清除菜单。macOS 用作 Dock 菜单，Windows 跳转列表只接受可用的一级普通动作，标题只作显示。应用需有稳定安装路径。`Arrival` 新增 `Task(UInt32)`，Windows 启动参数保留 `--nb-task 正整数`，冷启动与单实例转发均按同一规则解析。应用仅处理已知且当前可用的任务编号。

`add(path)` 报告已打开文档的绝对路径，`clear()` 清除当前应用的最近记录，Windows 同时清除该应用的常用记录。是否显示由系统隐私设置决定。按前文注册文档关联，打开时仍接收 Files。目录页只用替身。

## 系统面板

桌面端将已连接的服务队列和窗口传给 `platform/services/panels`。请求从 UI 线程发起，回调沿用队列的生命周期。

```moonbit
let panels : @native.Panels = { bus, app: h, window: id }
let pick = panels.pick()
ui.color_picker(sc, parent, key, "Accent", picker, pick?) |> ignore
```

| 入口 | macOS | Windows | Web |
| --- | --- | --- | --- |
| `pick()` | NSColorSampler | 无 | EyeDropper |
| `share()` | NSSharingServicePicker | 系统分享面板 | navigator.share |
| `preview()` | Quick Look | 无 | 无 |
| `message()` | NSAlert 窗口表单 | TaskDialogIndirect | 用 `Ui::alert_dialog` |

无需打包。取色不可用时省略按钮，取消时保持原色。分享参数为 `(Text(text) | Url(url) | Files(paths), rect)`，锚点为窗口内的逻辑坐标，仅 macOS 使用。桌面文件传绝对路径，最多 64 项。`Submitted` 只表示已提交。快速查看用 `Show(paths, index)`，前后翻页时重发当前下标，退出时传 `Close`。消息框指定样式和 1 到 3 个按钮，默认、取消和返回值都是从零开始的下标，Esc 返回取消按钮。响铃见 `@sound.Audio::alert`。

Web 在安全上下文中接入 `./js/panels.mjs` 的 `connectPanels(ctx, resolveFile)`，从用户手势调用 `platform/web_services/panels` 的 `pick()` 或 `share()`。文件以应用的键传递，由 `resolveFile(key)` 同步返回浏览器的 File。测试可给 `services/panels` 的同名操作传 `fake` 或 `None` 模拟结果或不支持。

## 子进程

桌面应用用 `platform/services/process` 的 `processes(bus)` 取得
`services/process.Port`，Web 用 `unsupported()`，启动返回 `Err(Unsupported)`。
调用 `port.spawn(scope, program, args, receive, max_bytes~, cwd?, env?)`。
传可执行文件的绝对路径。参数逐项传递，不经 shell，允许空参数。Windows 拒绝启动 .bat 和 .cmd 文件。
省略工作目录或环境时继承应用的值。指定 `env` 会替换整个环境。
字段不可含 NUL，单项最多 32767 个 UTF-16 单元。

启动成功受理后返回 `Ok(child)`。在应用线程上依次收到 `Stdout` 和 `Stderr`
字节块（每块最多 64 KiB，可跨字符）。回调返回后才取下一块，消费慢会让管道暂停。
两个流共用字节上限，超限时只交付限额内的部分，终止进程树并报告 `Limit`。
正常结束在输出排空后报告 `Exited(code)`，启动或读取出错报告 `Failed`。

`child.write(bytes)` 一次接受 1 到 65536 字节，返回是否入队，等 `Writable`
再写。写入失败收到 `InputClosed`。`child.close_stdin()` 在已接受的输入写完后关闭管道。
`child.kill()` 终止进程树，仍会收到结束事件。作用域或桌面服务关闭时终止并取消回调。
macOS 和 Linux 使用独立进程组（信号退出码为负信号值），Windows 使用作业对象。
主进程退出时一并清理仍在组内的后代。主动脱离进程组的程序不受此约束。

## 查词

macOS 按系统的「查询与数据检测器」设置处理用力点按或三指轻点，也可在可选文本和普通输入框的右键菜单选 Look Up。命中选区时查选中文字，否则查指针下的词。弹窗使用该处的字体，查询不会改变选区。密码框不提供查词，其他平台不加菜单项。

### 游戏手柄

从 `services/gamepad` 调用 `listen(driver, work, scope, port, notify)`。桌面端将宿主句柄交给 `platform/services/gamepad.gamepad(app)`，Web 从 `./js/gamepad.mjs` 导入 `connectGamepad` 作为 `startApp` 的 setup，使用 `platform/web_services/gamepad.gamepad()`。每个前台窗口绑定一次。失焦断开并停止振动，重新聚焦时重新发现。没有连接时靠系统设备通知唤醒。

最多四个标准手柄。按钮按浏览器标准排列（A、B、X、Y、肩键、扳机、选择、开始、摇杆按键、上下左右、主页），范围 0–1。轴按左 X、左 Y、右 X、右 Y 排列，向下为正，默认逐轴去掉 ±0.15 后线性映射到 ±1。每帧一次 State，另发连接、断开和按钮变化。macOS 用 GCController，Windows 选 XInput 以便读取按键队列，设备名只有槽号，不含厂商。每帧每个手柄最多处理 64 条边沿。Web 监听 gamepadrawinputchanged，只有快照的浏览器可能漏掉帧间短按。

`navigation=true` 时上下或左右移到前后焦点，A 发空格。支持振动时 `port.rumble(slot, low, high)` 请求约 200 毫秒的反馈，双零停止，返回值只表示已提交。

## 系统搜索

只索引允许公开的项目。标题、正文、关键词和缩略图会离开应用，出现在系统搜索中，应用应逐项决定是否提交。macOS 用 `platform/services/search.search(bus)` 取得操作端口，向 `call` 传入 `services/search` 的 `Index(items)`、`Delete(ids)` 或 `DeleteGroup(group)`。同一 id 覆盖旧记录。每项的 `expires` 是可选的绝对 Unix 秒数。按账号分组，退出登录时用 `DeleteGroup` 清除该组并检查回调结果。

每次最多 1,000 项。id 和 group 不可为空，分别最多 512 字节。标题最多 1 KiB，正文 64 KiB，缩略图 256 KiB。字符串按 UTF-8 计，越界时整批返回 `Invalid`。没有包标识或系统禁用索引时返回 `Unsupported`。Windows Search 面向文件和协议处理程序，没有等价的应用私有条目与激活回调。Windows、Linux 和 Web 可用 `services/search.unsupported()`。

在创建窗口之前调用 `launch.start`，按启动事件的接入方式监听 `Arrival.Search(id)`，即使应用此前没有运行，队列也保留该事件直到第一次监听。打开前按当前账号重新检查访问权限。

Linux 手柄使用 evdev。仅活动窗口监听时读取有 BTN_GAMEPAD 的设备，权限不足的设备不显示。按键按位置映射，摇杆死区由共享层应用一次。震动需可写且支持 FF_RUMBLE。实体手柄和震动未实测。

### 设备时钟和绝对期限

在现有 `services/settings` 的 `source` 上调用 `source.clock(scope)`，从同一个
`Memo[Clock]` 读取 `revision`、IANA 时区名 `zone` 和用户短日期格式
`short_date_pattern`。不能取得的值为 `None`。macOS 返回 NSDateFormatter
的短日期模式，Windows 返回含用户覆盖的 LOCALE_SSHORTDATE；两者语法不同，
不能直接互换。Windows 用系统 ICU 把 Windows 区名映射到代表性的 IANA 区名。
Linux 根据 /etc/localtime 的链接读系统名，若只复制了数据文件则没有名称。
Linux 和浏览器不提供用户短日期模式。

`source.deadline(scope, driver, due_ms, now_ms=read_wall_clock, fire)`
以 Unix 毫秒安排一次回调。由应用提供当前墙钟，不能传帧时间。系统调钟、
时区或日期模式改变、桌面窗口重新激活（macOS、Windows）后重新计算剩余时间。
浏览器在焦点或可见性等设置事件上比较墙钟与单调钟，偏差超过 250 毫秒才报告调钟。
Linux 用 timerfd 检测跳变，监听 localtime 替换。无空闲轮询。期限已过时在
下一次图更新或计时器回调中执行一次，窗口隐藏时遵守窗口计时器的暂停规则。
销毁作用域即取消。夏令时换挡不改变 Unix 时间，固定的本地会议时刻应先按
[时区规则](language.md#指定时区)处理缺口和重复的小时。
