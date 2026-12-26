# 在布局中显示网页

[文档目录](README.md) · [宿主视图](host-views.md) · [组件对照表](parity.md)

`@signal.WebPage` 把一个主文档交给 macOS 的 WKWebView、Windows 的 WebView2、Linux 的 WebKitGTK 或浏览器的沙箱 iframe。目录第 310 页（`web-page`）展示带图片的离线天气报告。macOS 交互模式使用 WKWebView，离屏快照用相同的图片和数据绘制，不启动网页进程。

## 先选能力，再创建视图

先按[宿主视图](host-views.md)的步骤在窗口安装 `views`。为每个叶节点单独创建作用域和适配器。macOS、Windows 和 Linux 可在挂载时这样做。

```moonbit
let sc = root.scope().child()
let port = win.web_port(sc)
let page = @signal.WebPage::new(
  sc, port,
  allow=(url, _) => url == "https://example.org/help",
  private_mode=true,
).unwrap()
views.host_view(
  sc, root, 10UL, page.factory(), label="帮助",
  layout=@engine.LayoutStyle::default().with_w(Pt(360)).with_h(Pt(240)),
  radius=12,
) |> ignore
page.load("https://example.org/help") |> ignore
```

创建前可读 `port.capabilities`。应用要求控制后续导航时，应先检查 `controls_navigation`。要求消息或临时会话而宿主不支持时，`new` 会返回 `Err(Unsupported)`，不会退回到权限不同的页面。Linux 缺少 WebKitGTK 6.0 时，挂载后 `views.state(id)` 为 `Failed(Unsupported)`，页面保留占位。macOS 只在需要时加载 WebKit。默认使用应用的网站数据，`private_mode=true` 使用单独的非持久会话。

| 能力 | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- |
| `controls_navigation` | 提交前检查主文档 | 逐跳询问，未获许可的提交不展示 | 逐跳询问，核对响应和提交 | 只检查应用指定的首地址 |
| `reports_blocked_actions` | 报告被拒的弹窗、下载和外部协议 | 同 macOS | 同 macOS | 无法收到页内拒绝通知 |
| `document_messages` | 可显式开启 | 不支持 | 不支持 | 不支持 |
| `history` | 可后退和前进 | 同 macOS | 同 macOS | 不支持 |
| `private_mode` | 可使用临时会话 | 独立的 InPrivate 会话 | 独立的临时会话 | 不支持 |
| `scripts_off` | `scripts=false` 时页面不运行脚本 | 同 macOS | 同 macOS | 同 macOS |
| `history_swipe` | `swipe=true` 时可轻扫后退和前进 | 同 macOS | 同 macOS | 不支持 |
| `downloads` | 用 `on_download` 接收下载 | 同 macOS | 同 macOS | 不支持，沙箱拦下所有下载 |

- `scripts=false` 只关闭网页和子框架自己的脚本，地址核对、遮挡和读屏照常工作。没有脚本就没有消息通道，所以不能与 `messages=true` 同时使用。
- 自己实现 `WebPort` 或穷尽匹配的应用要跟着改：`WebPage::options` 改为 `switches`，`WebCommand` 新增 `Save`、`Drop`、`Evaluate` 和 `LoadWith`（文件已在正式位置时 `Drop` 才返回 `true`，不支持的命令一律返回 `false`），`WebCapabilities` 新增表中最后三个字段。
- 轻扫默认关闭。开启后它算页面自己的后退或前进，按 `History` 询问 `allow`，被拒绝时留在原页。应用自己的加载还没开始时，轻扫不会取消它。

## 开启远程页面前

- macOS 拒绝摄像头和麦克风请求。macOS 27 起也显式拒绝定位。旧版没有公开的定位授权回调，WebKit 在没有授权决定时默认拒绝定位。
- 远程页面仍可请求屏幕共享。macOS 的系统提示由用户决定，应用既收不到授权请求，也收不到决定通知。系统分享面板等交互仍由 WebKit 和系统处理。
- Windows 直接拒绝 WebView2 的权限申请和屏幕捕获，不提供脚本消息、宿主对象或浏览器开发工具。
- 浏览器由沙箱、权限策略和用户的浏览器设置共同决定权限。要求拦截后续跳转或按文档通信时，请在创建前检查能力表。

