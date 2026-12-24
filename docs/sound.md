# 声音

在应用根作用域建一个 `@sound.Audio`，各窗口共用。导入 `z23cc/nativebit/sound`。桌面实机入口另导入 `z23cc/nativebit/platform/sound` 为 `@device`。

```moonbit
let audio = @sound.Audio::new(app_scope, port=@device.desktop())
let video = audio.video_port(host_video)
audio.mute(settings.muted())
```

把包装后的 `video` 交给所有窗口的播放器。静音时播放时钟继续，取消静音采用最新的局部音量。`audio.muted()` 可在视图中读取。根作用域释放后所有播放器关闭。

`audio.alert()` 在 macOS 请求系统提示音，在 Windows 请求默认提示音。成功仅表示已提交，已交给系统的声音无法撤回。静音、无支持和已关闭分别返回 `Err(Muted)`、`Err(Unsupported)` 和 `Err(Closed)`。Web 无系统提示音。

快照、无窗口测试省略 `port`，模拟提示音成功且不会打开底层播放器。录制时传 `now_ns` 和 `record=e => entries.push(e)`，使用输入回放的同一时钟。回放时建 `@sound.Audio::replay(app_scope, entries, now_ns~)`，重放相同操作，结束前检查 `audio.replayed()`。时间、顺序和数量必须一致。记录由应用保存，不含文件名或网址。

## 应用音轨

macOS 和 Windows 的实时入口用 `@video.native_track()`（`z23cc/nativebit/platform/video`）。在窗口组的 `services` 回调里调用 `audio.attach_track(@video.native_track(), app, now_ns=@mac.host_now_ns, hold~)`。它返回应用轮次处理函数和清理函数。只有一个宿主入口，同时接入其他服务时顺序调用各自的处理函数，销毁前逆序清理。传入的 `hold : () -> (() -> Unit)` 在开始播放时取得窗口组保活令牌，暂停、结束、出错或清理时释放。没有窗口组保活时可传 `() => () => ()`，最后一个窗口关闭即退出。

```moonbit
let wish = @signal.MediaWish::new("/recordings/memo.m4a", paused=false)
audio.set_track(wish)
let media = audio.track()
let ticket = media.seek(12.0)
audio.set_track({ ..wish, paused: true })
```

应用只持有一条音轨，切换来源关闭旧播放器，空字符串清空。支持文件路径和 HTTPS，编码取决于系统。Windows 用 Media Foundation 的纯音频模式，不依赖图形设备。缺少媒体组件时返回 MissingDecoder，Windows 没有声音输出设备时返回 NoAudioDevice，接上设备后调用 `media.retry()`。页面关闭不打断播放。`state()` 的进度、时长、定位编号、循环次数和错误与[视频](video.md)相同。原有的 Video、VideoWish、VideoPort、VideoPlayer、VideoBase、VideoSample、VideoState、VideoError 已统一换用 Media 前缀，画面类型保留 VideoPicture。

目录 313 页用静默端口，`audio.simulate_track(12.0)` 设置时长，每次推进模拟时钟后调用 `audio.step()`。回放沿用记录中的进度样本，在原轮次调用 `step()` 即可。

## Web 音轨

页面通过 [connectVideo](../platform/web/video.mjs) 安装媒体宿主。在实时入口传 `port=@sound.Port::new(() => Err(Unsupported))`，把 `@web.web_track()`、`0L`、应用的纳秒时钟和空保活函数传给 `attach_track`。每次宿主唤醒后执行返回的处理函数，退出时调用清理函数。

传相对路径、HTTPS 或 blob 地址。首次手势前，`track().state().error` 为 `Some(AutoplayBlocked)`，保留最近一次请求。真实按键或点击在事件内尝试播放；若浏览器拒绝则保持阻止状态。暂停或更换来源会取消旧请求。隐藏画布不会主动暂停音轨；浏览器仍可能限制后台任务。
