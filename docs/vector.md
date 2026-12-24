# 二维矢量绘制与 SVG

`z23cc/nativebit/vector` 用 MoonBit 在 CPU 上光栅化，支持 native、JS、Wasm 和 Wasm GC。应用可以复用同一张位图和画布，每帧清空后重绘，再交给宿主上传。

## 从路径画到位图

下例把根包导入为 `@nb`，矢量包导入为 `@vector`。逻辑尺寸为 24 × 24，设备倍率为 2。示例放在可抛出 `BitmapError` 的函数中。

```moonbit
let bitmap = @vector.Bitmap::new(48, 48)
let canvas = @vector.Canvas::new(bitmap, scale=2)
let path = @vector.Path::new()
path.circle(12, 12, 9)
canvas.clear()
canvas.fill(path, Solid(@nb.Color::rgb(32, 96, 224)))
```

- 矩形用 `@vector.VectorRect`，字段为 `x`、`y`、`w`、`h`。坐标向右、向下为正。路径和矩阵用 Double，角度用弧度。`a.multiply(b)` 先应用 b。圆角顺序从左上开始，顺时针到左下。`arc_to` 依次接收两个半径、旋转角、大弧标记、正向标记和终点。
- `flatten` 的容差按传入路径的坐标计算。曲线按设备倍率自适应细分，填充按扫描线上的有向面积积分。命中测试与填充都支持 NonZero 和 EvenOdd。长度查询沿子路径累计，不计移动距离。`bounds`、`length`、`point_at_length` 的 `tolerance~` 默认 0.001，`contains` 默认 0.01。`path.clear()` 清空命令并复位原点。
- 渐变色标按偏移递增传入，颜色在预乘空间插值。径向渐变指定圆心、半径和焦点。`Paint::gradient(gradient, rect)` 按 CSS 的规则把 `@nb.Gradient` 铺满一个矩形，同一个值也能直接作[方块背景](box-fill.md)。位图图案的矩阵把图像像素映射到用户坐标。用 `StrokeStyle::new(width, cap~, join~, dash~)` 配置描边。虚线按实段、空段交替，奇数项重复一次。单个子路径的周期小于 0.25 个设备像素或拆分超过 65536 步时改画实线。
- `save` 和 `restore` 成对保护变换、裁剪和透明度。画布复用覆盖率、裁剪缓冲，最多缓存 8 个小型 SVG 描边的覆盖率数据，SVG 的图层按内容包围盒临时分配并在合成后释放。`clear` 清空整张位图并重置脏区。`dirty_rect()` 返回随后绘制涉及的设备像素包围盒，空时返回 None。
- `bitmap.bytes` 为从上到下、逐行排列的预乘 BGRA8，可与 `width_px`、`height_px`、`stride` 一起传入桌面宿主的 `upload_bgra8`。每行字节数是宽度的四倍。`Bitmap::new(width, height)` 与 `Bitmap::from_bytes(width, height, bytes)` 拒绝负尺寸、单边超过 16384 像素或总计超过 16777216 像素的请求，抛出 `BitmapError::InvalidSize`。后者共享传入的数组，长度必须恰为 `width * height * 4`，否则抛出 `InvalidBuffer`。
- `path.contains_stroke(x, y, style)` 在路径坐标中按倍率 1 判断点是否落在描边内，与绘制共用端帽、连接和虚线轮廓。画布有变换时，先把点逆变换到路径坐标。
- `bitmap.png()` 返回 PNG 字节，按行把预乘 BGRA 转成非预乘 RGBA，原位图不变。宽或高为零返回空字节串。逐行比较五种滤波器的残差，再用 zlib 压缩。

## 画布文字