## 授权范围

- 没有 `allow` 回调时，默认拒绝所有远程文档。主文档请求都要单独获准，macOS 上有一个例外：页面先用 `pushState` 离开原地址，又在同一轮脚本里跳转到原地址加片段时，可能不经询问就向页面自己的来源发出一次 `GET`。只有许可仍有效的地址才会显示。表单即使提交到当前地址或 `#` 也要询问。回调的第二个参数是 `Initial`、`Link`、`Redirect`、`History` 或 `Reload`。地址最长 8,192 个 UTF-16 单元。协议和主机名转为小写，去掉默认端口 443，空路径补上斜线。回调可见片段。桌面端用协议、主机、端口、路径和查询核对响应和提交，因为缓存响应可能带有上一次的片段。使用 ASCII 域名或标准点分十进制 IPv4，拒绝账号密码、反斜线、点路径段和其他含混写法。
- **授权只管主文档。** 获准的远程页面可以从任意来源加载自己的脚本、图片等资源。macOS 会核对响应和实际提交的地址，无法保证此前没有发出网络请求。每个视图最多记住 32 个已批准的地址，用于核对迟到的提交。再次询问某个地址时立即撤下旧许可。`allow` 决定加载哪些文档。片段、`pushState` 和 `replaceState` 可以改变同一文档的同源地址，不再申请授权，也不重建通道。不要把地址栏里的路径当作授权凭据。
- 桌面端的 `page.state().url` 和 `title` 描述已提交的文档，在下一次处理事件时更新。即使先前的请求晚于后退操作提交，状态也以实际提交为准。用 `pending` 显示待加载的地址。`Some("")` 代表正在加载内联文档，`None` 表示没有待提交的文档。`loading` 跟随 `pending`，不表示所有图片已到齐。状态还包括 `can_back`、`can_forward`、`error` 和累计消息数 `received`。
- 可调用 `back()`、`forward()`、`reload()`、`stop()`。重定向每一跳都重新授权，通常按 `Redirect` 询问，macOS 上后退和前进途中的重定向按 `History` 询问。macOS 上，应用的加载、后退、前进和刷新在真正开始之前只属于应用，直到它开始、失败、超时或应用发出下一条命令。其间页面自己的主文档请求（包括片段跳转）直接拒绝，不询问应用，也不影响应用的请求。被 WebKit 丢掉的请求会重新发送，所以同一地址可能请求多次。`load()` 开始后若被页面打断，原地址仍获准且应用没有发出新导航命令，macOS 会再试一次，第二次取消会报告 `Cancelled`。页面脚本可以调用 `window.stop()` 丢掉尚未开始的请求，WebKit 不会通知，应用在 60 秒后收到 `TimedOut`。要确保离开这样的页面，请关闭视图。Windows 上，若页面打断了应用的 `load()`，原地址仍获准且应用没有发出新导航命令，会立即重试一次，第二次取消会报告 `Cancelled`。其间页面自己的请求单独询问，拒绝它不影响应用的 `load()`。应用调用 `stop()` 直接停止。
- 提交前的取消、拒绝、下载、无内容和加载失败分别报告 `Cancelled`、`Denied`、`Download`、`NoContent` 和 `LoadFailed`。加载失败时，macOS 保留原页，Windows 在 WebView2 提交错误页后改为显示占位，其余情况都保留旧文档。应用可再次调用 `page.load(url)` 重试。若浏览器已经提交未经许可的地址，桌面端会立即遮住页面、暂停媒体并换成空文档。`url` 为空，`Denied` 保留到下一次导航。若另一个请求仍在进行，页面只被遮住，由该请求的文档替换。该请求失败时才换成空文档，`error` 是它自己的原因。macOS 上只有应用自己的请求会继续，页面发起的请求随之停止。Windows 上，已经在进行的页面请求也会继续，但被遮住的页面不能再发起新的主文档请求。弹窗和外部协议分别报告 `Popup`、`External`。授权等待超过 10 秒或加载超过 60 秒会返回 `TimedOut`。迟到的决定无效。进程终止后状态为 `ProcessEnded`，显示占位。需要重试时卸载旧节点并新建页面。
- `messages=true` 仅限 macOS，只为获准的 HTTPS 主文档开启消息。首段脚本即可调用 `window.nativebit.postMessage("ready")`，无需等待事件。应用读取 `page.take_message()`，用 `page.send("ok")` 发送，页面监听 `message` 的 `data`。同源子框架也能通过父页面的对象发送消息。
- 仅传字符串，每条至多 16,384 个 UTF-16 单元，页面的隔离环境和应用各自最多缓存 32 条，满时丢弃新消息。隔离环境在转发前检查类型和长度，每次只转发一条，收到宿主的答复后再转发下一条。页面发得更快时，多出的消息在页面进程里丢弃，不占用应用内存。宿主核对主框架、来源和文档代次。只有提交新文档才替换旧通道。卸载、关闭窗口和进程终止时取消未决请求、清空消息。

