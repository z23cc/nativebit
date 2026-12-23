# 图片与画布

普通的 Signal 窗口可以直接显示图片和逐像素绘制的画布，不需要自己安装 `WorkbenchExt`。[图片示例](../examples/image_demo/app.mbt)在一个窗口里放了画布、PNG、JPEG、GIF 和失败时的占位。

```sh
moon run --target native examples/image_demo_mac
moon run --target native examples/image_demo_mac -- --nb-snapshot /tmp/images.png
```

第二条命令等图片解码完再写截图，最多等 10 秒，超时返回 `ImagesNotLoaded`。目标文件必须尚不存在。

## 显示一张图片

```moonbit
ui.image(
  sc,
  parent,
  () => @signal.ImageSource::Data("avatar", avatar_png),
  alt="Ada 的头像",
  fit=Cover,
  radius=12.0,
  layout=@engine.LayoutStyle::default().with_w(Pt(96.0)).with_h(Pt(96.0)),
)
```

来源函数是响应式读取。它读到的信号变化后，节点会换成新图片。

| 来源 | 用法 |
|---|---|
| `Data(key, bytes)` | 手上已有文件字节。同一个键始终代表同一张图片 |
| `ImageSource::bytes(bytes)` | 不想起名时，用内容哈希作键 |
| `Key(key)` | 字节已用 `ImageCache::put` 交给缓存 |
| `Load(key, loader)` | 缓存里没有、并且图片进入可见范围时才调用 `loader`。它在 UI 线程收到一个回调，可以立即或稍后用 `Ok(bytes)` 或 `Err(message)` 回答 |

`fit` 决定图片怎样放进盒子。

| 值 | 结果 |
|---|---|
| `Contain` | 完整显示，默认值 |
| `Cover` | 铺满盒子，超出部分两侧均匀裁掉 |
| `Fill` | 拉伸到盒子大小 |
| `Natural` | 一个图片像素占一点，居中裁切，对应 CSS 的 `none` |

`layout` 中留作 `Auto` 的一边按图片比例计算，两边都是 `Auto` 时使用图片自身的尺寸。尺寸来自文件头，图片解码之前盒子就已经是最终大小。`alt` 交给辅助技术朗读，纯装饰图片传空字符串。加载中和失败时显示输入框底色，失败后再加上 `alt` 文字。要换成自己的内容，传入 `placeholder`，它会收到 `Loading(info)` 或 `Failed(error)`，错误变化时重新构建。

自己组合控件时，用 `SceneDriver::bind_image` 把图片绑到节点，再读取它返回的状态。

| 状态 | 含义 |
|---|---|
| `Loading(None)` | 还没有字节，或尺寸要等解码后才知道 |
| `Loading(Some(info))` | 已知尺寸和帧数，还没有解码 |
| `Shown(info)` | 已经解码。滚出视口后仍保持这个状态 |
| `Failed(error)` | 无法显示，原因见下一节 |

## 什么时候加载和解码

窗口显示到节点的任何一部分时，才会调用加载函数并解码。长列表中看不见的图片不加载，也不占表面。可见的图片最先解码，其次是动图的下一帧，最后是只为布局取尺寸的图片。所有解码共用四个名额。

尺寸依赖图片的节点是例外：它在视口外也会请求字节，以便算出布局。文件头能给出尺寸时不解码。带 EXIF 的 PNG 和 WebP 只有解码器知道是否需要旋转，这时才会提前解码。`Ui::image` 会自动处理。直接使用 `bind_image` 时，用 `auto_size=true` 说明布局跟随图片。节点在显示图片前没有大小时，用 `frame` 指定判断可见性的外层节点。

## 格式与错误

[ImageError](../packages/nativebit/engine/image_port.mbt) 区分失败的原因。

| 错误 | 含义 |
|---|---|
| `UnknownFormat` | 开头不是 PNG、JPEG、WebP 或 GIF |
| `Unsupported(format)` | 系统没有这种格式的解码器 |
| `TooLarge(width, height)` | 超过像素上限，没有开始解码 |
| `Corrupt` | 文件损坏 |
| `OutOfMemory` | 内存或显存不足 |
| `NotLoaded(message)` | 加载函数返回了错误，或这个键没有字节 |
| `Unavailable` | 窗口没有解码器，或不接受表面。此时不加载、不解码，也不占内存 |

解码前先读文件头。超过 `max_pixels` 的文件会在解码器分配内存之前被拒绝，默认上限为 67,108,864 像素。解码在 UI 线程之外进行。结果按 EXIF 方向转正。长边超过 `max_side` 时按比例缩小，默认 2048 像素，需要更清晰的大图时调高它。

| 平台 | 解码器 | WebP |
|---|---|---|
| macOS | ImageIO | 支持 |
| Windows | WIC | 需要系统安装 WebP 扩展，否则返回 `Unsupported(Webp)` |
| Web | `createImageBitmap`，动图用 `ImageDecoder` | 支持 |

## 缓存

每个窗口自带一个缓存，用 `driver.image_cache()` 取得。它保存键到已解码表面的对应关系，同一个键同时被多处请求时只解码一次。默认预算 128 MiB，包括表面和原始文件，每个文件只计一次。

超出预算后，从最久没有显示的图片开始释放：

- 没有节点使用的图片连同文件一起删除。
- 节点还在、但滚出视口的图片只交出表面，保留文件、尺寸和 `Shown` 状态，布局不会跳动。再次可见时重新解码。
- 任何一个窗口正在显示的图片始终保留，`put` 提供的文件也不会因预算删除，因此用量可能超过预算。

