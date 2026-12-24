# 在布局中显示网页

[文档目录](README.md) · [宿主视图](host-views.md) · [组件对照表](parity.md)

`@signal.WebPage` 把一个主文档交给 macOS 的 WKWebView 或浏览器的沙箱 iframe。目录第 310 页（`web-page`）展示带图片的离线天气报告。macOS 交互模式使用 WKWebView，离屏快照用相同的图片和数据绘制，不启动网页进程。

## 先选能力，再创建视图

先按[宿主视图](host-views.md)的步骤在窗口安装 `views`。为每个叶节点单独创建作用域和适配器。macOS 可在挂载时这样做。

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

创建前可读 `port.capabilities`。应用要求控制后续导航时，应先检查 `controls_navigation`。要求消息或临时会话而宿主不支持时，`new` 会返回 `Err(Unsupported)`，不会退回到权限不同的页面。macOS 只在需要时加载 WebKit。默认使用应用的网站数据，`private_mode=true` 使用单独的非持久会话。

| 能力 | macOS | Web |
| --- | --- | --- |
| `controls_navigation` | 提交前检查主文档 | 只检查应用指定的首地址 |
| `reports_blocked_actions` | 报告被拒的弹窗、下载和外部协议 | 无法收到页内拒绝通知 |
| `document_messages` | 可显式开启 | 不支持 |
| `history` | 可后退和前进 | 不支持 |
| `private_mode` | 可使用临时会话 | 不支持 |

## 开启远程页面前

- macOS 拒绝摄像头和麦克风请求。macOS 27 起也显式拒绝定位。旧版没有公开的定位授权回调，WebKit 在没有授权决定时默认拒绝定位。
- 远程页面仍可请求屏幕共享。macOS 的系统提示由用户决定，应用既收不到授权请求，也收不到决定通知。系统分享面板等交互仍由 WebKit 和系统处理。
- 浏览器由沙箱、权限策略和用户的浏览器设置共同决定权限。要求拦截后续跳转或按文档通信时，请在创建前检查能力表。

## 授权范围

- 没有 `allow` 回调时，默认拒绝所有远程文档。主文档请求都要单独获准，macOS 上有一个例外：页面先用 `pushState` 离开原地址，又在同一轮脚本里跳转到原地址加片段时，可能不经询问就向页面自己的来源发出一次 `GET`。只有许可仍有效的地址才会显示。表单即使提交到当前地址或 `#` 也要询问。回调的第二个参数是 `Initial`、`Link`、`Redirect`、`History` 或 `Reload`。地址最长 8,192 个 UTF-16 单元。协议和主机名转为小写，去掉默认端口 443，空路径补上斜线。回调可见片段。macOS 用协议、主机、端口、路径和查询核对响应和提交，因为缓存响应可能带有上一次的片段。使用 ASCII 域名或标准点分十进制 IPv4，拒绝账号密码、反斜线、点路径段和其他含混写法。
- **授权只管主文档。** 获准的远程页面可以从任意来源加载自己的脚本、图片等资源。macOS 会核对响应和实际提交的地址，无法保证此前没有发出网络请求。每个视图最多记住 32 个已批准的地址，用于核对迟到的提交。再次询问某个地址时立即撤下旧许可。`allow` 决定加载哪些文档。片段、`pushState` 和 `replaceState` 可以改变同一文档的同源地址，不再申请授权，也不重建通道。不要把地址栏里的路径当作授权凭据。
- macOS 上，`page.state().url` 和 `title` 描述已提交的文档，在下一次处理事件时更新。即使先前的请求晚于后退操作提交，状态也以实际提交为准。用 `pending` 显示待加载的地址。`Some("")` 代表正在加载内联文档，`None` 表示没有待提交的文档。`loading` 跟随 `pending`，不表示所有图片已到齐。状态还包括 `can_back`、`can_forward`、`error` 和累计消息数 `received`。
- 可调用 `back()`、`forward()`、`reload()`、`stop()`。重定向每一跳都重新授权，通常按 `Redirect` 询问，后退和前进途中的重定向按 `History` 询问。macOS 上，应用的加载、后退、前进和刷新在真正开始之前只属于应用，直到它开始、失败、超时或应用发出下一条命令。其间页面自己的主文档请求（包括片段跳转）直接拒绝，不询问应用，也不影响应用的请求。被 WebKit 丢掉的请求会重新发送，所以同一地址可能请求多次。`load()` 开始后若被页面打断，原地址仍获准且应用没有发出新导航命令，macOS 会再试一次，第二次取消会报告 `Cancelled`。页面脚本可以调用 `window.stop()` 丢掉尚未开始的请求，WebKit 不会通知，应用在 60 秒后收到 `TimedOut`。要确保离开这样的页面，请关闭视图。应用调用 `stop()` 直接停止。
- 提交前的取消、拒绝、下载、无内容和加载失败保留旧文档，原因分别是 `Cancelled`、`Denied`、`Download`、`NoContent` 和 `LoadFailed`。若浏览器已经提交未经许可的地址，macOS 会遮住页面、暂停媒体、停止加载并换成空文档。`url` 为空，`Denied` 保留到下一次导航。若应用自己的请求仍在进行，页面只被遮住，由该请求的文档替换。该请求失败时才换成空文档，`error` 是它自己的原因。弹窗和外部协议分别报告 `Popup`、`External`。授权等待超过 10 秒或加载超过 60 秒会返回 `TimedOut`。迟到的决定无效。进程终止后状态为 `ProcessEnded`，显示占位。需要重试时卸载旧节点并新建页面。
- `messages=true` 只为获准的 HTTPS 主文档开启消息。首段脚本即可调用 `window.nativebit.postMessage("ready")`，无需等待事件。应用读取 `page.take_message()`，用 `page.send("ok")` 发送，页面监听 `message` 的 `data`。同源子框架也能通过父页面的对象发送消息。
- 仅传字符串，每条至多 16,384 个 UTF-16 单元，页面的隔离环境和应用各自最多缓存 32 条，满时丢弃新消息。隔离环境在转发前检查类型和长度，每次只转发一条，收到宿主的答复后再转发下一条。页面发得更快时，多出的消息在页面进程里丢弃，不占用应用内存。宿主核对主框架、来源和文档代次。只有提交新文档才替换旧通道。卸载、关闭窗口和进程终止时取消未决请求、清空消息。没有运行应用脚本的接口。

## 离线报告

`page.inline_html("<h2>水位</h2><p>2.48 m</p>")` 最多接受 524,288 个 UTF-16 单元。内联文档没有应用指定的基址、脚本和消息通道。按白名单重建段落、标题、表格、列表、常用文字格式、`style` 和 `img`。保留 `style`、`class`、`colspan`、`rowspan`、`width`、`height`、`align` 和 `alt`。建议用双引号包围属性值，图片使用 `src="data:image/png;base64,…"`。`<style>` 的内容到真正的结束标签为止原样保留，属性值里的 `<` 和 `>` 写成字符引用。标签、引号和注释的结束位置与浏览器一致。链接只保留文字，移除表单、事件属性和文档提供的元数据。生成的内容安全策略为 `default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'`，阻止样式和图片发出网络请求。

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

用 `python3 -B scripts/test_web_page.py` 运行本地 HTTPS 和内联文档测试，macOS 加 `--mac` 检查离屏 WKWebView。测试证书仅在测试进程中用于本机回环地址。用 `python3 -B scripts/test_web_page.py --state-only --seed 1 --seeds 200` 重放离屏导航测试。每个种子有六步，每步在事件处理后核对页面实际地址与 `state().url`。