在 macOS 上，如果页面跳转和应用的普通 `load()` 发生冲突，WebKit 可能丢弃尚未开始的加载，也可能仍在启动跨站加载。两种情况都可能没有即时回调。NativeBit 首次等待 50 毫秒再复查，同一次发送只安排一次复查。连续补发时等待时间逐次翻倍，最长 1 秒。加载开始、停止或被新请求替换后，原定的补发失效。跨站启动慢时仍可能多发一次请求。

## 加载时带上请求头

`load_with_headers` 和 `load` 一样要经过 `allow`，另外让这一次请求带上应用自己的请求头。支持 macOS、Windows 和 Linux，浏览器返回 `Err(Unsupported)`，不会改成不带头的加载。

```moonbit
page.load_with_headers("https://example.org/report", [
  ("Authorization", "Bearer " + token),
]) |> ignore
```

- 请求头只跟着这次加载，以及去往同一协议、主机和端口的重定向。第一次离开这个来源后就不再带上，绕回来也一样。页面里的图片、脚本和子框架，之后的 `reload()`、页面自己的刷新、`back()` 和 `forward()` 都不带。加载在开始前后被页面打断、由宿主重新发出时会再带一次。
- 刷新带头加载的页面时服务器收不到这些头，所以需要凭据的页面请再调用一次 `load_with_headers`。
- 头名和取值按 [`@http` 的规则](phase7.md)检查：禁止 `Cookie`、`Host`、`Origin`、`Referer`、`Sec-*`、`Proxy-*` 等由浏览器管理的字段，取值限可打印 ASCII，同名的头只能有一个，合计 32 KiB。不合规则时返回 `Err(Unsupported)`，不发请求。
- 只比当前文档多一个片段的地址不会发出请求，所以也返回 `Err(Unsupported)`，请改用 `load`。
- macOS 和 Linux 上，带请求头的加载遇到跨来源重定向时，宿主先询问应用，获准后另发一次不带这些头的请求，新站点看到的是一次直接访问。

## 在页面里运行脚本

`evaluate` 在当前显示的文档里运行一段应用脚本，取回一次 JSON。支持 macOS、Windows 和 Linux，浏览器返回 `Err(Unsupported)`。

```moonbit
let asked = page.evaluate(
  "const list = [...document.querySelectorAll('h2')]; return list.map(x => x.textContent)",
  answer => match answer {
    Ok(titles) => show(titles)
    Err(reason) => report(reason)
  },
  timeout_ms=5000,
)
```

