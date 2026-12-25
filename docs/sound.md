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

## 采样流

合成器、模拟器、通话这类边算边放的声音用 `Audio::stream`。端口在桌面是 `@device.streams()`，在 Web 是 `@web_sound.streams()`，后者需要前面的 `connectSound`。

```moonbit
let stream = audio.stream(scope, @device.streams(), rate=44100, channels=1).unwrap()
let next : Ref[@signal.Timer?] = Ref(None)
let feed = () => {
  stream.write(render(stream.room())) |> ignore
  if next.val is Some(timer) {
    timer.start(20)
  }
}
next.val = Some(driver.timer(scope, feed))
feed()
```

`render(n)` 返回 n 帧采样。窗口隐藏时 `driver.timer` 停止，缓冲放完声音就会中断，窗口再显示时继续。`seconds` 只能撑过短暂的遮挡。需要在后台一直播放的声音请先存成文件，用应用音轨播放。

`rate` 取应用自己的采样率，8,000 到 96,000，由系统换算到设备。`channels` 为 1 或 2，立体声交错排列。`seconds` 是缓冲的容量，0.1 到 10 秒，默认 0.25 秒。想要更低的延迟就每次少写一些，不必写满。输出会提前取走最多约 60 毫秒。

- `room()` 返回还能放入的帧数，`write` 接受放得下的整帧，返回帧数。超出 −1 到 1 的值会截断，NaN 变为静音。
- `underruns()` 是断流次数，一次中断只算一次。首次写入前、暂停中和结束后不计。
- `pause(true)` 在 5 毫秒内淡出并保留缓冲，暂停 30 秒后设备休眠。
- `finish()` 之后不再接受采样，最后一帧放完后 `ended()` 为真。`close()` 立即停止。作用域释放时自动关闭。
- `played()` 是设备已取走的秒数，不含断流的间隙。
- 默认组是 `Music`，组音量和 `set_volume` 相乘。应用静音时流继续走，只是没有声音。

更换输出设备时流和缓冲都保留，在新设备上接着放，已交给旧设备的约 50 毫秒可能丢失。没有设备时 `output()` 为 `NoDevice`，缓冲不再减少，设备出现后自动继续。Web 在首次手势前为 `Locked`，写入的内容留到那时播放。浏览器没有 AudioWorklet 时 `stream` 返回 `Unsupported`，内容安全策略须允许 blob 工作模块。模拟的 `Audio` 按 `now_ns` 消耗缓冲，不打开设备。流不写入回放记录。

## 声音设备

