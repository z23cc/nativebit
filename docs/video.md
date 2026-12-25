# 视频

## 摄像头

桌面端用 `let cam = driver.watch_camera(sc, @video.native_camera())`。Web 端把 `connectCamera(context, video)` 的 imports 和 dispose 与 `video = connectVideo(context)` 一起接入，传 `@web.web_camera()`。Linux 通过 GStreamer DeviceMonitor 列举 V4L2 视频设备。Flatpak 和 Snap 只列出一个系统相机入口，打开时通过 [Camera 门户](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Camera.html) 请求授权并连接 PipeWire。拒绝或缺少门户时不会直接打开设备。预览通过 appsink 输出 BGRA，尺寸和帧率为转换后的值。仅验证了测试源、窗口隐藏和模拟权限路径，未连接实体摄像头或真实门户。

读取 `cam.devices()` 获取当前设备的标识和名称，插拔自动刷新。授权前名称可能为空。挂载、列举设备和快照都不会请求权限。只在用户点击后调用 `cam.open(id=device.id, width=1280, height=720, fps=30)`，省略 id 选默认设备。用 `ui.frames(sc, parent, () => cam.frames(), alt="摄像头预览", layout~)` 显示。尺寸和帧率是期望值，`Live(w,h,fps)` 报告实际值，帧率未知时为 0。摄像头和视频都由系统按源色彩信息将视频范围的 Rec.709 转成显示 RGB，不再二次扩展亮度。Windows 对系统内存中的 RGB32 校正行方向和透明度后上传一次。

`cam.state()` 区分 `Denied`、`NotFound`、`Busy`、`Unsupported`、`MissingUsage`、`DeviceLost`、`Timeout` 与其他 `Failed`。Web 需要安全上下文。macOS 打包的 nativebit.json 要写 `{"format":1,"app":{"camera":"在通话中显示你的画面"}}`。链接了摄像头模块却缺少用途说明时拒绝打包。打包器写入 NSCameraUsageDescription 和相机签名权限。

调用 `cam.stop()` 或卸载作用域即停止。默认隐藏也停止，恢复后要重新调用 open。macOS 检查窗口不可见、最小化、应用隐藏或切到同组别的标签页，Windows 检查 IsWindowVisible 为假或 IsIconic，Web 检查 document.hidden。遮挡和失焦本身不会停止通话。传 `stop_when_hidden=false` 可在隐藏时继续采集。当前 TransformStyle 将负缩放钳到 0.001，不支持镜像。

## 共享屏幕

桌面端用 `let share = driver.watch_screen(sc, @video.native_screen())`。Web 端与摄像头共用 `connectCamera(context, video)` 和 `connectVideo(context)`，传 `@web.web_screen()`，无需摄像头权限。挂载和快照不请求授权。在用户点击回调中调用 `share.pick(longest_side=1920, fps=30, cursor=true)`（示例为默认值）。每次都由系统选择屏幕或窗口，不保存选择，不采集声音。长边范围 1 到 16384，目标帧率范围 1 到 1000。

用 `ui.frames(sc, parent, () => share.frames(), alt="屏幕共享", layout~)` 显示。`share.state()` 复用 `CameraState`。选择时为 `Requesting`，等待首帧为 `Starting`，`Live(w,h,fps)` 给出输出尺寸和协商或目标帧率。改变尺寸会替换帧源。取消或拒绝为 `Denied`，缺少支持为 `Unsupported`。应用隐藏时仍可共享，调用 `share.stop()`、卸载作用域、系统结束共享或来源关闭均停止出帧。系统停止通常为 `Stopped`，来源丢失也可能为 `DeviceLost`。

- macOS 14 起用 ScreenCaptureKit 的系统选择器。同一时间只支持一个会话，其他请求返回 `Busy`。有 `ExcludeFromCapture(true)` 窗口时只开放单窗口选择并排除这些窗口。共享期间新保护窗口会在下一帧停止共享。
- Windows 使用 GraphicsCapturePicker 和 Windows.Graphics.Capture，需要支持光标控制的系统，遵循窗口的系统捕获排除设置。
- Linux 使用 ScreenCast 门户、PipeWire 和 GStreamer 的 pipewiresrc。没有授权不会直接连接设备。
- Web 使用安全上下文中的 `getDisplayMedia`，浏览器也可能提供标签页。光标选项是否生效由浏览器决定。Linux 和 Web 的窗口设置不支持 `ExcludeFromCapture`。