- 脚本是异步函数的函数体，用 `return` 交出结果，可以用 `await`。返回的 Promise 会等到有结果，`undefined` 变成 `null`，不成对的代理项变成 U+FFFD。
- `asked` 为 `Err` 时脚本没有运行，回调也不会来：宿主不支持或 `scripts=false`（`Unsupported`），没有获准的文档或正在显示内联文档（`NoDocument`），已有 64 个问题没有答复（`Busy`），脚本超过 1,048,576 个 UTF-16 单元（`TooLarge`）。
- `asked` 为 `Ok` 时回调只来一次：结果，或者 `Failed(脚本抛出的错误)`、`TooLarge`（JSON 超过 1,048,576 个 UTF-16 单元或 64 层）、`TimedOut`（默认 30 秒）、`Ended`。
- 问题属于提问时的文档。文档被替换、提交被拒绝、应用调用 `load` 或 `inline_html`、关闭或卸载页面都以 `Ended` 结束它，片段、`pushState` 和 `replaceState` 不会。脚本开始前会在页面进程里再核对一次地址，不会跑进地址不同的下一个文档。如果下一个文档的地址相同，脚本可能在其中运行，结果仍是 `Ended`。
- `TimedOut` 和 `Ended` 只表示应用不再等待。脚本停不下来，可能已经改过页面，也可能稍后才运行。
- 脚本和页面共用文档，但在单独的 JavaScript 环境里运行：它看不到页面的变量，页面也看不到它的，改写 `JSON`、`Promise` 等内置对象影响不了脚本和结果。同一文档里，多次调用共用 `globalThis`。
- **文档内容由页面决定，所以结果和网络数据一样不可信。** 使用前先检查类型和取值，不要拿它当授权凭据。

## 下载

不传 `on_download` 时，下载一律拒绝并报告 `Download`。传入后，页面每提供一个文件就回调一次，应用决定存到哪里，也可以等保存面板关闭后再答复。

```moonbit
let page = @signal.WebPage::new(
  sc, port,
  allow=(url, _) => url.has_prefix("https://example.org/"),
  on_download=file => {
    let spec = @host.FileDialogSpec::new(default_name=file.name)
    let opened = driver.begin_file_dialog(
      sc, driver.window_id(), Save, spec,
      answer => {
        let saved = answer is Selected([path, ..]) &&
          file.save(path, overwrite=true)
        if !saved {
          file.cancel()
        }
      },
    )
    if opened is Err(_) {
      file.cancel()
    }
  },
).unwrap()
```

