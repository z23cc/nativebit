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

`layout` 中留作 `Auto` 的一边按图片比例计算，两边都是 `Auto` 时使用图片自身的尺寸。尺寸来自文件头，图片解码之前盒子就已经是最终大小。`max_w` 让图片变窄时保持比例，高度随之减小。`alt` 交给辅助技术朗读，纯装饰图片传空字符串。加载中和失败时显示输入框底色，失败后再加上 `alt` 文字。要换成自己的内容，传入 `placeholder`，它会收到 `Loading(info)` 或 `Failed(error)`，错误变化时重新构建。

自己组合控件时，用 `SceneDriver::bind_image` 把图片绑到节点，再读取它返回的状态。

| 状态 | 含义 |
|---|---|
| `Loading(None)` | 还没有字节，或尺寸要等解码后才知道 |
| `Loading(Some(info))` | 已知尺寸和帧数，还没有解码 |
| `Shown(info)` | 已经解码。滚出视口后仍保持这个状态 |
| `Failed(error)` | 无法显示，原因见下一节 |

## 图片调色

为 `Ui::image` 传入 `matrix=() => @engine.PictureMatrix::new(brightness=0.9, contrast=1.1, grayscale=0.6)`。
亮度、对比度的范围是 0 到 8，默认均为 1。灰度范围是 0 到 1，默认是 0。
三项合成一张 4×5 矩阵，在去预乘的 sRGB 上计算，最后截到显示范围并保留透明度。
更改参数只重绘这张图片，不改缓存、占位符和布局。见目录第 304 页。

网页入口从 `./js/box_effects.mjs` 导入 `boxEffects`，传入 `startApp` 的选项。
WebGL 2 不可用、上传失败或宿主没有启用调色时显示原图。
读取渲染包时，穷举 `SidecarEntry` 需要处理新增的 `PictureQuad`。

## 按网址显示图片

