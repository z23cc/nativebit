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
- `save` 和 `restore` 成对保护变换、裁剪和透明度。画布复用覆盖率、裁剪缓冲，最多缓存 8 个小型 SVG 描边的覆盖率数据，透明组按内容包围盒临时分配并在合成后释放。`clear` 清空整张位图并重置脏区。`dirty_rect()` 返回随后绘制涉及的设备像素包围盒，空时返回 None。
- `bitmap.bytes` 为从上到下、逐行排列的预乘 BGRA8，可与 `width_px`、`height_px`、`stride` 一起传入桌面宿主的 `upload_bgra8`。每行字节数是宽度的四倍。`Bitmap::new(width, height)` 与 `Bitmap::from_bytes(width, height, bytes)` 拒绝负尺寸、单边超过 16384 像素或总计超过 16777216 像素的请求，抛出 `BitmapError::InvalidSize`。后者共享传入的数组，长度必须恰为 `width * height * 4`，否则抛出 `InvalidBuffer`。

## 渐变精度

画布按色标快照复用最多 8 张预乘颜色表，每张取 4097 个样点。修改色标会触发重新匹配。线性渐变按步长推进，带焦点的径向渐变按二次式的差分推进，锥形渐变用第一八分圆的角度表还原象限。重复色标、过窄色段和角度接缝附近回到逐像素求值。单次绘制与精确求值的测试以每通道相差不超过 1 为限。

## 描边精度

端帽和连接点沿曲线解析切线定位。端点与控制点重合时，沿控制多边形找下一个不同的点。虚线按细分曲线估算弧长，在切口处分割曲线后取切线。椭圆弧沿用路径中的三次贝塞尔近似。

每行最多 128 条边且交点事件未超过该行边数的 8 倍加 4 时，按顶点和交点分段，先确定绕数再积分。更密集的行直接累加有向面积，再按填充规则处理，工作量随边穿过的像素数增长。密集行内反向重叠的部分可能相消，同向重叠可能加深边缘。长描边按连续边分批提交，只有完整轮廓才闭合。单独移动不会绘制端帽，零长度线段或闭合指令可绘制圆形或方形端帽。

## SVG 图标

`parse_svg(source)` 解析一次后可多次调用 `svg.render(canvas, dst, current_color)`。目标矩形使用逻辑坐标，默认按 viewBox 等比居中。支持基本图形、路径、组、内部引用、渐变、裁剪和内联样式。支持百分比几何、嵌套视口、HSL 颜色和裁剪子图形并集。未知元素名及未实现的 `filter`、`mix-blend-mode`、`mask` 属性见 `svg.unsupported`。不加载网络资源，不执行脚本，不排版文字，也不处理滤镜或外部样式表。

`SvgError` 区分格式错误 Invalid 和超限 Limit，附带位置。输入最多 4194304 个 UTF-16 单元，嵌套至多 64 层，内部引用展开最多 65536 个节点和 262144 条路径命令。校验会沿 use、裁剪和渐变引用展开。`render` 返回是否完成，单次绘制的细分、描边、裁剪、色标、透明组和扫描线共享工作量上限。返回 `false` 时可能已经绘制部分内容，应丢弃该帧。极端坐标会被限幅，过密的曲线细分可能降精度。

在仓库根目录执行 `moon test --target all --deny-warn packages/nativebit/vector`。用 `moon test --release --target native tests/microbench/vector_test.mbt` 测量折线、矩形与圆角矩形的渐变和已解析图标的绘制时间。
