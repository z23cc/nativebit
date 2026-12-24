# 视频

`Ui::video` 在布局盒子里播放本地文件或 HTTPS 视频。画面和图片一样经过外部表面绘制，可随页面滚动、缩放和裁切。按钮、字幕和菜单可以画在视频上方。应用负责提供控件和可访问名称。

## 播放和定位

桌面应用在入口的 `moon.pkg` 导入 `"z23cc/nativebit/platform/video"`，把 `@video.native_video()` 传给界面。下面的 `port` 就是这个值。macOS 和 Windows 分别使用 `run_signal` 和 `run_signal_windows`。

```moonbit
let paused = sc.signal(true)
let (_, player) = ui.video(
  sc, parent, port,
  () => @signal.VideoWish::new("clip.mp4", paused=paused.get()),
  alt="晨光越过山脊",
  poster=() => @signal.ImageSource::Data("dawn", poster_bytes),
  layout=@engine.LayoutStyle::default().with_w(Pt(320.0)).with_h(Pt(180.0)),
  radius=12.0,
)
ui.button(sc, parent, 1UL, () => {
  if player.state().ended { "重播" } else if paused.get() { "播放" } else { "暂停" }
}, () => {
  if player.state().ended {
    player.seek(0.0) |> ignore
    paused.set(false)
  } else {
    paused.set(!paused.get())
  }
}) |> ignore
```

给盒子指定尺寸。`fit` 与[图片](images.md)相同，默认 `Contain` 完整显示，另有 `Cover`、`Fill` 和 `Natural`。暂停是初始状态，首次播放或定位之前只显示封面，没有封面就显示 `alt`。暂停后保留最后一帧。macOS 的 `--nb-snapshot` 始终使用封面，不启动播放器。

`VideoWish` 表示应用想要的设置。`src` 改变会关闭旧播放器并清空进度。默认 `muted=false`、`volume=1.0`、`rate=1.0`、`repeat=false`。音量限制在 0 到 1，速率应为系统支持的正数。静音和音量不依赖新画面。

`player.state()` 读取播放器的报告。时间以秒计，播放时进度约每 250 毫秒更新一次。滑块只在用户操作时调用 `player.seek(seconds)`，把它返回的编号与 `completed` 比较即可判断定位是否完成。连续拖动只确认最新一次定位。不要把进度报告回写成定位请求。

| 字段 | 含义 |
|---|---|
| `time`、`duration` | 当前位置和总时长，时长未知时为 0 |
| `width`、`height` | 已显示画面的像素尺寸，首帧前为 0 |
| `buffering` | 播放中正在等待数据 |
| `ends`、`ended` | 到达片尾的次数和是否已停在片尾。循环时自动回到开头 |
| `error` | `UnsupportedFormat` 格式不支持、`Network` 网络失败、`AutoplayBlocked` 浏览器阻止播放、`MissingDecoder` 播放器或解码器不可用 |

播放器等待首帧或定位时，连续 10 秒没有进展会报告 `MissingDecoder`。宿主正在等待网络数据时，时限延长到 60 秒，超时报告 `Network`。收到时长、完成定位或恢复显示后重新计时，暂停和隐藏期间不单独设定时器。

错误会显示在画面和辅助功能名称中。可以换源，或把暂停状态从真改为假重试。未展示的窗口和完全移出裁剪区的画面暂停播放，重新显示时读取最新设置。移除节点立即停音。播放中没有空闲表面槽位时可跳帧，暂停和定位的最后一帧会等槽位释放。

## 宿主和资源

macOS 按需加载 AVFoundation，通过 Metal 复制到表面。Windows 按需加载 Media Foundation，通过 D3D11 写入表面，缺少媒体功能的系统可能无法播放。桌面可传本地路径或 HTTPS 地址。相对路径按进程工作目录解析，发布时需随应用携带资源。各端的编码格式由系统决定。

Web 入口使用 `SignalWebEntry::with_surfaces` 和 `@web_signal.web_video()`。在 `web/app.mjs` 使用下面的固定导入路径，运行和打包命令会复制适配器。

```js
import { startApp } from "./js/nb_web_host.mjs";
import { connectVideo } from "./js/video.mjs";

await startApp(canvas, mirror, wasmURL, { setup: connectVideo });
```

同时需要[图片解码器](images.md#各平台的宿主)时，在同一个 `setup(context)` 中连接两个适配器，合并它们的 `imports`，退出时调用两者的 `dispose()`。浏览器使用 `<video>` 和 Canvas。跨域 HTTPS 资源需允许匿名 CORS 请求。本地文件需先通过 `URL.createObjectURL(file)` 生成地址，换源或卸载后由应用释放。浏览器可能要求用户先点击播放。

在源码仓库根目录运行 `NATIVEBIT_CATALOG_PAGE=309 moon run --target native apps/catalog_mac` 可以试用播放、暂停、循环和拖动定位。示例的四秒无声短片由 `scripts/make_catalog_video.py` 绘制，重建时需要带 libx264 的 FFmpeg。