导入 `z23cc/nativebit/picture`。每窗口创建一个加载器，复用[已绑定的 HTTP 端口](phase7.md#71-http)返回的 `send`。在桌面端再导入 `z23cc/nativebit/platform/desktop_picture`，用服务总线和应用标识建立磁盘缓存。

```moonbit
let disk = @desktop_picture.disk(bus, "org.example.reader")
let pictures = @picture.Pictures::new(driver, scope, send, disk~)
let avatar = pictures.source(url)
```

把 `() => avatar` 传给 `ui.image`。给 `ui.text_view` 或 `ui.rich_editor` 传 `image=p => Some(pictures.source(p.url))`，两者共用窗口的图片缓存。只给可信内容接入自动下载。Web 省去 `disk`，使用浏览器缓存。

- 默认只读 HTTPS。桌面端最多跟随 5 次跳转，禁止 HTTPS 降级到 HTTP，仍按原网址缓存。Web 交给浏览器跟随，HTTPS 页面受混合内容限制，HTTP 页面只用于开发。开发时传 `loopback=true` 可读 `http://127.0.0.1`。单张默认限 8 MiB（`limit`），解码仍受像素上限约束。HTML 响应显示失败占位。
- 同一网址只请求一次，最后一个节点移除时取消。默认同时处理 4 张（`capacity`），先处理可见图片。网络错误、超时和 5xx 最多再试两次，分别等待 250 和 500 毫秒。4xx 不自动重试。手动重试用 `pictures.retry(url)`。
- 内存缓存未命中时才读磁盘。缓存位于 macOS 的 `~/Library/Caches`、Windows 的 `%LOCALAPPDATA%` 或 Linux 的 `$XDG_CACHE_HOME`（默认 `~/.cache`）下，子目录名为 `nb-应用标识.pictures`。默认 64 MiB（`budget`），按写入时间先淘汰最旧的文件。读写在后台排队，用地址哈希命名，临时文件写完再替换。校验失败会重新下载。
- `max-age` 内可复用，`no-cache` 或过期后用 ETag 和 Last-Modified 请求验证，304 复用原图。`no-store` 或带 `Vary: *` 的响应不写入磁盘。加载器使用固定请求头，`Vary: Accept-Encoding` 等具名字段允许缓存。

### 显示下载进度

`pictures.progress(url)` 是响应式读取，返回 `Received?`，其中 `bytes` 是已收字节，`total` 是总字节。

```moonbit
let got = () => pictures.progress(photo_url)
ui.progress(
  sc, parent, 21UL, "下载照片",
  () => match got() {
    Some({ bytes, total: Some(total) }) => (bytes.to_double() / total.to_double()).to_float()
    _ => 0.0
  },
  indeterminate=() => !(got() is Some({ total: Some(_), .. })),
)
```

- 服务器接受请求后才有值。排队、等待应答、两次重试之间、从内存或磁盘读取时都是 `None`，收完或取消后立刻变回 `None`。重试从 0 开始计。
- 服务器没有给出长度，或响应经过压缩时，`total` 是 `None`。Web 跨域响应若没有公开压缩头，`total` 会先是压缩后的长度，收到的字节超过它后变成 `None`。
- 数值最多每 100 毫秒通知一次。同一网址的所有节点读到同一个值。一个窗口用一个加载器，另一个加载器的下载不计入。两个加载器共用一个请求时，后加入的 `prefetch_then` 会提前收到 `Ready`。

### 提前加载下一页

`pictures.prefetch(url)` 返回 `Some(cancel)`，按需调用 `cancel()` 放弃这次预取。只取文件字节，显示时才解码。与 `pictures.source(url)` 共用内存、磁盘和同一请求，可见节点优先。已缓存时取消无效果，多个调用方中只有最后一个离开才会取消下载。窗口作用域销毁时一并停止。

要知道结果时改用 `pictures.prefetch_then(url, done)`。`done` 只调用一次，在窗口之后的一轮里收到以下之一。只有窗口已经关闭时，调用当场就收到 `GivenUp`：

| 结果 | 含义 |
|---|---|
| `Ready` | 文件已在缓存里，包括本来就有和加入他人请求的情况 |
| `Failed(reason)` | 下载失败、网址不被接受、排队已满，或这张图之前已经失败，要先调用 `retry`。`reason` 与 `ImageError::NotLoaded` 的文字相同，如 `HTTP 404` |
| `GivenUp` | 调用了返回的取消函数，窗口关闭，或图片被 `retry`、`remove` 重新开始 |

下面的规则针对 `prefetch`。不接受的网址、已销毁的窗口或排队数已达到 32 且需要新排队的请求返回 `None`。可见节点不受这个排队限制。仅适用于普通网址图片，网页的 `ui.web_image` 使用浏览器自己的缓存。

### 只要尺寸

`pictures.measure(url, done)` 不显示图片也能得到它转正后的尺寸，回调收到 `Ok(ImageInfo)` 或 `Err(ImageError)`。它与显示用的是同一次请求和同一份缓存，之后显示这张图不会再下载。返回的函数用于取消，取消或窗口关闭后不再回调。

```moonbit
pictures.measure(photo_url, size => if size is Ok(info) { ratio.set(info.width_px, info.height_px) })
```

文件会完整下载。只读文件头就停止会让缓存里没有可用的文件，显示时还要重新请求。文件头说不出尺寸的图片（SVG、带 EXIF 的 PNG 和 WebP 等）由解码器给出。

## 什么时候加载和解码

窗口显示到节点的任何一部分时，才会调用加载函数并解码。长列表中看不见的图片不加载，也不占表面。可见的图片最先解码，其次是动图的下一帧，最后是只为布局取尺寸的图片。所有解码共用四个名额。

尺寸依赖图片的节点是例外：它在视口外也会请求字节，以便算出布局。文件头能给出尺寸时不解码。带 EXIF 的 PNG 和 WebP 只有解码器知道是否需要旋转，这时才会提前解码。`Ui::image` 会自动处理。直接使用 `bind_image` 时，用 `auto_size=true` 说明布局跟随图片。节点在显示图片前没有大小时，用 `frame` 指定判断可见性的外层节点。

## 格式与错误

[ImageError](../packages/nativebit/engine/image_port.mbt) 区分失败的原因。

| 错误 | 含义 |
|---|---|
| `UnknownFormat` | 开头不是 PNG、JPEG、AVIF、JPEG XL、WebP、GIF 或 SVG |
| `Unsupported(format)` | 系统没有这种格式的解码器 |
| `TooLarge(width, height)` | 超过像素上限，没有开始解码 |
| `TooComplex(message)` | SVG 要求的计算或内存超过单个文件的上限，`message` 说明是哪一项 |
| `Corrupt` | 文件损坏 |
| `OutOfMemory` | 内存或显存不足 |
| `NotLoaded(message)` | 加载函数返回了错误，或这个键没有字节。窗口没有启用 SVG 时也是它，`message` 写明要调用什么 |
| `Unavailable` | 窗口没有解码器，或不接受表面。此时不加载、不解码，也不占内存 |

解码前先读文件头。超过 `max_pixels` 的文件会在解码器分配内存之前被拒绝，默认上限为 67,108,864 像素。解码在 UI 线程之外进行。结果按 EXIF 方向转正。长边超过 `max_side` 时按比例缩小，默认 2048 像素，需要更清晰的大图时调高它。

| 平台 | 解码器 | WebP | SVG |
|---|---|---|---|
| macOS | ImageIO | 支持 | 先调用 `@graphics.install_svg(ui.driver)` |
| Windows | WIC | 需要系统安装 WebP 扩展，否则返回 `Unsupported(Webp)` | 先调用 `@graphics.install_svg(ui.driver)` |
| [Linux](linux.md) | GdkPixbuf | 需要系统安装 WebP 加载器，否则返回 `Unsupported(Webp)` | 先调用 `@graphics.install_svg(ui.driver)` |
| Web | `createImageBitmap`，动图用 `ImageDecoder` | 支持 | 先调用 `@graphics.install_svg(ui.driver)`，文字要另外启用，见 [SVG](#svg) |

### 查询解码能力

AVIF 和 JPEG XL 取决于当前系统安装的解码器。用 `ui.driver.supports_image(Avif, ok => use_avif.set(ok))` 查询，JPEG XL 用 `Jxl`。结果在窗口的 UI 线程上回调。首次查询用一个 1×1 的小样本实际解码，同进程、同格式的查询合并并复用结果。没有查询就不运行探测。应用仍需处理文件本身损坏或超出限制。两种格式的动图都只显示第一帧。

Windows 用 WIC 把内嵌 RGB、灰度、CMYK 的 ICC 配置转换到 sRGB。没有配置或配置损坏、超过 4 MiB、属于 Lab 或命名颜色等不适用类型时，沿用系统的默认像素转换。

### 像素画

`ui.image(..., pixelated=true)` 在任一方向每个解码像素占用超过一个设备像素时采用最近邻采样。原尺寸和缩小时保留平滑滤波。可以把这张图放进 `zoom_pan`，也可以直接给 `media_viewer` 传 `pixelated=true`。不同视图仍可共用一个解码表面。自定义渲染器读取 `SurfaceQuad`、`PictureQuad` 的标志位 `0x200`（`NB_SURFACE_NEAREST`），布局不变。

## 选照片、缩小、上传

`services/shrink` 把一个图片文件变成另一个较小的文件：方向转正，长边不超过 `max_side`，从不放大，不带位置、相机等任何附加信息。共享代码接收 `@shrink.Port`，由入口提供。

```moonbit
fn send_photo(photo : Bytes) -> Unit {
  shrink.shrink(sc, photo, max_side=1600, encoding=Jpeg(80), answer => match answer {
    Ok(small) => upload(@http.Call::new(
      @http.Method::post(), url,
      headers=[("Content-Type", "image/jpeg")],
      body=small.bytes,
    ))
    Err(TooLarge(w, h)) => status.set("照片太大：\{w} × \{h}")
    Err(_) => status.set("无法读取这张照片")
  }) |> ignore
}

let spec = @host.FileDialogSpec::new(allowed_extensions=["jpg", "jpeg", "png", "heic"])
driver.begin_file_dialog(sc, driver.window_id(), OpenOne, spec, picked => {
  if picked is Selected([photo, ..]) { read_photo(photo, send_photo) }
}) |> ignore
```

| 入口 | `shrink` | `read_photo(photo, then)` |
|---|---|---|
| 桌面 | `platform/services/shrink` 的 `open(bus)` | `files.read(sc, photo, max_bytes=…, r => if r is Ok(b) { then(b) })`，见[应用文件](files.md) |
| Web | `platform/web_services/shrink` 的 `open()` | 同一个包的 `read(sc, photo, file => if file is Some(b) { then(b) })`，默认最多 64 MiB |

Web 入口还要接上适配器。`takeFile` 只有 `read` 需要，`takePasteFile` 则来自 `pastePng` 选项：

```js
import { startApp, pastePng } from "./js/nb_web_host.mjs";
import { connectShrink } from "./js/shrink.mjs";
const handle = await startApp(canvas, mirror, wasmURL, {
  pastePng,
  setup: ctx => connectShrink({ ...ctx, takeFile: key => handle.takePasteFile?.(key) }),
});
```

- `encoding` 默认 `Jpeg(85)`，质量从 1 到 100，透明处变白。`Png` 保留透明度。结果 `Picture` 含 `bytes`、`width_px` 和 `height_px`。
- 解码、缩放和编码在后台线程进行，Web 上用 Worker。内容安全策略不允许 `blob:` 的 Worker 时改在页面里进行。一个 `Port` 一次处理一张，其余排队，所以整个应用共用一个。
- 返回的函数用于取消，取消或 `scope` 释放后不再回调。系统的一次解码不能中断，下一张要等它结束。Web 会直接停掉 Worker，在页面里解码时同样要等。桌面窗口关闭时，进行中和排队的请求都以 `Unavailable` 结束。Web 页面释放应用后不再回调。
- 像素数超过 `max_pixels`（默认 67,108,864）的图片在分配像素内存之前以 `TooLarge` 拒绝。其他错误与[显示图片](#格式与错误)相同，回调可能在调用当时就到。
- 动图只取第一帧。SVG 返回 `Unsupported(Svg)`。
- 结果按 sRGB 保存。Linux 不换算内嵌的颜色配置，广色域照片会略微偏淡。带 EXIF 方向的 APNG 在 Linux 上也不会转正。

HEIC 照片在 macOS 上可读，其他系统取决于解码器：Windows 需要安装 HEIF 和 HEVC 扩展，Linux 需要 GdkPixbuf 的 HEIF 加载器，浏览器中只有 Safari 可读。读不了时返回 `UnknownFormat`。TIFF 和 BMP 由桌面系统读取，Web 不接受，因为浏览器在解码之前说不出它们的尺寸。

测试中用 `@shrink.Port::new((request, answer) => { answer(Ok(bytes)); () => () })` 代替系统。

## SVG

SVG 在所有平台上都由 `vector` 包绘制，除文字的字形外画面相同，上限也相同，要在每个窗口里启用一次。不调用就不会链接这部分代码，只显示 PNG 的应用不包含解析器和滤镜。Web 应用启用后约增加 311 KB，gzip 后 132 KB。启用之前已经失败的 SVG 不会自动重试，启用后要用 `ImageCache::reload` 重新加载。

```moonbit
@graphics.install_svg(ui.driver) |> ignore
ui.image(sc, parent, () => Data("logo", logo_svg), alt="标志")
```

- 图片按节点的显示大小、窗口缩放和 `Ui::zoom_pan` 的倍数绘制，因此始终清晰，不受 `max_side` 限制。像素数最多等于窗口的像素数，但不少于 400 万，也不超过 1600 万。
- 大小变化后重新绘制。变化停下来才开始画，新图画完之前一直显示旧图。`Shown` 状态不变。
- 在 UI 线程上分段绘制，每帧用 4 毫秒，没有其他更新时用 8 毫秒。读取文件不分段，普通图标在几毫秒内，最坏的文件约占用 0.7 秒。
- 每个文件只读取一次。读取的结果随文件留在缓存里，计入缓存预算，换大小时直接重画。失败的文件不会换个大小再试。
- 自身尺寸来自 `width`、`height` 或 `viewBox`，都没有时为 300 × 150。`width` 和 `height` 按样式表层叠后的结果计算，各平台一致。根元素的 `min-width`、`max-height`、内外边距和边框不影响尺寸。文件头不含尺寸，所以先是 `Loading(None)`。
- `currentColor` 为黑色。需要跟随主题颜色的图标用 `graphics.svg`。
- 文字使用系统字体的轮廓，彩色表情不画。**Web 上要[多做两步](#web-上的-svg-文字)才画文字**，否则 `unsupported` 会列出 `text`。支持的内容见[矢量绘制](vector.md#支持的内容)。不支持的内容会略过，不算失败，可以用 `@graphics.read_svg(ui.driver, source).unsupported` 查看。
- 窗口的字体变化后，含文字的 SVG 会重新读取并重画，画好之前图片暂时空白。不含文字的 SVG 不受影响。

**来自网络的 SVG 按不可信文件处理。它不执行脚本，也不加载文件以外的任何内容**，包括图片、字体和样式表。单个文件的计算量和内存有上限，超过后得到 `TooComplex`，应用可以照常显示占位。

内嵌图片的像素合计最多 1600 万，按文件头计算，在解码之前检查。内嵌的 GIF 不画，因为它的第一帧可能比文件头写的大。相同的图片只算一次。一次解码一张，SVG 换大小重画时不再解码。为此解码后的内嵌图片和读取的结果一起保留，每个 SVG 最多约 64 MB，也计入缓存预算。

Web 上已在 Chromium 和 WebKit 中检查，Firefox 尚未检查。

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

GIF、APNG 和 WebP 动图只在可见时播放。滚出视口、被隐藏或窗口被遮挡后停在当前帧，再次显示时从这一帧继续。期间表面若已交给预算，则从第一帧重新播放。系统开启“减弱动态效果”时只显示静止画面。截图始终使用第一帧。延迟不超过 10 毫秒的帧按 100 毫秒显示，与浏览器一致。

APNG 和 WebP 最多 10,000 帧，循环次数 0 表示无限次。缓存保留文件和当前画面，按需解下一帧。macOS 交给 ImageIO，Web 交给浏览器。Windows 从上次合成处继续，跳帧时最多回到最近一张独立的全幅帧。若没有这种帧，代价与经过的帧数成正比。合成在工作线程按约 6 毫秒分批，帧之间让出线程。一次系统解码不能中断。完成前继续显示上一帧，画布和还原用的备份计入缓存。

Web 上播放第一帧以后的画面需要 `ImageDecoder`。没有它的浏览器停在第一帧。

## 头像

`Ui::avatar` 传入 `image` 后，图片裁成圆形盖住首字母。加载中和失败时仍显示首字母，尺寸始终不变。`Ui::avatar_group` 用 `images` 按位置给出每个人的图片，没有图片的填 `None`。

```moonbit
ui.avatar(sc, row, () => person.name, image=() => person.photo)
```

图片按显示尺寸和窗口缩放解码到接近的大小，长列表不会按原图占用显存。这个大小在挂载时确定，窗口之后移到缩放更高的屏幕不会重新解码。

## 缩放与平移

`Ui::zoom_pan` 是一个视口，里面可以放图片、图纸或带控件的页面。状态放在 `ZoomPan` 里，由调用方创建，工具按钮和菜单可以共用。

```moonbit
let view = @widgets.ZoomPan::new(sc, min=0.1, max=8.0)
ui.zoom_controls(sc, bar, 20UL, view) |> ignore
ui.zoom_pan(
  sc, body, 21UL,
  () => "平面图",
  view,
  (sc, page) => build_plan(sc, page),
  size=() => (1600.0, 1200.0),
  layout={ ..@engine.LayoutStyle::default(), flex_grow: 1.0 },
)
|> ignore
```

- 初始为适合窗口，最大 100%，也不超过 `max`。视口改变大小时继续适合，直到缩放或真正移动了内容。
- `size` 是内容的尺寸，不传时按布局结果测量。
- `scale()`、`offset()`、`visible_rect()`、`is_fitted()` 是响应式读取。`zoom_to`、`zoom_by`、`pan_by`、`fit`、`actual_size`、`center` 用来控制。
- 内容比视口小时居中，比视口大时不会离开边缘。没有回弹，也没有动画。
- 白板、地图这类没有固定大小的内容传 `extent`，即内容坐标里可以显示的矩形，可以从负数开始，也可以随时变大。范围变大时画面不动，适合窗口的状态随之结束，需要时再调用 `fit()`。
- `ZoomPan::new(sc, loose=true)` 让内容的边缘可以移到视口中央，任何一点都能居中。白板一般和 `extent` 一起用。
- `show(rect)` 把内容坐标里的一个矩形移进视口，移动尽量小，放不下时才缩小。
- 一个 `ZoomPan` 同时只控制一个视口，即先挂载的那个。后挂载的视口用自己的状态，等前一个卸载后再接手。
- `enabled` 为 false 时，手势和按键不再缩放和平移，里面的控件照常可用，`ZoomPan` 的方法也仍然有效。

| 操作 | 结果 |
|---|---|
| 滚轮 | 平移。到达边缘后交给外层滚动。触控板的一次滑动连同惯性始终归最先接手的一方，抬手后再滑才会交给别处 |
| Ctrl 或 Command 加滚轮 | 以指针为中心缩放。没有视口接手时，也不会滚动里面的列表。一次滑动是缩放还是平移在开始时就定下，中途松开按键不改变 |
| 拖动 | 平移。从按钮上开始拖动不会触发按钮，在输入框和 `Ui::selectable` 里拖动仍是选择文字 |
| 双击空白处 | 在适合窗口和 100% 之间切换 |
| `+`、`-`、`0`、`1` | 放大、缩小、适合窗口、100% |
| 方向键、Home | 平移、回到中心。`navigation_keys=false` 时只留 Shift 加方向键 |

焦点在内部的输入框时，按键全部交给输入框。键盘焦点移到看不见的控件，或者打字时光标超出视口，视口会平移过去，嵌套的视口从里到外依次平移。用指针按下或选择文字时，视口不动。

文字只排一次，缩放时按显示大小绘制同一份排版结果，所以换行不变，放大后仍然清晰，光标和选区与字形对齐。图片、图标和画布是拉伸的。

自己处理拖动时，`DragEvent` 的 `x`、`y` 是节点布局时的坐标，`window_x`、`window_y` 是窗口坐标。`rect` 和 `track_drag_bounds` 与 `x`、`y` 是同一套坐标。查找指针下的其他节点（`drop_path`）用窗口坐标，判断指针是否在某个区域内用 `track_window_bounds`，它的 `local_point` 把窗口坐标换算成该区域自己的坐标。

`driver.on_pinch(node, e => ...)` 收到节点内的坐标和本次缩放倍数。最内层接受 `Began` 的节点接收后续 `Changed` 和 `Ended` 或 `Cancelled`。macOS 双指轻点两次会单独发送 `Smart`，在适应窗口和原始大小间切换。Windows 和浏览器用 Ctrl 加滚轮表示捏合，无阶段的每次增量都带开始和结束，连续精细增量保持同一目标。把聊天图片放在 `zoom_pan` 内即可在列表中独立缩放。

Web 使用 `SignalWebEntry::with_surfaces`。有缩放区域的应用调用 `input.captureZoom()` 接管 Ctrl 加滚轮和 Safari 捏合手势，否则由浏览器缩放整个网页。

## 图片对比

`ui.compare_view(sc, parent, key, first, second, position, on_position)` 的两个构建函数各接收作用域和容器。默认并排显示。传 `mode=() => Wipe` 时，两幅图重合，分隔线只裁剪第二幅图。传 `mode=() => Overlay` 时，底部滑杆控制第二幅图的不透明度。放在卡片里可沿用默认的横向拉伸布局。

位置从 0 到 1，按阅读方向从起始边计算。拖动手柄或聚焦滑杆后用方向键调整 1%，翻页键调整 10%，Home 和 End 移到两端。`label` 给读屏软件提供名称。

## 图片查看器

`Ui::media_viewer` 在模态层里显示一组图片，需要 `mount_layered_root`。`index` 由调用方保存。

```moonbit
ui.media_viewer(
  sc, 30UL,
  () => open.get(),
  () => photos.map(p => {
    @widgets.MediaItem::new(p.source, alt=p.title, caption=p.note, thumb=p.small)
  }),
  () => index.get(),
  i => index.set(i),
  _ => open.set(false),
)
|> ignore
```

左右方向键、Home 和 End 换图，缩放操作与上一节相同，Esc 或点击外部关闭，焦点回到打开它的控件。只加载当前图片和前后各一张。加载失败的图片显示 `alt` 文字，不影响继续翻看。同一位置换成另一张图片时，重新从适合窗口开始。列表为空时显示 No pictures。

说明文字最多三行，超出部分以省略号结尾，辅助技术仍能读到全文。

窗口宽度达到 720 点、高度达到 400 点时显示缩略图条。它只加载 `thumb`，用的是同一个 `cache`，没有提供时显示序号。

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

节点隐藏、滚出视口或大小为零时不会运行。期间的多次变化在重新显示时合并为一次绘制。缓冲区超过表面的边长上限，或没有显存时，画布停止绘制，等尺寸、图形设备或读取的信号变化后再试。节点卸载或窗口关闭时释放表面。长页面里有许多小画布时传入 `keep=false`，画布在看不见时交还表面和缓冲区，再次显示时重绘。画布节点的 `bg` 会从透明像素处透出，边框压在画面上，阴影在节点外面，图片节点也一样。

自己会动的画布用 `ui.driver.bind_canvas(node, draw, loop_ms=…)`，在 `draw` 里读 `size.phase()`，它在一轮里从 0 走到 1。每秒最多重画 30 次，节点在画面上看不到或减少动态效果时不重画。`moves=() => …` 返回 `false` 时停在起点，适合每个相位都画得一样的时候。`draw` 返回自己的缓冲区、大小与节点无关时传入 `own_size=true`，边长上限就只看这块缓冲区，不看节点大小。现成的融色和云雾见[柔和的图](box-fill.md#柔和的图)。

用 `@graphics.drawing` 按点绘制时，`@graphics.text_cache(ui.driver)` 提供[文字测量和绘制](vector.md#画布文字)。Web 端要接入与 [SVG 文字](#web-上的-svg-文字)相同的轮廓函数。要保存画面，在回调内调用 `canvas.bitmap.png()`，只保留返回的字节。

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
| macOS、Windows、Linux 的 `run_signal` 和 `run_signal_windows` | 自动提供 |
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

只用画布，或只显示不含内嵌图片的 SVG 时，省去这两步。接口见 [Web ABI](../platform/web/WEB_ABI.md#11-optional-image-decoder)。

### Web 上的 SVG 文字

浏览器不提供字体轮廓。`text_outlines.mjs` 把每个字母放大画一次，描出它的轮廓，之后与桌面端的文字走同一条路径：渐变、描边、裁剪、遮罩和滤镜都照常生效。入口传入 `outlines`：

```moonbit
let driver : @host.SignalWebEntry[App] = @host.SignalWebEntry::with_surfaces(
  app => app.host(),
  outlines=@web_core.web_outlines,
)
```

`web/app.mjs` 连接对应的模块。同时显示图片文件时合并两者：

```js
import { connectImages } from "./js/image_decoder.mjs";
import { connectOutlines } from "./js/text_outlines.mjs";

function setup(context) {
  const images = connectImages(context), outlines = connectOutlines();
  return {
    imports: { ...images.imports, ...outlines.imports },
    dispose() {
      images.dispose();
      outlines.dispose();
    },
  };
}
```

- 显示 SVG 的应用增加约 4 KB 的 WebAssembly 和 15 KB 的脚本，gzip 后共约 8 KB。
- 每个字体和字号中的新字母约需 0.2 至 0.3 毫秒，再次出现时约 0.02 毫秒。页面上第一行文字约 10 毫秒，之后的一行通常不到 5 毫秒。
- 文字的上限比桌面端低。一个文件最多约有 1,900 个不同的字母。重复的字母便宜得多，合计约为英文 14,000 个、中文 7,000 个或阿拉伯文 6,600 个，超过后得到 `TooComplex`。读取这样的文件约占用界面线程 0.5 秒。
- 上标、下标和文字装饰线的位置，浏览器不提供，使用多数字体的数值。文字不使用连字。
- 阿拉伯文、叙利亚文、蒙古文和西非书面文（N'Ko）的一个词是一个整体，词内的字母不能单独旋转或上色。
- 只在 macOS 的 Chromium 和 WebKit 上检查过。

接口见 [Web ABI](../platform/web/WEB_ABI.md#19-optional-text-outlines)。

自定义宿主在第一帧之前调用 `driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, icons~, images~)))`，关闭窗口时传入 `None`。

## 已知限制

- 画面中有表面时，每次更新仍会重绘整个窗口。
- 桌面端的每个表面有三块缓冲区，每像素占 12 字节。Web 为 4 字节。
- 单个表面的边长上限为桌面 16,384 像素、Web 8,192 像素。
- 节点使用中的图片始终保留原始文件，超出预算也不会释放。
- Windows 不读取嵌入的颜色配置文件，图片按 sRGB 显示。

## 显示未开放跨域读取的网页图片

共享界面调用 `ui.web_image(sc, parent, images, url, alt="湖边", fit=Cover, layout~)`。传入固定网址，更换图片时重建节点。`layout`、`radius`、四种 `fit` 和加载或失败时的 `placeholder` 沿用 `ui.image`。只给宽度时，网页先留方形位置，获知原图尺寸后按比例调整高度。

- 桌面入口传 `@widgets.WebImages::Address(url => pictures.source(url))`，使用普通网址图片的请求规则和缓存。
- Web 入口按[宿主视图](host-views.md)安装 views 并传 `@widgets.WebImages::Browser(views, @web_signal.web_image_factory)`，JS 从 `./js/web_images.mjs` 导入 `connectWebImages` 替代 `connectHostViews`。图片挂载后由浏览器的 img 加载，遵循页面的 img-src 策略。默认 `lazy_load=true`、`referrer_policy="no-referrer"`。只支持 HTTP(S)，不读取像素，不参与画布导出。

## 触控板

在节点上注册 `driver.on_rotate(node, e => ...)`、`on_pressure` 或 `on_pinch`。接受 Began（返回 true）后，Changed、Ended 或 Cancelled 仍交给该节点。中心 x、y 是节点内的点，缩放不影响逆时针为正的增量角度 degrees、压力所在档 stage 和档内的 pressure（0 到 1）。旋转来自 macOS 触控板或 Web 双指触摸，压力只在 macOS 设备提供时发送。

Windows 支持时让系统处理[触控板 WM_POINTER](https://learn.microsoft.com/en-us/windows/win32/input-precisiontouchpad/registertouchpadcapable)，把明确标为触控板的缩放滚轮转换为捏合。没有来源信息的 Windows 和浏览器仍沿用 Ctrl + 滚轮，无法可靠区分两者，缺少阶段时每个样本是一组完整手势。

## Web 触摸

新建的计数器模板已经接好触摸。已有项目按[页面输入](../platform/web/WEB_ABI.md#表单链接和粘贴按钮)接入 `connectPage`，在 Web 入口导出 `nb_wb_touch_axes(x : Float, y : Float) -> Int32`，返回 `entry.touch_axes(x, y)`。扩展入口用 `entry.entry().touch_axes(x, y)`。该查询只读取最近一次显示的场景。

- 共享视图在 `driver.on_drag(node, touch_x=true, handler)` 中声明横向拖动。纵向用 `touch_y=true`，画布平移可同时声明两轴。手指移动满 8 点时，位移较大的轴决定本次归属，相等时取纵轴。命中节点未声明该轴就滚动，途中转向不改归属。
- 滑块、分隔条、列宽、时间轴、侧滑行和轮播已声明各自方向。轮播在松手时横向滑过 24 点可切换一张。排序列表和看板保留原来的滚动手势，手指滑动不会重排。
- 第二指按下先取消单指操作。双指距离比传给 `on_pinch`，逆时针角度增量传给 `on_rotate`，坐标为两指中点。任一指抬起、取消或失去捕获就结束，直到全部离开才接受下一次触摸。触屏不依赖 `captureZoom()`。

## 键位和键义

`KeyInput.code()` 给出 [W3C 键位](https://www.w3.org/TR/uievents-code/)（如 KeyZ、ShiftRight、Numpad0），未知为 Unidentified。`logical()` 给出宿主报告的字符，可能为空，输入法提交另走文本通道。`repeat` 标记长按。手写记录不需加字段，0 是 KeyA，未知请用 0x100U。

位置绑定用 `@engine.chord_key(mods, @signal.key_position("KeyZ").unwrap())`。快捷键先试布局对应的 `chord_char`，西里尔等非 ASCII 字母可回退到位置上的拉丁字母，数字行可回退到数字，最后才试位置绑定。德国布局的 Y 和 Z 按实际字母处理。录制器只收原键。Web 的 key 受 Shift 影响；Windows 通过扫描码和扩展位认键位，读取布局时保留死键状态。

## 锁定指针

例如让数字框进入连续调节模式，移动鼠标改变数值，按 Esc 或再次点击退出。这里的 `value` 是 Float 信号，`editing` 是 Bool 信号。

```moonbit
driver.on_action(node, () => {
  driver.lock_pointer(
    node,
    (dx, _) => value.set(value.peek() + dx),
    result => editing.set(result is Acquired),
    on_button=(phase, _) => if phase is Down { driver.unlock_pointer() },
  ) |> ignore
}) |> ignore
```

请求返回 true 只表示已经提交。收到 Acquired 后才独占相对位移、按键和滚轮（`on_wheel`）。此前排队的点击和滚动仍按原位置派发。Windows 有弹出窗口时拒绝锁定，锁定期间弹出窗口不接收指针输入。无权限、已有持有人或宿主不支持时收到 Refused。Web 在 `startApp` 的 setup 传入 `nb_pointer_lock.mjs` 的 `pointerLock`，初始化时调用 `@web_signal.enable_pointer_lock(driver)`，在用户手势内请求。

| 结束条件 | 处理 |
| --- | --- |
| Esc | 消费本次按键，回报 Escape，回调内不能重锁。浏览器自行截获时只会报告 System |
| 失焦 | Focus，宿主立即恢复指针 |
| 节点卸载或不再可交互 | Unmounted，同时取消待批请求 |
| 主动 unlock_pointer 或窗口解绑 | Released，重复释放无效 |
| 文件对话框、切换 macOS 空间或系统撤销 | System，若先失焦则为 Focus |
| 正常退出 | 解绑或销毁窗口时恢复指针位置、显示和原有活动范围 |
| panic 或崩溃 | 进程终止后依赖系统清理，无法保证位置或回调。Web 在未捕获错误及销毁时退出锁定 |

位移向右、向下为正，SDK 不统一加速或缩放，各端应单独设置灵敏度。

- macOS 直接传 AppKit 的 deltaX、deltaY（点，采用系统的鼠标加速）。
- Windows 传 Raw Input 相对计数，在系统指针加速之前。
- Web 传 movementX、movementY，浏览器默认加速，单位随浏览器和系统变化，可能是逻辑或物理像素。

## OpenEXR

导入 `z23cc/nativebit/exr`。用 `@exr.Decoder::new(bytes)` 读取文件头，随后在每帧的空闲时间调用
`decoder.step(budget=64, yield_now=到达本帧截止时间)`。回调无参数，返回布尔值。
一次最多处理 64 个工作单元，默认只做一个。单元可以是分配一页、解压一段数据或还原部分小波系数。
只在单元之间检查时间。返回 `None` 时留到下一帧继续，`Some(image)` 表示完成。
调用 `decoder.cancel()` 会释放解码状态，之后再调用 `step` 会抛出 `Cancelled`。完成或失败后再调用则抛出 `Closed`。

`image.pixel(x, y)` 使用文件的数据窗口坐标，左上角为 `image.x, image.y`，可以为负。
越界返回 `None`。RGBA 保留文件里的线性数值与原始透明度关系，包括负数、超白和非有限值。
Y 复制给 RGB，缺少的 A 为 1。`chromaticities` 按文件顺序提供红、绿、蓝、白的 xy，缺失时为 `None`。解码本身不做色域转换或色调映射。

支持单部件、非深度、全采样的 HALF 和 FLOAT，可混用。扫描线或瓦片均可，多分辨率只读取最高分辨率。
接受 RGB 或 Y，可带 A。支持 NONE、RLE、ZIPS、ZIP、PIZ。其他压缩方式以 `Unsupported` 给出名称。
上限为 1 MiB 文件头、256 项属性、16 Mi 像素、256 MiB 原始通道数据、262144 个全分辨率块。每块最多展开到 64 MiB 和压缩大小的 1024 倍。

### 在查看器中比较曝光

调用 `@wide.load_exr(driver, scope, bytes, done, now_us~)`。驱动在输入处理后的绘制准备阶段分批解码、转换，
下一轮调用一次 `done(Ok(frame))` 或 `done(Err(error))`。释放作用域会取消任务且不再回调。
可选的 `now_us` 返回单调递增的微秒数，提供后每轮还会在工作单元间检查 1.5 ms 预算。
分配整张图的缓冲区、首次上传和 GPU 提交都不能中途让出。

用 `@widgets.MediaItem::exr(frame, alt="雾", tone=() => (ev.get(), Aces))` 构造查看项。
曝光是有限的 −24 至 24 EV，曲线可选 `Raw`、`Reinhard`、`Aces`，默认原样。只改曝光不重新上传。
指针移入图像后，图注按缩放、平移和数据窗口原点显示文件坐标与原始线性 RGBA。移出后恢复说明。
显示副本按预乘数据解释，用文件的色度坐标转成线性 sRGB，缺省采用 Rec.709 原色，清理非有限值。
采样后先去预乘、乘以 2 的 EV 次方，按分量映射，再预乘。Reinhard 和 ACES 近似会先去掉负值。
Web 须接入下节的 wide 模块才能调色，优先使用 WebGL 2，缺少时在 CPU 上计算。目录的 Media 页有三条曲线对照。

## 广色域窗口

在每个窗口的根作用域调用一次 `let display = @wide.request(driver, scope, () => Hdr)`。
不调用时保持 sRGB。可改为 `Wide` 或 `Srgb`。作用域释放时恢复 sRGB。
`display()` 是响应式读数，每 250 ms 复查。区分请求值 `requested` 和实际目标 `active`。
`gamut` 是屏幕色域，`hdr` 表示屏幕能力，`headroom` 和 `potential` 是当前和最大白亮度倍数，
`white_nits` 是 SDR 白的亮度。没有可靠读数时返回 `None` 或 `Unknown`。

`@wide.fill(driver, node, () => @wide.LinearColor::p3(1, 0, 0))` 画 Display P3 红。
`LinearColor::linear(4, 4, 4)` 表示四倍白。两者均接受未预乘的颜色和可选的 `alpha`。
用 `Pixels::new(w, h)`、`set(x, y, color)` 和 `@wide.bind(driver, node, () => Some(image))`
显示最多 16 Mi 像素的图。每次信号变化上传一张预乘的扩展线性 sRGB RGBA16F 纹理。
已有 8 位图和 ICC 解码仍走 sRGB 路径。没有浮点上传能力时转成 SDR。目录第 303 页有对照色样。

- Mac 普通窗口使用浮点 Metal 图层。只有 `Hdr` 启用 EDR，余量下降立即限亮，恢复时逐步放宽。绝对白亮度未知。
- Windows 普通窗口按输出与交换链支持切到浮点 scRGB。HDR 桌面按系统 SDR 白点缩放，峰值除以白点只给上限，当前余量未知。
- 桌面透明窗口或嵌有原生视图的窗口保持 sRGB。宽色窗口的分组、投影和历史纹理也用浮点。单独投影保留线性扩展值。混合、滤镜和图片着色器仍按 sRGB 计算，超出范围的颜色在进入效果时限幅。背景模糊先转成 sRGB，再复用 10 位中间纹理。
- Web 在 `SignalWebEntry::with_surfaces` 传 `wide=@web_signal.wide_port()`，把 `platform/web/wide.mjs` 的 `wide` 传入 `startApp` 选项。
  Canvas 2D 在第一次创建时申请 Display P3 和 float16，按浏览器支持回退到 8 位 P3 或 sRGB。只输出 SDR，即使屏幕支持 HDR。
- Linux 使用浮点 GL 纹理和 sRGB 输出，屏幕能力未知。

## 导出一个节点

桌面应用在窗口创建时保存 `let reader = app.node_reader(window=win)`。同一窗口完成布局后，在 UI 线程调用 `card.capture(reader~, scale=2)`，成功得到 `Ok(@engine.PixelBuffer)`，像素是预乘透明度的 BGRA8。只在使用应用默认资源的离屏场景中省略 window。读回会等待 GPU，适合按需导出。

从该节点开始重画，透明底，按它的布局宽高裁切。保留自己的变换和子节点，不带父级的填充、裁切、遮挡物或其他窗口。系统原生视图不在绘制包内。每边最多 8192 像素，总计最多 16777216 像素。节点已卸载、大小不合法、编码或读回失败都有对应错误。不传 `reader` 时返回 `Err(Unsupported)`。

Web 在导出时用 `@web_core.node_reader(caps=driver.surface_ext().effective_caps())` 取得 `reader`，这样浏览器不支持的效果与窗口里一样省去。结果和参数相同，`startApp` 的 `setup` 加上 `./js/node_reader.mjs` 的 `connectNodeReader`：

```js
await startApp(canvas, mirror, wasmURL, {
  setup: ctx => {
    const images = connectImages(ctx);
    return { ...images, imports: { ...images.imports, ...connectNodeReader(ctx).imports } };
  },
});
```

它包含文字、图标、图片、阴影和圆角裁剪，不包含 `Ui::web_image`、网页和视频等 DOM 视图。应用自己登记的画布若含未开放跨域读取的内容，返回 `Err(ReadFailed)`。
