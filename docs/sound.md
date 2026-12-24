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