- 文件地址和主文档一样要经过 `allow`。带 `download` 属性的链接和子框架里的附件按 `Link` 询问。只支持 HTTPS 地址，网页自己生成的 `blob:` 文件不能下载。Windows 上，WebView2 先发出请求并跟随重定向，再告诉宿主，所以带 `download` 属性的链接只询问最后一个地址，拒绝时请求已经到过服务器。
- 原来的网页不变。由主文档请求变成的下载仍以 `error = Some(Download)` 结束这次导航，同时回调 `on_download`。
- `file.name` 只有文件名，已去掉路径、控制字符、开头的点和系统保留名，最长 200 个 UTF-16 单元。`total` 是服务器给出的大小，可能为 `None`。
- `save` 要求绝对路径。相对路径和文件夹都会返回 `false`，这时可以换个路径再试。目标文件已存在时，默认也返回 `false`。保存面板已经问过用户是否替换，所以示例传 `overwrite=true`。
- `file.state` 依次为 `Asking`、`Running(已收到的字节数)`，最后是 `Done` 或 `Failed(原因)`。内容先写进同一文件夹里以 `.nbpart` 结尾的临时项，收完才改成正式的名字。失败、取消、关闭页面或窗口都会删除它，不会动别人的同名文件。应用崩溃时它可能留下。应用答复之前，WebView2 把已到的内容放在它自己的数据目录里，不碰用户的“下载”文件夹。
- 每个页面最多同时有 4 个下载，还没答复的也算在内。用不到的文件请调用 `cancel()`，否则会一直占着名额。
- 在尚未包含[下载策略修复](https://github.com/WebKit/WebKit/commit/f3f75e999f1d)的 macOS WebKit 上，同一框架的新请求可能取消前一个待答复的下载。连续触发两个 `download` 链接时，`allow` 可能收到两次询问，`on_download` 却只收到第二个文件。能控制网页时，可等第一个文件交给应用后再触发下一个链接，两个文件仍可同时保存。跨框架并发下载不受这一限制。
- macOS 验收要求同一框架连续点击后两个文件都交给应用并保存成功，每个地址只请求一次。跨框架并发也必须交付两个文件。WebKit 版本号仅用于诊断。若同框架验收失败，测试脚本会另用原生 `WKWebView` 对照，结果不改变验收结论。
- CI 分别在系统 WebKit 和锁定的 WebKit 上执行相同的严格验收，两者都要通过。后者使用 Playwright 提供的 WebKit.framework，和系统发布版可能有差异。框架只在测试进程中切换，发布的应用始终使用系统 WebKit。
- `cancel()` 或关闭页面时，文件若已放到正式位置就会保留，状态是 `Done`。
- macOS 和 Windows 保存的文件带有系统的“来自互联网”标记。macOS 同时记下来源地址，私密会话也一样。Windows 的标记由 WebView2 写入，私密会话不记来源地址。不支持这种标记的磁盘上照常保存，但没有标记。

## 离线报告

`page.inline_html("<h2>水位</h2><p>2.48 m</p>")` 最多接受 524,288 个 UTF-16 单元。内联文档没有应用指定的基址、脚本和消息通道，也不进入历史记录：它盖住当前网页，`back()` 回到当前网页的前一页。Windows 上，在它之后不能再前进。按白名单重建段落、标题、表格、列表、常用文字格式、`style` 和 `img`。保留 `style`、`class`、`colspan`、`rowspan`、`width`、`height`、`align` 和 `alt`。建议用双引号包围属性值，图片使用 `src="data:image/png;base64,…"`。`<style>` 的内容到真正的结束标签为止原样保留，属性值里的 `<` 和 `>` 写成字符引用。标签、引号和注释的结束位置与浏览器一致。链接只保留文字，移除表单、事件属性和文档提供的元数据。生成的内容安全策略为 `default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'`，阻止样式和图片发出网络请求。

## Linux 接入和限制

- 如果系统不允许 WebKitGTK 的沙箱创建用户命名空间，挂载会返回 `Failed(Unsupported)`，页面保留占位，应用继续运行。在启用 AppArmor 限制的 Ubuntu 上，安装包可随应用提供包含 `userns,` 的专用 AppArmor 配置。
- 先[安装宿主视图](host-views.md#在-linux-接入一个文本框)，再调用 `win.web_port(sc)`。使用系统 WebKitGTK 6.0，运行包见 [Linux 桌面](linux.md)。默认会话使用 WebKit 的网站数据，`private_mode=true` 单独创建临时会话。网页权限请求、弹窗、认证和文件选择都拒绝。离开页面时自动确认 `beforeunload`，其他脚本对话框自动取消。
- WebKitGTK 在响应时才标明主框架。HTTPS 子框架也会逐个询问 `allow`，最多同时等待 32 个答复，超出时拒绝最早的一项。`about:`、`data:` 和 `blob:` 可用于子框架，主文档导航到这些地址时报告 `External`。只有主文档提交才更新显示地址。网页不会得到消息通道。
- 带 `download` 属性的链接先询问链接地址。WebKitGTK 随后自行跟随重定向，再询问最终文件地址。中间地址不会逐个询问，拒绝最终地址时请求已经到过服务器。
- 下载在应用指定绝对路径前暂停。确认后在目标目录下的私有子目录 `.nativebit-XXXXXX` 接收，崩溃后该目录可能留下。默认不覆盖同名文件。传入 `overwrite=true` 时，只有下载完成后才会替换已有的普通文件，不能替换目录。Linux 不写入“来自互联网”标记。
- 读屏通过 GTK 的 AT-SPI 桥接。网页控件提供已提交的标题，页内控件取决于系统的 WebKitGTK 和 GTK 版本。Ubuntu 24.04 容器中只读到网页控件，未读到页内按钮。
- `sh scripts/test_linux_host.sh` 包含 Xvfb 和 Weston 测试。测试为回环 HTTPS 生成临时证书，只交给测试视图的临时会话，退出即删除。

## Windows 打包与限制

使用 x64 的[微软 WebView2 SDK](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3537.50) 中的 `build/native/x64/WebView2Loader.dll`。例如下面的命令会检查架构和微软签名，把加载器放在应用程序旁。启用自动更新的应用把它放进 EXE 旁的 `assets-` 目录，随更新包一起核对、替换和回退，应用资源里不能有同名文件。未指定参数的包不带加载器。应用首次创建网页时才从这两个位置按绝对路径加载。

```powershell
python scripts/package_app.py MyApp --target windows --out-dir dist --webview2-loader C:/sdk/build/native/x64/WebView2Loader.dll
```

- 观察 `views.state(id)`。加载器缺失或无法加载时返回 `Failed(Unavailable("LoaderMissing"))`。找不到 [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/) 为 `RuntimeMissing`，接口不足（需要 `ICoreWebView2_27`）或创建控制器失败为 `ApiUnavailable`，数据目录不可用为 `ProfileFailed`。页面保留占位，程序不下载依赖。
- 数据位于 `%LOCALAPPDATA%/NativeBit/Web`。持久目录按程序名和解析后的完整路径确定，同一程序的短路径和长路径共用目录。私密会话使用独立的随机目录，在浏览器进程退出后尝试删除。整个应用强制退出或文件仍被占用时，目录可能残留。
- WebView2 在每次主文档导航开始时询问。等候答复期间，同址的子框架文档请求也可能被延迟或拒绝。浏览器可以预取网页的资源。已授权页面的同源服务工作线程可能在答复前提交文档，这时只显示占位，公开地址为空，授权后才显示。其余未获授权的提交直接换成空页。
- 读屏软件通过 UI Automation 在命名的 Group 下找到网页自己的控件，按位置查询也会返回网页控件，但 Chromium 可能先答出上一次查询的控件。按位置查询取决于已安装的 WebView2 版本，逐级遍历只依赖 WebView2 与系统之间的窗口关联。页面被占位遮住时不提供网页内容。仍需在真机上检查讲述人和跨屏缩放。
- 关闭时立即隐藏、静音并切断应用回调。宿主先拒绝等待中的请求，再停止加载，在消息循环中等候导航结束，最多两秒。应用退出不等待清理，不能保证浏览器不会发出最后一次网络请求。

## 浏览器接入和限制

应用入口从 `./js/web_page.mjs` 导入 `connectWebPages`，给 `startApp` 传入 `setup: context => connectWebPages(context)`。它已包含宿主视图适配器，不要再接一次。使用与[宿主视图](host-views.md)相同的画布、镜像和输入导出。每个应用创建一个 `@web_signal.WebPages::new()`，保存在应用的 `pages` 字段，用 `app.pages.web_port(sc)` 代替 `win.web_port(sc)`。在使用 `SignalWebExtEntry` 的入口加上以下导出。

```moonbit
#export_name("nb_wb_web_loaded")
pub fn loaded(key : Int, generation : Int) -> Unit {
  entry.entry().post(app => app.pages.loaded(key, generation)) |> ignore
}
```

- 只允许跨源 HTTPS 首地址。远程 iframe 使用 `sandbox="allow-scripts allow-same-origin allow-forms"`，禁止弹窗、顶层导航和下载。内联 iframe 使用空 `sandbox`。服务端必须为**宿主页来源的每个响应**发送响应头 `Content-Security-Policy: frame-ancestors 'none'`，也可用不含自身来源的祖先名单，因为跳回该来源下任意可运行脚本的页面都可能解除沙箱。开发服务器已设置此响应头。写进 `meta` 无效。
- 跨源 iframe 的后续跳转和重定向不可观察或拦截。收到加载事件前，请求地址在 `pending` 中。收到后 `url` 记录请求地址，`title` 为空，无法确认 HTTP 成功或最终地址。浏览器不发出加载事件时，`loading` 可能一直为真。重新加载会重新申请首地址。停止会移除 iframe。无法接管页内快捷键。
- 浏览器按来源隔离，不能用来源区分同一站点的不同路径，所以没有按来源放宽权限的消息通道。

用 `python3 -B scripts/test_web_page.py` 运行本地 HTTPS 和内联文档测试，macOS 加 `--mac` 检查离屏 WKWebView。这些测试只连接回环地址。Windows 的配对测试仅在 GitHub 托管的临时运行器上执行，必要时在测试期间信任当次生成的回环叶证书，结束后按指纹删除并检查。用 `python3 -B scripts/test_web_page.py --state-only --seed 1 --seeds 200` 重放离屏导航测试。每个种子有六步，每步在事件处理后核对页面实际地址与 `state().url`。

在已安装浏览器测试依赖的 Mac 上，可单独复现锁定版本的检查。运行时缺失、实际加载路径不匹配或原生对照未派发两份下载都会使检查失败。

```sh
npm ci --prefix bench/webkit --ignore-scripts --no-audit --no-fund
PLAYWRIGHT_SKIP_BROWSER_GC=1 node bench/webkit/node_modules/playwright-core/cli.js install webkit
python3 -B scripts/test_web_page.py --mac --pinned-webkit
```

### 定位 macOS 上的导航停顿

在应用调用 `load()` 的同一轮，旧页面仍可能发起跳转。一次应用请求可能对应多次 WebKit 发送。只有带有同一个 `WKNavigation` 标识的开始、提交或失败回调才能直接归到那次发送。策略询问中的地址相同，不能证明它属于最新一次发送。加载开始后，静默本身不能触发补发。已收到取消或需要替换请求的情况按上面的规则处理。

用 `NB_PAGE_TRACE=1 python3 -B scripts/test_web_page.py --mac --state-only` 查看时序。页面状态组失败时，脚本也会自动输出回环连接记录，并单独运行一个不链接 NativeBit 的 `WKWebView` 对照。对照在同一轮安排跨站加载和 `location.hash='z'`，不做补发。它只提供定位线索，不会抵消原用例的失败。完整的 `--mac` 检查会继续运行下载验收。

离屏用例默认在失败或单段耗时超过 1 秒时输出 `PAGE` 记录。1 秒只决定是否输出日志。原来的 5 秒断言仍从脚本提交后算到加载结束，`PAGE` 的 `elapsed_ns` 则包含整段操作和后续核对。分析时将事件偏移加到 `begin_ns` 上，再和 `NAV server` 的单调时钟纳秒值对照。CI 打印日志的时间不能用于计算网络耗时。

同一次应用请求用 `load` 标识，每次发送返回的导航对象用 `nav` 标识，`q` 配对策略询问和答复。`pending` 只记录回调发生时应用正在等的导航。值为 0 表示该字段没有标识。若 `dropped` 非零，末尾事件没有完整记录。

- 先看应用发出命令、真正发送、策略答复和主线程处理事件之间的间隔。
- 再看 `NAV server` 中各条连接的接入、TLS 握手和 `GET:/next`，与宿主的证书质询、导航开始和提交时间对照。网络进程和应用进程各自报告事件，GET 可能先于应用收到开始回调。
- 只有握手、没有 GET 的连接可能是预连接。没有第二个 GET 也不能排除请求在发送到服务器前就被取消。不要把端口或日志相邻顺序当作导航标识。