`@sound.Devices` 列出输入和输出设备，插拔设备或更换系统默认设备时更新。它不打开设备，也不请求权限。桌面传 `@device.devices(bus)`，`bus` 是[系统服务队列](system.md#连接宿主)，先 `attach` 再创建。Web 传 `@web_sound.devices()`，需要前面的 `connectSound`。

```moonbit
let devices = @sound.Devices::new(app_scope, @device.devices(bus))
let names = () => devices.outputs().map(d => d.name)
match devices.choose(Some(id)) {
  Ok(_) => save_output(id)
  Err(_) => () // Unsupported 或 NoDevice
}
```

`outputs()` 和 `inputs()` 可订阅。每项有 `id`、`name`、`input` 和 `system`，`system` 表示系统当前的默认设备。`id` 重启后不变，可以保存。Linux 和 Web 的列表在创建后稍晚才就绪，恢复保存的选择要等它出现在 `outputs()` 里。

`choose(Some(id))` 让本应用的短音效和采样流改用这个输出，`choose(None)` 改回系统默认输出。系统设置不变。正在放的采样流接着放。正在放的短音效在 macOS 和 Windows 上停止，和更换系统输出时一样，在 Linux 和 Web 上接着放。选中的设备断开后改用系统默认输出，重新接上后自动用回，`chosen()` 始终是最后的选择。应用音轨、视频、朗读和系统提示音始终用系统默认输出，录音始终用系统默认输入。

| 平台 | 说明 |
| --- | --- |
| macOS、Windows | 列表立即可用 |
| Linux | 需要 libpulse.so.0，不列出输出的监听源 |
| Chromium | 允许使用麦克风之前浏览器不给标识和名称，列表为空。录音获准后自动更新 |
| Safari、Firefox | 只有列表，`choose` 返回 `Unsupported`。Firefox 不标出默认设备 |

选择对整个应用只有一个：任何一个 `Devices` 更换后，其他的 `chosen()` 随之更新，之后新建的也读到它。每个页面可以各建一个 `Devices`，随作用域结束，同一个 `bus` 只占用一个等待名额。

测试传 `@sound.device_port(list, choose)`，列表变化后调用它的 `changed()`。

## 麦克风

macOS 应用在 `nativebit.json` 里写 `{"format": 1, "app": {"microphone": "录制用户选择保存的语音备忘"}}`。打包时这一项同时设置 `NSMicrophoneUsageDescription` 和签名权限 `com.apple.security.device.audio-input`。缺少说明时返回 `Unavailable`，不会请求权限。开发时请用打包后的应用测试。Web 需要安全上下文、用户激活及允许加载 blob 工作模块的内容安全策略。

在应用作用域只建一个 `@sound.Microphone::new(scope, @desktop.microphone())`，桌面导入 `platform/sound`，Web 改用 `@web_sound.microphone()` 和前面的 `connectSound`。测试、快照和回放用 `@sound.input_port` 提供假端口。读取 `mic.permission()` 不会弹窗，系统不能预先查询时为 `Unknown`。

用 `mic.bind_start(driver, record_button)` 接管录音按钮的动作。只有该动作可以请求权限。重复点击不会打断正在录制的内容。可传 `max_frames` 限制帧数，不传则用 `mic.stop()` 停止。销毁作用域也会释放输入，包括尚未获准的请求。应用静音只影响输出。

每轮调用 `mic.step()`，`mic.state()` 与 `mic.level()` 是可订阅的读操作。`Recording` 时读 `mic.sample_rate()`，反复调用 `mic.pull()` 直到返回空字节。每块是单声道 PCM16 小端，电平是最近一块的峰值（0–1）。Web 首次拉取异步，下一轮再读。停止后仍需读完尾块。积压超过 10 秒返回 `Overrun`，保留此前未读帧。下一次录制会清空旧数据。

macOS 输入设备的采样率高于 48 kHz 时返回 `Unavailable`，不做重采样。

短录音收齐后，`@sound.write_wav(files, scope, path, rate, chunks, done)` 按最终帧数写 WAV 文件，返回取消函数。长录音可边读边用文件端口追加原始 PCM 数据。不要在内存里累计整个长录音。

## 正在播放和媒体键

每个应用共用一个 `@sound.Panel::new(app_scope, @device.panel(app_handle))`，Web 用 `@web_sound.panel()`。只有应用主动发布的音轨或混音声部才会接管系统面板。回放、测试和目录页传自己的 `PanelPort`，不注册系统服务。

```moonbit
let wish = @signal.MediaWish::new("memo.m4a", paused=false)
audio.set_track(wish)
let result = panel.publish(Track(audio), "散步", "北岸", [
  (Pause, _ => { audio.set_track({ ..wish, paused: true }); true }),
  (Play, _ => { audio.set_track(wish); true }),
  (Seek, seconds => audio.track().seek(seconds) > 0),
  (Stop, _ => { audio.set_track(@signal.MediaWish::new("")); true }),
])
```

声音开始播放后发布。最近开始或恢复播放的来源优先，暂停保留位置。切换文件、结束、失败、停止声部或调用 `panel.withdraw(Track(audio))` 都会归还面板。可传 `Voice(voice)` 发布混音声部，不支持定位。可选 `cover` 只接受两边不超过 512 像素的 `@vector.Bitmap`，解码后的 RGBA 最多 1 MiB。更换来源时旧封面和排队的旧指令一起失效。

桌面传入应用句柄，在销毁宿主前释放面板作用域。把单调纳秒时钟传给 `Audio::new`。收到唤醒时在 UI 线程先推进播放器，再调用 `panel.step()`。媒体键会主动唤醒，即使暂停也无需定时器。每次最多处理一条，返回 `Some(处理函数的结果)` 或 `None`。支持 Play、Pause、Stop、Previous、Next 和 Seek（秒）。未注册的操作会禁用，Web 移除对应处理器。macOS 向系统报告是否成功入队，Windows 和 Web 没有逐条回执。

`publish` 在宿主不可用时返回 `Err(Unsupported)`。用 `panel.capabilities()` 与 `MediaKey::bit()` 检查当前可用的操作，64、128、256 分别表示元数据、封面、进度。没有来源时为零。Chromium 和 WebKit 可以暴露 Media Session API，但仅用 Web Audio 混音时不能保证出现系统面板，故声部返回不支持。音轨用 HTML 音频元素，能力位表示浏览器接受了设置，系统是否实际显示仍由浏览器决定。

## 朗读

用 `@sound.Speech::new(scope, @device.speech())`，Web 用 `@web_sound.speech()`。在用户操作中调用 `speak`，同一实例朗读时再次调用返回 `Busy`。浏览器可能需要用户手势，声音列表也可能稍后才就绪。用 `voices()` 读取标识、名称和语言，选中的条目传给 `voice`，省略则用系统默认声音。

```moonbit
let result = speech.speak(text, rate=1.0, pitch=1.0, volume=0.8, on_word=word => {
  match word {
    Some(r) => current.set(text[r.start:r.end].to_owned())
    None => current.set("")
  }
})
```

原文最长 32,767 个 UTF-16 单元。语速和音高为 0.5–2，音量为 0–1。读到词首时回调给出原文的 UTF-16 半开区间，重复区间只通知一次。浏览器只给起点时按原文分词补足终点。缺少位置或结束时为 `None`，没有边界的声音不会产生高亮。不要用朗读时长估算词的位置。

朗读期间在 UI 线程定期调用 `speech.step()`，`Ok(true)` 表示仍在处理，`Ok(false)` 表示结束。用 `pause(true)` 暂停、`pause(false)` 恢复、`stop()` 取消。销毁作用域自动停止。Web 的暂停和取消作用于页面的语音队列，应用应共用一个实例。能力位 `capabilities()` 中 1 表示朗读、2 表示暂停和恢复、4 表示可接收边界事件，具体取决于声音。不支持时操作返回 `Unsupported`。测试传入假的 `SpeechPort`，不要用音量为零代替离线渲染。

## Linux 运行库

以下库按需加载，缺少时仍可启动应用。PulseAudio 也可由 PipeWire 的兼容服务提供。沿用各端口现有的错误类型，输出无服务为 `NoDevice`，录音不可用为 `Unavailable`，缺解码器为 `MissingDecoder`。单独解码文件不等于已有播放设备。

| 用途 | 运行库 | Ubuntu 24.04 包 |
| --- | --- | --- |
| 短音效混音、单声道录音 | libpulse-simple.so.0 | libpulse0 |
| 压缩短音效 | libsndfile.so.1 | libsndfile1 |
| 文件、HTTP 和 HTTPS 音轨 | libgstreamer-1.0.so.0、playbin | libgstreamer1.0-0、gstreamer1.0-plugins-base、gstreamer1.0-plugins-good、gstreamer1.0-pulseaudio |
| 视频帧、H.264 解码 | libgstapp-1.0.so.0、libgstvideo-1.0.so.0、libav 插件 | libgstreamer-plugins-base1.0-0、gstreamer1.0-libav |
| Linux 相机预览 | v4l2src、videoconvert、videorate、沙箱中的 pipewiresrc | gstreamer1.0-plugins-good、gstreamer1.0-plugins-base、gstreamer1.0-pipewire、xdg-desktop-portal |
| MIDI | libasound.so.2 | libasound2t64 |
| 朗读 | libspeechd.so.2 | libspeechd2、speech-dispatcher |

实体音频设备、语音服务和桌面媒体面板未实测。音频设备路由由声音服务管理。录音按 48 kHz 输出。朗读声音列表异步取得，初次可为空，没有词边界高亮。媒体键使用当前会话的 MPRIS，发布期间才持有总线名称。封面写入运行时目录下仅用户可读写的临时文件，更换来源或关闭时删除，未设置 XDG_RUNTIME_DIR 时省略。

## 离线读取采样

用桌面端的 `@device.desktop()` 或 Web 的 `@web_sound.web_sound()` 调用 `port.decode_pcm(scope, bytes)`，无需启用输出。成功打开任务后每帧调用 `job.poll()`。收到 `Err(NotReady)` 等下一帧，`Ok(Some(block))` 交付一块，`Ok(None)` 表示结束。其余错误结束任务，例如文件损坏时的 `Invalid` 或 `UnsupportedFormat`。调用 `job.cancel()` 或释放作用域后返回 `Closed`。

每块最多 16,384 帧，`bytes` 是小端交错的有符号 PCM16。`channels` 为 1 到 8，`rate` 是解码后的每秒帧数。`total_frames` 是文件报告的总帧数或根据时长估算的帧数，可能为空，以实际读到的为准。桌面输入最多 64 MiB，无时长上限。AudioToolbox、Media Foundation 和 libsndfile 在后台读完一块就等待应用取走，不重采样。支持 MP3、WAV 和系统能读的 FLAC 等格式。这里只接受文件内容，路径或网址请先用文件或网络服务读取。

Web 使用 `OfflineAudioContext`，整段解码到 48 kHz 后分块交付。输入最多 16 MiB，解码后超过十分钟返回 `Limit`。浏览器在检查时长前已经分配整段内存，取消只能丢弃结果。

## 波形

`@sound.Peaks::new(scope)` 保存每 128 帧的最低和最高采样，所有声道合并，并逐级按四块合一，共十级。48 kHz 时每秒约占 3 KB。数据有三种来源：

- `peaks.read(job)` 从上面的解码任务取一块，每帧调用，返回 `Ok(false)` 时已到结尾。
- `peaks.push(samples, channels~, rate~)` 追加交错的 `Float` 采样，适合边录边画。首次调用确定采样率，之后换采样率返回 `Invalid`。NaN 和无穷大按静音处理。
- `peaks.build(scope, driver, samples, channels~, rate~)` 分多轮处理很长的缓冲区，每轮 262,144 帧，窗口隐藏时暂停。处理完之前不要改动缓冲区。

`peaks.range(from, to)` 返回两个时刻（秒）之间的最低和最高值，没有数据时为 `None`。`peaks.seconds()` 是已有数据的时长，可订阅。

```moonbit
ui.waveform(scope, parent, 1UL, "语音备忘",
  () => peaks.seconds(), (from, to) => peaks.range(from, to),
  () => player.state().time, t => ignore(player.seek(t)),
  selection=() => range.get(), on_select=r => range.set(r))
```

`Ui::waveform` 只画可见部分，每个设备像素列一条。`view` 返回可见的起止时刻，缩放和滚动由应用决定，省略时显示全部。单击定位。传 `on_select` 后拖动为选择，否则拖动连续定位。方向键移动可见长度的百分之一，Page Up 和 Page Down 移动十分之一，Home 和 End 到两端，加 Shift 时扩展选区，Esc 取消选区。读屏按滑块朗读位置和选区，文字由 `format_value` 决定。从右到左的界面里时间也从右向左。
