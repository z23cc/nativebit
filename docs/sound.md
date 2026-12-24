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

## 短音效

传入应用提供的文件字节，单声道或立体声、解码后 8–48 kHz。每段最多 5 秒、输入 1 MiB，最多 64 段且解码后总计不超过 8 MiB。其他格式返回 `UnsupportedFormat`，损坏的数据返回 `Invalid`，超限返回 `Limit`。长音频走音轨。网页按 48 kHz 解码，浏览器先分配缓冲区，返回后才能检查时长。原生端读取到上限就停止。

以下是用仓库 `tests/sound` 样本和 PCM 测试向量离线测得的结果。系统解码器随安装环境变化。

| 格式 | macOS | Windows | Chromium | WebKit |
| --- | --- | --- | --- | --- |
| PCM16 WAV | 可用 | 可用 | 可用 | 可用 |
| MP3 | 可用 | 可用 | 可用 | 可用 |
| AAC（M4A） | 可用 | 可用 | 可用 | 不支持 |
| FLAC | 可用 | 可用 | 可用 | 可用 |
| Ogg Opus | 可用 | 不支持 | 可用 | 可用 |

`audio.load(bytes, done)` 预热输出并返回取消函数。一次加载一段，参数错误同步返回，成功在应用轮次回调。未接入音轨时每轮调用 `audio.step()`，加载期间持续推进到回调。用 `audio.output()` 观察状态，`audio.enable()` 可提前预热。短音效和静默回放共用应用时钟，模拟时传 `now_ns`。

`clip.play(volume=0.8, rate=1.0)` 返回 `Ok(voice)` 或错误。音量为 0–1，速率为 0.5–2，`pan` 从 −1（左）到 1（右），默认居中。`looping=true` 循环并保留声部。默认组是 `Effects`，也可传 `group=Music`。用 `audio.set_group_volume(Music, 0.5)` 设置组音量（0–1），立即乘到组内各声部的原音量上。应用静音停止所有短音效。

同时最多 16 个声部，第 17 个返回 `Busy`。用 `voice.stop()` 停一个，`audio.stop_all()` 停全部短音效，`clip.dispose()` 释放该段。无声部且音轨停止 30 秒后休眠，下一次播放自动唤醒。设备切换时丢弃正在播放的声部，设备恢复后可直接再播。检测到耳机断开时音轨暂停，需显式播放。

自定义宿主需更新 `ClipPort.play` 并提供 `gain` 和 `decoded`。回放命令 `Play` 改为携带 `Mix`，增加 `GroupVolume` 和 `Decode`。压缩文件回放只记录解码结果与帧数、采样率、声道数。

Windows 使用系统 XAudio2。远程桌面没有重定向设备时返回 `NoDevice`，不回退到系统提示音。

## Web 短音效

入口从 `./js/sound.mjs` 导入 `connectSound` 作为 `setup`，MoonBit 导入 `z23cc/nativebit/platform/web_sound` 并传 `port=@web_sound.web_sound()`。也用音轨时，合并 `connectSound(context)` 和 `connectVideo(context)` 返回的 `imports`，退出时两者都调用 `dispose()`。

可在手势前加载。此时播放返回 `Locked`，点击不会积压。首次真实手势尝试激活，浏览器拒绝时下次手势重试。若浏览器通知设备变更，丢弃当前声部并重建输出。Web 无法可靠判断耳机是否拔出。