多个窗口要共用图片时，创建一个 `ImageCache::new(budget_bytes=...)`，在各窗口的 `Ui::image` 中传给 `cache`。同一张图片只解码一次，也只占一份表面。窗口里最后一个使用这个缓存的节点卸载后，窗口就不再使用它。最后一个窗口离开时，缓存交出全部表面，只留下文件。因此为单个页面创建的缓存会随页面一起释放。

- `put(key, bytes)` 提供或替换图片，正在显示它的节点会更新。文件保留到 `remove`。
- `reload(key)` 重新加载，用于失败后重试。
- `remove(key)` 删除这个键。正在显示它的节点继续显示原图，直到换图或卸载。之后再用同一个键提供的图片与它无关。
- `used_bytes()` 和 `length()` 返回当前用量。

## 动图

GIF 只在可见时播放。滚出视口、被隐藏或窗口被遮挡后停在当前帧，再次显示时从这一帧继续。期间表面若已交给预算，则从第一帧重新播放。系统开启“减弱动态效果”时只显示静止画面。截图始终使用第一帧。延迟不超过 10 毫秒的帧按 100 毫秒显示，与浏览器一致。

Web 上播放第一帧以后的画面需要 `ImageDecoder`。没有它的浏览器停在第一帧。

## 画布

`Ui::canvas` 把一个绘制函数的像素显示在节点上。

```moonbit
ui.canvas(
  sc,
  parent,
  size => {
    let out = size.buffer()
    for y in 0..<size.height_px() {
      for x in 0..<size.width_px() {
        out.set(x, y, color_at(x, y, level.get()))
      }
    }
    out
  },
  alt="音量波形",
  layout=@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(120.0)),
)
```

尺寸以设备像素计，`size.scale()` 是每点的像素数。`size.buffer()` 返回一块清空的缓冲区，尺寸不变时重复使用，不要在函数外保留。也可以返回自己的 [PixelBuffer](../packages/nativebit/engine/pixel_port.mbt)，用 `PixelBuffer::from_pixels(width, height, stride, bytes)` 包装已有的预乘 Alpha BGRA8 字节。宽高不为正、行跨度放不下一行或字节不够时，它返回 `None`。大小不同的缓冲区会被拉伸到节点大小。

绘制函数在提交帧之前运行，每帧最多一次。以下情况会重绘：

- 上次读取的信号变化
- 节点的像素尺寸或窗口缩放变化
- 图形设备丢失后恢复

节点隐藏、滚出视口或大小为零时不会运行。期间的多次变化在重新显示时合并为一次绘制。缓冲区超过表面的边长上限，或没有显存时，画布停止绘制，等尺寸、图形设备或读取的信号变化后再试。节点卸载或窗口关闭时释放表面。画布节点的 `bg` 会从透明像素处透出，边框和阴影不绘制。

## 只更新一部分像素

绘制函数每次提交整块画布。需要局部更新时直接使用像素端口，例如视频或终端画面。

```moonbit
guard driver.surface_host() is Some(host) else { return }
let pixels = host.pixels()
guard pixels.create(640, 360) is Some(surface) else { return }
pixels.upload(surface, { x: 0, y: 32, w: 640, h: 16 }, rows, offset=0, stride=640 * 4)
|> ignore
driver.surface_ext().bind_surface(node, () => {
  Some({ surface, fit: Stretch, straight_alpha: true })
})
```

`upload` 接收预乘 Alpha 的 BGRA8，其余像素保持不变。端口保存的是直通 Alpha，所以显示时要设置 `straight_alpha: true`。返回 `false` 表示这次没有写入。所有缓冲区都在等待上屏时也会这样，下一帧重试即可。`device_gen()` 变化后，旧表面已经失效，需要重新创建。自己创建的表面用 `release` 释放。

## 各平台的宿主

| 宿主 | 如何启用 |
|---|---|
| macOS、Windows 的 `run_signal` 和 `run_signal_windows` | 自动提供 |
| `HeadlessWindows` | 自动提供模拟端口，用 `pixels()`、`images()` 和 `icons()` 检查 |
| macOS `--nb-snapshot` | 自动提供，按 1 倍缩放绘制 |
| Web | 入口改用 `SignalWebEntry::with_surfaces` |

没有图片、画布或图标的窗口不会安装扩展，也不会轮询或发送额外的数据包。Web 上未启用的入口不链接这些代码。

Web 入口显示图片文件时，还要传入解码端口：

```moonbit
let driver : @host.SignalWebEntry[App] = @host.SignalWebEntry::with_surfaces(
  app => app.host(),
  images=@web_core.WebImagePort::new(),
)
```

然后在 `web/app.mjs` 中连接解码模块，运行和打包命令会按这个固定路径复制它：

```js
import { startApp } from "./js/nb_web_host.mjs";
import { connectImages } from "./js/image_decoder.mjs";

await startApp(canvas, mirror, wasmURL, { setup: connectImages });
```

只用画布时省去这两步。接口见 [Web ABI](../platform/web/WEB_ABI.md#11-optional-image-decoder)。

自定义宿主在第一帧之前调用 `driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, icons~, images~)))`，关闭窗口时传入 `None`。

## 已知限制

- 画面中有表面时，每次更新仍会重绘整个窗口。
- 桌面端的每个表面有三块缓冲区，每像素占 12 字节。Web 为 4 字节。
- 单个表面的边长上限为桌面 16,384 像素、Web 8,192 像素。
- 节点使用中的图片始终保留原始文件，超出预算也不会释放。
- 辅助技术目前把图片读作带标签的分组，还没有专用的图片角色。
- Windows 不读取嵌入的颜色配置文件，图片按 sRGB 显示。