## 外部帧

`ui.frames(sc, parent, () => Some(source), alt="预览", layout~, fit=Contain)` 返回节点和状态读取函数。把固定像素尺寸的来源放在作用域里，换尺寸或设备后重建来源。首帧前为 `Empty`，成功后为 `Showing`。尺寸越界、宿主不支持或设备丢失分别为 `InvalidSize`、`Unsupported`、`DeviceLost`。没有新帧时保留上一帧，不轮询。提交只更新绘制。外部帧应为正向、不透明的 sRGB 图像。与播放器共用 GPU 表面，允许 GPU 内复制，NativeBit 不读回像素。

桌面使用 `@video.native_frames(width, height, attach)`。在 attach 内把借用的句柄传给 C 生产者，跨调用保存时用 [nb_frames_retain / release](../platform/common/nb_frames.h)。提交 `nb_frames_offer(f, seq, kind, object, done, ctx)`，序号从 1 递增。返回非零时生产者保留所有权，无回调。返回 0 后等 done 才能复用，丢帧、关闭、失败也恰好回调一次。回调可在任意线程执行，不能进入 MoonBit。只排队最新一帧。卸载后迟到的提交返回 CLOSED。

- macOS 交付已写完的单平面 BGRA8 IOSurface 或带 IOSurface 的 CVPixelBuffer。Metal 读完才归还。
- Windows 使用同显卡的 BGRA8 UNORM 单层单采样 D3D11 共享 NT 句柄。生产者释放键 1，导入零等待，忙则返回 BUSY。成功后生产者可关句柄，复用纹理前重新取得键 0。设备丢失后重建。
- Linux 在 UI 线程调用 `nb_frames_current(f)`，用该上下文的 GL_TEXTURE_2D 名称转成 void 指针提交，格式为 GL_SRGB8_ALPHA8，首行在 y=0。只允许同一上下文按序复用，不接外部上下文或 dma-buf。
- Web 使用 `@web.web_frames(width, height, attach)`，把编号交给同页 `connectVideo` 返回的适配器，调用 `adapter.offer(id, seq, image)`。`Accepted` 后独占 VideoFrame 或 ImageBitmap，绘制或丢弃时自动 close。浏览器自行决定内部转换。

`Ui::video` 在布局盒子里播放本地文件或 HTTPS 视频。画面和图片一样经过外部表面绘制，可随页面滚动、缩放和裁切。按钮、字幕和菜单可以画在视频上方。应用负责提供控件和可访问名称。