在绘制回调外创建一次 `let labels = @graphics.text_cache(ui.driver)`。独立画布或测试用 `@vector.TextCache::new(glyphs=…)`，传入与 [SVG 文字](#文字) 相同的轮廓函数。下面的代码可抛出 `TextError`。

```moonbit
let label = labels.measure("周一", size=12, family="system-ui", weight=600)
canvas.text(label, 80, 32, Solid(@nb.Color::rgb(32, 96, 160)), anchor=Middle)
```

`measure` 只排版，返回的 `width`、`ascent`、`descent` 以逻辑单位计。相同文字和字体参数命中缓存时不再请求宿主。可传 `italic=true` 或 `rtl=true`，混排顺序由宿主决定。纵坐标是基线，横坐标默认对齐行首 `Start`，也可取 `Middle` 或 `End`。可用任意 `Paint`，传 `stroke=…` 时只画描边。

空串尺寸为零。缺轮廓返回 `NoOutlines`，遇到彩色字形整行返回 `ColorGlyph`。换行、字号不在 (0, 1000000) 或字重不在 1 至 1000 时返回 `InvalidText`。

## 渐变精度

画布按色标快照复用最多 8 张预乘颜色表，每张取 4097 个样点。修改色标会触发重新匹配。线性渐变按步长推进，带焦点的径向渐变按二次式的差分推进，锥形渐变用第一八分圆的角度表还原象限。重复色标、过窄色段和角度接缝附近回到逐像素求值。单次绘制与精确求值的测试以每通道相差不超过 1 为限。

## 描边精度

端帽和连接点沿曲线解析切线定位。端点与控制点重合时，沿控制多边形找下一个不同的点。虚线按细分曲线估算弧长，在切口处分割曲线后取切线。椭圆弧沿用路径中的三次贝塞尔近似。

每行最多 128 条边且交点事件未超过该行边数的 8 倍加 4 时，按顶点和交点分段，先确定绕数再积分。更密集的行直接累加有向面积，再按填充规则处理，工作量随边穿过的像素数增长。密集行内反向重叠的部分可能相消，同向重叠可能加深边缘。长描边按连续边分批提交，只有完整轮廓才闭合。单独移动不会绘制端帽，零长度线段或闭合指令可绘制圆形或方形端帽。

## SVG

```moonbit
let svg = @vector.parse_svg(source)
svg.render(canvas, { x: 0, y: 0, w: 24, h: 24 }, ink)
```

解析一次后可以反复绘制。目标矩形用逻辑坐标，默认按 viewBox 等比居中，`currentColor` 取最后一个参数。没有尺寸也没有 viewBox 的文件按 300 × 150 计算，与浏览器相同。

### 支持的内容

- 结构：基本图形、路径、组、`use`、`symbol`、嵌套 `svg`、`switch`、实体、CDATA 和命名空间。
- 样式：`<style>` 样式表、`style` 属性和展示属性。选择器支持类型、类、id、属性、后代、子元素和 `:first-child`，按优先级和 `!important` 层叠。CSS 里的 `width`、`height` 等几何属性同样生效，无效的声明不会覆盖有效的值。`media` 只区分屏幕与其他介质，不计算宽度等条件。长度可用 px、pt、pc、mm、cm、in、em、ex 和百分比。
- 填充与描边：线性和径向渐变、`pattern`、`marker`、`paint-order`、虚线、`vector-effect: non-scaling-stroke`、`context-fill` 和 `context-stroke`。
- 合成：`clip-path`、`mask`（亮度或 alpha）、`opacity`、`mix-blend-mode`、`isolation`。
- 文字：`text` 和 `tspan`，含逐字坐标、旋转、锚点、基线、字距、装饰线和从右到左，见[文字](#文字)。`textPath` 和竖排还不支持。
- 滤镜：`feGaussianBlur`、`feOffset`、`feFlood`、`feColorMatrix`、`feComponentTransfer`、`feBlend`、`feComposite`、`feMerge`、`feDropShadow`、`feMorphology`。默认在线性光中计算。

文件用到但没有画出的元素和属性列在 `svg.unsupported`，例如 `foreignObject`、`feTurbulence` 或 `filter: blur(2px)`。滤镜含有不支持的步骤或输入时整个滤镜不生效，元素照常画出。下列内容也会列出：外部的填充引用（改用后备颜色）、`BackgroundImage` 和 `FillPaint` 一类的滤镜输入、`edgeMode` 的非默认值、带条件的 `media`、`var()` 和不支持的选择器。

### 文字

文字用字体的轮廓画出，要由宿主提供轮廓。macOS 用 CoreText，Windows 用 DirectWrite，Web 上由脚本[描出轮廓](images.md#web-上的-svg-文字)。在窗口里用 `@graphics.read_svg(ui.driver, source)` 解析即可。直接调用时给 `parse_svg` 传 `glyphs`，它每次收到完整的一行，包括文字、方向和各段的字体、字号与字重，返回[约定的轮廓数据](../platform/common/nb_outline.h)。文字为空时只问那一段的字体是否已安装，每个文件对每个名称最多问一次。回答的第一个数是每个新字母的工作量，单位为 10 纳秒，在请求轮廓之前计入，桌面端为 0。各段字体不同时也由宿主统一排列左右顺序。没有提供时文字不画，`text` 列在 `unsupported`。

`use` 每次引用文字，都按引用处的字体样式和视口重新排版，并计入工作量。`tspan` 的 `opacity`、`clip-path`、`mask`、`filter` 和 `mix-blend-mode` 作用于其中全部文字的整体，与 Chromium 和 WebKit 相同。

不附带任何字体，找不到指定字体时用系统的替代字体，因此不同机器上的文字宽度可能不同。彩色表情没有轮廓，不画。Windows 上只检查过基本字母，代理对字符、缺失的字体和从右到左的文字尚未检查。

### 图片与安全

**SVG 不执行脚本，也不读取文件以外的任何内容**：外部图片、外部 `use`、`@import` 和外部实体一律忽略。只接受 `data:` 里的图片。内嵌的 SVG 会直接画出。PNG、JPEG 等像素图在 `svg.pictures` 里，本包没有解码器，需要先解码再交回：

```moonbit
for picture in svg.pictures {
  picture.set(decode(picture.mime, picture.bytes))
}
```

没有交回像素的图片留空。解码时缩小过的图片要用 `picture.set(bitmap, size=(宽, 高))` 传入文件里的原尺寸，布局以它为准。

### 分段绘制与上限

大图可以分几帧画完。一万个点的折线、虚线或标记也会分成许多小段。`step` 大约每半毫秒问一次是否该停，返回 true 表示已经画完。画完之前不要在同一画布上画别的内容。中途放弃的任务直接丢弃即可，画布清空后照常使用。

```moonbit
let job = svg.start(canvas, dst, ink)
while !job.step(() => out_of_time()) {
  wait_for_next_frame()
}
```

`SvgError::Invalid(position)` 表示格式错误。路径数据有错时画到出错的位置为止，不报错。`SvgError::Limit(position, reason)` 表示超过上限。绘制中途超限时画布上留有部分内容，清空后可以继续使用。

| 上限 | 数值 |
|---|---|
| 输入 | 4194304 个 UTF-16 单元，200000 个元素 |
| 嵌套 | 128 层，内嵌的 SVG 和 `use` 的引用一并计算 |
| 解析 | 6700 万个工作单位，一个单位约 10 纳秒 |
| 每次绘制 | 1.34 亿个工作单位，每个 `SvgJob` 单独计算，因此反复换大小重画不会累计 |
| 解析后保留的内存 | 128 MB，`svg.bytes` 是单个文件的估计值 |
| 绘制时的图层内存 | 画布的 6 倍，不少于 64 MB |

工作量在做事的地方按实测耗时计算。例如纯色的一个像素算 1，径向渐变逐像素计算时算 8，图案算 5，混合模式算 3，样式表按每条规则与元素的比较次数计算。引用成倍展开时会在此停下。

### 已知差异

- `clip-path` 或视口的边缘落在像素中间时，多个子元素先合成再裁剪，下层不会从接缝透出。Chromium 对溢出裁剪逐个计算覆盖率。
- 文件用到 `mix-blend-mode` 时视口裁剪不合成图层，混合才能看到下面的内容。
- 旋转或倾斜的元素先在自身坐标轴上计算滤镜，再转到画面上，边缘会略微变软。
- 模糊的耗时随面积增长。在 M5 Max 上，1600 × 1200 的图层做 `stdDeviation` 为 8 的模糊约 111 ms，分段绘制时每段不超过几毫秒。

`python3 -B scripts/check_svg_suite.py` 把结果与 resvg 测试集的参考图比较，见[对照测试](../tests/svg_suite/README.md)。

## 测试

在仓库根目录执行 `moon test --target all --deny-warn packages/nativebit/vector`。用 `moon test --release --target native tests/microbench/vector_test.mbt` 测量折线、矩形与圆角矩形的渐变和已解析图标的绘制时间。

## 压缩流

导入 `z23cc/nativebit/compress`。单次用 `@compress.Gzip.compress(bytes, max_output=limit)` 和 `@compress.Gzip.decompress(bytes, max_output=limit)`，也可选 `Zlib` 或裸 `Deflate`。PNG 和 PDF 的可信输入可直接用 `@compress.zlib(bytes)`。

分块用 `let s = @compress.Gzip.decoder(max_output=limit)` 或 `encoder`，逐块检查 `s.push(chunk, emit)` 的结果，末次传 `finish=true`（可传空块）。上限按全部输出字节累计，超限返回 `Limit`。只接受单个完整流，拒绝多余字节和拼接成员。末次成功才可提交已收到的数据。错误或结束后重新建流。底层使用 MoonBit rc3 的纯 MoonBit 压缩包，回溯窗口上限 32 KiB，不支持预置字典。
