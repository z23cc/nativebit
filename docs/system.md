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