Linux 用 GStreamer playbin 播放本地文件或 HTTP、HTTPS 地址。appsink 保留最新的 BGRA 帧，由界面线程上传到当前代的表面。暂停定位后也能显示目标帧。系统缺少播放器或所需的解码插件时返回 `MissingDecoder`，文件损坏时返回 `LoadFailed`。安装包见[运行库表](sound.md#linux-运行库)。已用软件解码验证本地 H.264 文件，未验证远程流和硬件解码。

## 播放和定位

桌面应用在入口的 `moon.pkg` 导入 `"z23cc/nativebit/platform/video"`，把 `@video.native_video()` 传给界面。下面的 `port` 就是这个值。macOS 和 Windows 分别使用 `run_signal` 和 `run_signal_windows`。

```moonbit
let paused = sc.signal(true)
let (_, player) = ui.video(
  sc, parent, port,
  () => @signal.MediaWish::new("clip.mp4", paused=paused.get()),
  alt="晨光越过山脊",
  poster=() => @signal.ImageSource::Data("dawn", poster_bytes),
  layout=@engine.LayoutStyle::default().with_w(Pt(320.0)).with_h(Pt(180.0)),
  radius=12.0,
)
ui.button(sc, parent, 1UL, () => {
  if player.state().error is Some(_) { "重试" }
  else if player.state().ended { "重播" }
  else if paused.get() { "播放" } else { "暂停" }
}, () => {
  if player.state().error is Some(_) {
    player.retry() |> ignore
    paused.set(false)
  } else if player.state().ended {
    player.seek(0.0) |> ignore
    paused.set(false)
  } else {
    paused.set(!paused.get())
  }
}) |> ignore
```

给盒子指定尺寸。`fit` 与[图片](images.md)相同，默认 `Contain` 完整显示，另有 `Cover`、`Fill` 和 `Natural`。暂停是初始状态，首次播放或定位之前只显示封面，没有封面就显示 `alt`。暂停后保留最后一帧。纯音频或定位到只有声音的部分时显示封面。macOS 的 `--nb-snapshot` 始终使用封面，不启动播放器。

`MediaWish` 表示应用想要的设置。`src` 改变会关闭旧播放器并清空进度。默认 `muted=false`、`volume=1.0`、`rate=1.0`、`repeat=false`。音量限制在 0 到 1，速率应为系统支持的正数。静音和音量不依赖新画面。

`player.state()` 读取播放器的报告。时间以秒计，播放时进度约每 250 毫秒更新一次。滑块只在用户操作时调用 `player.seek(seconds)`，把它返回的编号与 `completed` 比较即可判断定位是否完成。连续拖动只确认最新一次定位。定位可能产生新画面、复用已有画面或落在无画面的区间，三种结果都会确认编号。不要把进度报告回写成定位请求。

| 字段 | 含义 |
|---|---|
| `time`、`duration` | 当前位置和总时长，时长未知时为 0 |
| `width`、`height` | 按显示方向和像素宽高比修正后的画面尺寸，首帧前为 0 |
| `buffering` | 等待播放数据或定位结果，暂停定位时也会置为真 |
| `ends`、`ended` | 到达片尾的次数和是否已停在片尾。循环时自动回到开头 |
| `error` | `LoadFailed` 无法加载、`UnsupportedFormat` 格式不支持、`Network` 网络失败、`AutoplayBlocked` 浏览器阻止播放、`MissingDecoder` 播放器或解码器不可用、`NoAudioDevice` 音频文件在没有声音输出设备的 Windows 上无法播放 |

播放器等待首帧或定位时，连续 10 秒没有进展会报告 `MissingDecoder`。宿主正在等待网络数据时，时限延长到 60 秒，超时报告 `Network`。收到时长、完成定位或恢复显示后重新计时，暂停定位时由播放器在数据变化时唤醒窗口，并保留超时期限。Windows 已有数据时须继续读取视频流，直到定位完成。暂停稳定后或隐藏时不请求帧。

错误会显示在画面和辅助功能名称中。可以换源，或调用 `player.retry()` 重建同一来源的播放器。它返回递增编号，同一帧的多次重试只执行最后一次。切换暂停状态不会清除错误。浏览器可能无法区分文件不存在、跨域拒绝和不支持的资源，此时统一报告 `LoadFailed`。macOS 本地文件不存在时也报告该错误。未展示的窗口和完全移出裁剪区的画面暂停播放，重新显示时读取最新设置并补上最后的进度和画面。图形设备重建后，播放器从最近采样的位置恢复。移除节点立即停音。播放中没有空闲表面槽位时可跳帧，暂停和定位的最后一帧会等槽位释放。

## 视频控制条

四端使用同一套控制条，Web 不显示浏览器自带的播放栏。

把 `ui.video` 返回的画面节点和播放器交给 `ui.video_controls(sc, parent, key, player, () => wish.get(), w => wish.set(w), video=frame, motion=ui.driver.surface_ext())`。两者共用同一个 `MediaWish`。播放、静音、音量和倍速更新它，拖动进度条直接定位。方向键每次移动 5 秒，翻页键移动总时长的十分之一。

有缓冲信息时传 `buffered=() => end_seconds`，已播放和已缓冲的部分共用一条轨道。播放器本身不报告缓冲终点。提供 `on_fullscreen` 才会出现全屏按钮。宽度不足 560 点时收起时钟和音量滑杆，不足 400 点再收起全屏按钮。

播放时，指针停在画面上 2.5 秒后控制条隐藏。移动指针、按下鼠标或按键可再次显示。焦点或指针留在控制条内、暂停、播放结束或出错时保持可见。传入 `motion` 可遵循减少动态效果设置，传入 `screen_reader` 可在读屏时保持可见。

## 从视频取静止画面

时间轴的缩略图、文件列表的封面和导出一帧不需要播放器。桌面传 `@video.native_stills()`，Web 传 `@web_signal.web_stills()`，其页面接入与播放器相同，也用 `connectVideo`。

```moonbit
let cancel = driver.video_stills(
  sc, stills, "clip.mp4", [0.0, 12.5, 60.0],
  (i, result) => match result {
    Ok(still) => thumbs[i].set(Some(still.picture))
    Err(error) => notes[i].set(error.message())
  },
  longest_side=240,
)
```

- 每个时间恰好回答一次，按传入的顺序逐张返回，函数返回之前不会回调。一次只解码一张，可以一次传很多时间。每个窗口最多同时打开四个视频，其余的排队，30 秒的时限从各自第一次提问开始。调用返回的函数或结束作用域即取消，之后不再回调。窗口隐藏时暂停，重新显示后继续。
- `still.picture` 是不透明、已按拍摄方向转正、像素为正方形的 `@engine.PixelBuffer`，与[画布](images.md)、PDF 和截图使用同一类型。显示时在 `driver.canvas` 的回调里返回它，保存时用 `@vector.Bitmap::from_bytes(p.width_px, p.height_px, p.pixels).png()`。`longest_side` 限制长边，短边按比例取整且至少为 1，小视频不放大，上限为 8192。带透明度的视频画在黑色上。
- `still.time` 是系统报告的画面时间，Windows 偶尔没有新画面时返回上一张，时间也是那一张的。Linux 报告画面结束处的时间作为最后一张的时间。
- `still.duration` 是视频总长，未知时为 0。先取时间 0 即可得到总长，再计算其余的时间。
- 默认允许返回附近的关键帧，长视频中更快。`exact=true` 返回该时刻的画面。Windows 和 Web 没有这种快速方式，总是定位到准确的时间，macOS 和 Linux 由系统选择附近的关键帧。
- 负数按 0 处理。画面结束时或之后的时间都返回最后一张，声音更长时也一样。NaN 和无穷只让这一项返回 `LoadFailed`。
- 每一项各自报告 `MediaError`。只有声音的文件报告 `UnsupportedFormat` 或 `LoadFailed`。连续 30 秒没有回答时，这一项和剩下的都报告 `Network`。Web 跨域地址未允许匿名 CORS 时报告 `LoadFailed`。

macOS 使用 AVAssetImageGenerator。Linux 使用不含声音的暂停 playbin，缺少 videoflip 插件时不转正，侧放且像素不是正方形的视频得到的画面较小，比例不变。Linux 第一次取关键帧时会先解码最后一段来确定画面在哪里结束，关键帧间隔很长的 4K 视频可能要几秒。Windows 使用静音的 Media Engine，在界面线程读回一张缩好的画面。第一次取画面结束之后的时间时，会在后台从文件中读出最后一张画面的时间，不解码。三个桌面宿主和两种浏览器引擎的测试使用同一段视频，未验证远程地址。

## 宿主和资源

macOS 按需加载 AVFoundation，将 HLG、PQ 等输入转换为 BT.709。常规画面直接通过 Metal 复制到表面，旋转或非方形像素的画面先由 Core Image 在 GPU 上校正。Windows 按需加载 Media Foundation，通过 D3D11 写入表面，缺少媒体功能的系统可能无法播放。Windows 的定位与颜色测试使用 WARP 软件渲染，尚未验证硬件显卡。桌面可传本地路径或 HTTPS 地址，不接受 UNC、设备路径和 `file:` 地址。相对路径按创建 `native_video()` 时的进程工作目录解析，发布时需随应用携带资源。各端的编码格式由系统决定。

Web 入口使用 `SignalWebEntry::with_surfaces` 和 `@web_signal.web_video()`。在 `web/app.mjs` 使用下面的固定导入路径，运行和打包命令会复制适配器。

```js
import { startApp } from "./js/nb_web_host.mjs";
import { connectVideo } from "./js/video.mjs";

await startApp(canvas, mirror, wasmURL, { setup: connectVideo });
```

同时需要[图片解码器](images.md#各平台的宿主)时，在同一个 `setup(context)` 中连接两个适配器，合并它们的 `imports`，退出时调用两者的 `dispose()`。浏览器使用 `<video>` 和 Canvas。跨域 HTTPS 资源需允许匿名 CORS 请求。本地文件需先通过 `URL.createObjectURL(file)` 生成地址，换源或卸载后由应用释放。浏览器可能要求用户先点击播放。

在源码仓库根目录运行 `NATIVEBIT_CATALOG_PAGE=309 moon run --target native apps/catalog_mac` 可以试用播放、暂停、循环和拖动定位。示例的四秒无声短片由 `scripts/make_catalog_video.py` 绘制，重建时需要带 libx264 的 FFmpeg。
