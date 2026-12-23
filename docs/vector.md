# 二维矢量绘制与 SVG

`z23cc/nativebit/vector` 用 MoonBit 在 CPU 上光栅化，支持 native、JS、Wasm 和 Wasm GC。应用可以复用同一张位图和画布，每帧清空后重绘，再交给宿主上传。

## 从路径画到位图

下例把根包导入为 `@nb`，矢量包导入为 `@vector`。逻辑尺寸为 24 × 24，设备倍率为 2。

```moonbit
let bitmap = @vector.Bitmap::new(48, 48)
let canvas = @vector.Canvas::new(bitmap, scale=2)
let path = @vector.Path::new()
path.circle(12, 12, 9)
canvas.clear()
canvas.fill(path, Solid(@nb.Color::rgb(32, 96, 224)))
```

- 坐标向右、向下为正。路径和矩阵用 Double，角度用弧度。`a.multiply(b)` 先应用 b。圆角顺序从左上开始，顺时针到左下。`arc_to` 依次接收两个半径、旋转角、大弧标记、正向标记和终点。
- `flatten` 的容差按传入路径的坐标计算。曲线按设备倍率自适应细分，填充按扫描线上的有向面积积分。命中测试与填充都支持 NonZero 和 EvenOdd。长度查询沿子路径累计，不计移动距离。
- 渐变色标按偏移递增传入，颜色在预乘空间插值。径向渐变指定圆心、半径和焦点。位图图案的矩阵把图像像素映射到用户坐标。描边虚线按实段、空段交替，奇数项重复一次。
- `save` 和 `restore` 成对保护变换、裁剪和透明度。画布复用覆盖率、裁剪和透明组缓冲。`clear` 清空整张位图并重置脏区。`dirty_rect()` 返回随后绘制涉及的设备像素包围盒，空时返回 None。
- `bitmap.bytes` 为从上到下、逐行排列的预乘 BGRA8，可与 `width_px`、`height_px`、`stride` 一起传入桌面宿主的 `upload_bgra8`。每行字节数是宽度的四倍。单边最多 16384 像素，总计最多 16777216 像素，分配后以实际尺寸为准。

## 描边精度

端帽和连接点沿曲线解析切线定位。端点与控制点重合时，沿控制多边形找下一个不同的点。虚线按细分曲线估算弧长，在切口处分割曲线后取切线。椭圆弧沿用路径中的三次贝塞尔近似。

直接累加像素内的有向面积时，方向相反的重叠部分可能抵消，造成覆盖率偏低甚至空洞。因此只有单个开放轮廓且细分后中心线的 x 坐标严格单调时才使用这条快速路径。反向自交、闭合或多轮廓描边先按交点分段，按非零绕数选出边界，再对边界积分。

## SVG 图标

`parse_svg(source)` 解析一次后可多次调用 `svg.render(canvas, dst, current_color)`。目标矩形使用逻辑坐标，默认按 viewBox 等比居中。支持基本图形、路径、组、内部引用、渐变、裁剪和内联样式。未知元素名见 `svg.unsupported`。不加载网络资源，不执行脚本，不排版文字，也不处理滤镜或外部样式表。

`SvgError` 区分格式错误 Invalid 和超限 Limit，附带位置。输入最多 4194304 个 UTF-16 单元，嵌套至多 64 层，内部引用展开最多 65536 个节点和 262144 条路径命令。极端坐标会被限幅，过密的细分和虚线可能截断。

在仓库根目录执行 `moon test --target all --deny-warn packages/nativebit/vector`。用 `moon test --release --target native tests/microbench/vector_test.mbt` 测量折线、水平及 30° 渐变和已解析图标的绘制时间。
