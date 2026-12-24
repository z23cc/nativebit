# 自写效果

[文档目录](README.md) · [组件目录示例](../apps/catalog/page_effects.mbt) · [公开接口](../packages/nativebit/effect/pkg.generated.mbti) · [Web 接入](../platform/web/WEB_ABI.md#17-optional-effects)

应用用 MoonBit 写一个函数，说明每个点是什么颜色，显卡逐像素执行它。极光、水面、纸纹这类画面不用写着色语言，也不用位图。macOS 用 Metal，Windows 用 D3D11，网页用 WebGL 2。

渐变、斜线、融色和颗粒已有现成的，见[渐变与图案背景](box-fill.md)，它们更省，先看那里。

```moonbit
///|
let glow : @effect.Effect = @effect.Effect::new(p => {
  let { x, y, } = p.uv()
  let color = p.color()
  let light = (@effect.V2::new(x * 3.0 + p.time() * 0.1, y * 2.0)).clouds(2)
  color.mix(@effect.V4::of(@nb.Color::rgb(255, 255, 255)), light * 0.4)
})

///|
fn header(ui : @widgets.Ui, sc : @signal.Scope, parent : @signal.NodeHandle) -> Unit {
  ui.effect(
    sc,
    parent,
    glow,
    inputs=() => [Color(ui.palette.get().accent)],
    detail=0.5,
    paint=p => { ..@engine.PaintStyle::default(), bg: p.accent, radius: @nb.Corners::all(12.0) },
    layout=@engine.LayoutStyle::default().with_h(Pt(180.0)),
  )
  |> ignore
}
```

- 函数只在 `Effect::new` 里运行一次，留下一串运算，不会每个像素调用 MoonBit。效果写成顶层的 `let`，几个方块和几个窗口可以共用。
- `ui.effect` 返回普通的盒子，子节点画在效果之上。效果代替盒子的填充，圆角、边框和阴影照旧：边框压在画面上，阴影在盒子外面。圆角的边缘像素会混进一点画面的颜色。效果透明的地方只露出 `bg`。
- 自己组合节点时用 `SceneDriver::bind_effect`。

| 参数 | 含义 |
|---|---|
| `inputs` | 按效果读取的顺序给出数值，是响应式读取。默认没有 |
| `fps` | 时间流逝时每秒最多画几次，默认 30，范围 1 到 120。输入变化时下一帧就画，不受它限制 |
| `detail` | 按几分之一的像素密度画，默认 1。柔和的画面用 0.5 看不出差别，工作量是四分之一 |
| `paint` | 程序编译好之前和无法绘制时显示的样子。请给一个看起来就是这样设计的颜色或渐变 |
| `alt` | 交给辅助技术朗读。纯装饰时留空 |

## 会变的值必须是输入

函数只运行一次，所以在里面读信号，读到的是创建时的值，以后不再变。

不对，颜色永远是创建时的那一个：

```moonbit
let tint = sc.signal(@nb.Color::rgb(59, 130, 246))
let effect = @effect.Effect::new(_ => @effect.V4::of(tint.get()))
ui.effect(sc, parent, effect) |> ignore
```

对，颜色是输入，信号变化时重画，不重新编译：

```moonbit
let tint = sc.signal(@nb.Color::rgb(59, 130, 246))
let effect = @effect.Effect::new(p => p.color())
ui.effect(sc, parent, effect, inputs=() => [Color(tint.get())]) |> ignore
```

普通的 `if` 和 `for` 也只在创建时执行一次，适合展开固定的步数。每个点各不相同的选择用 `below` 和 `pick`：`x.below(0.5).pick(a, b)` 在 `x` 小于 0.5 时取 `a`，否则取 `b`。两边都会计算。

## 能用什么

| 来源 | 内容 |
|---|---|
| `p.uv()` | 点在盒子里的位置，左上角 0，右下角 1 |
| `p.size()`、`p.scale()` | 画布的像素尺寸，以及每点有几个像素 |
| `p.time()` | 在视野里过了多少秒。读了它，效果就会一直动 |
| `p.number()`、`p.place()`、`p.color()` | 下一个输入，对应 `Number`、`Place`、`Color`，最多 15 个 |
| 数 `F` | `+ - * /`、`min max clamp mix smoothstep`、`floor fract abs sqrt pow exp ln`、`sin cos atan2`、`below pick`、`hash` |
| 位置 `V2` | `+ - *`、`scale dot length`、`noise`、`clouds(层数)` |
| 颜色 `V4` | 直通 sRGB，每通道 0 到 1。`rgb of with_alpha mix` |

常数写在运算符右边：`x * 2.0`。要写在左边时用 `@effect.F(2.0) * x`。

一个点最多 2,048 次运算，`effect.ops()` 给出数目。`noise` 约 63 次，`clouds` 每层约 70 次。

## 除以零和很大的数

各家显卡对无穷大和 NaN 的处理不同，所以效果里没有这两种数。每种运算对任何数都有确定的结果，CPU 版本和所有宿主相同：

| 情况 | 结果 |
|---|---|
| 除以 1e-12 以内的数 | 0 |
| 除数可能为 0，商很大 | 停在 ±1e12 |
| 和、积，以及除数不会为 0 的商，可能超过 ±1e18 | 停在 ±1e12 |
| 负数的 `sqrt` | 0 |
| `ln` 和 `pow` 的底数小于 1e-30，负数也算 | 按 1e-30 |
| `exp` 的指数大于 27 | 按 27 |
| `0` 对 `0` 的 `atan2` | 0 |
| 常数 NaN，或常数之间的加减乘除得出 NaN | 0，`@effect.F(NaN) + 1.0` 整个是 0 |
| 输入超出 ±1,000,000，或是 NaN | 停在边界，或取 0 |
| 最后的颜色超出 0 到 1 | 截断 |

`floor`、`below` 和 `hash` 在边界上取决于最后一位舍入，正好压在上面的像素，不同显卡可能取不同的一边。绝对值小于 1.2e-38 的数在有的显卡上当作 0，`pick` 和 `fract` 会因此不同。不要把 `sin` 的结果交给 `hash`。

## 画不出来的时候

盒子显示 `paint`，窗口照常休眠，`@engine.audit_scene_ext` 给出节点和以 `effect not drawn:` 开头的原因：

| 原因 | 说明 |
|---|---|
| 效果本身有错 | 超过运算或输入上限，或用了另一个效果里的数。`effect.error()` 在创建后就能查到 |
| 输入的个数或种类不对 | 改正后自动恢复 |
| 编译器拒绝了程序 | 附上编译器的原话 |
| 窗口没有效果支持 | 网页没有传 `WebEffectPort`。用 `SignalWebEntry::new` 创建的入口连画布也没有，这时不报原因 |
| 没有显卡设备 | 浏览器没有 WebGL 2，或收回后还没有恢复 |
| 视野里已有 64 个效果 | 别的效果离开后补上 |
| 分配不到画布 | 尺寸变化后再试 |

浏览器收回 WebGL 时，已有的画面留着，盒子改了尺寸就拉伸，没有画面的盒子显示 `paint`，恢复后重新编译并继续。Windows 上显卡设备丢失后，窗口换到新设备，效果重新编译，其间盒子显示 `paint`。丢失时正在提交的那一帧会原样重发，这一帧里盒子可能只有 `bg` 的底色。

## 什么时候画，占多少

- 不读时间的效果只在输入、尺寸或像素密度变化时画。
- 视野外的盒子立即交还画布，不画也不编译。一个窗口保留最近用过的 16 个闲置程序，滚回来不用再编译。同时编译的程序不超过 8 个。
- 源文本相同就是同一个程序。每帧新建同一个效果不会重新编译。每帧新建不同的效果会一直编译，但占用不增长。
- 程序表按窗口分开：上面的 64、16 和 8 都是每个窗口的数目，不同窗口各自编译。
- 一个盒子的画布最多 8,294,400 像素（3840×2160），更大时画得粗一些再放大。这是每个盒子的上限，一个窗口里所有盒子加起来没有上限。桌面上这样一个盒子占约 100 MB 显存，铺满大窗口的效果只放一个，或调低 `detail`。
- 系统要求减少动态效果时，时间停在 0。网页一帧画得慢时，效果自动降低频率。
- 快照会等第一张画面。

下面是组件目录第 311 页的三个效果在 Apple M5 Max 上按 1600×1000 像素测得的时间。别的显卡会慢得多，请在目标机器上测量。

| 效果 | 运算 | 编译，Metal | 画一次，Metal（显卡） | 画一次，Chromium | 画一次，WebKit |
|---|---|---|---|---|---|
| 极光 | 495 | 67 毫秒 | 0.48 毫秒 | 2.6 毫秒 | 6 毫秒 |
| 水面 | 392 | 65 毫秒 | 0.42 毫秒 | 2.2 毫秒 | 6 毫秒 |
| 纸 | 578 | 73 毫秒 | 0.58 毫秒 | 2.5 毫秒 | 7 毫秒 |

- 编译不占用界面线程。浏览器首次使用约需 40 到 110 毫秒。
- Windows 显卡上的时间没有测过。没有显卡时由处理器绘制（WARP），在 CI 机器上，450 次运算的效果按 1600×1000 画一次并读回要 156 毫秒，编译 83 毫秒；1,922 次运算要 462 毫秒，编译 608 毫秒。
- 浏览器的数字包含把画面拷进画布并读回一个像素，界面线程上只占不到 1 毫秒。
- 桌面每个 1600×1000 的盒子占约 19 MB 显存，`detail=0.5` 时约 5 MB。

## 桌面与网页

不透明的效果在 Metal、D3D11（WARP）、Chromium 和 WebKit 上与 CPU 版本每通道相差不超过 2。半透明的效果叠在页面上时，桌面在线性空间混合，网页在 sRGB 空间混合，与其他半透明颜色相同，每通道最多差过 61。要两边一致，把底色作为输入传进来，在效果里 `mix`，最后输出不透明的颜色。

网页入口要多做两件事，其他应用不增加体积：

```moonbit
let driver : @web_signal.SignalWebEntry[App] = @web_signal.SignalWebEntry::with_surfaces(
  app => app.host(),
  effects=@web_core.WebEffectPort::new(),
)
```

```js
import { connectEffects } from "./js/effects.mjs";
await startApp(canvas, mirror, url, { setup: connectEffects });
```

## 测试

`effect.pixels(effect.block(width, height, time, scale, inputs))` 不用显卡，返回直通 RGBA8 像素，适合快照测试。每个像素要几微秒，用 32×32 这样的小图。

## 读取画面

目录第 311 页的波纹和拖尾用的是 `SceneDriver::bind_effect`。只要程序调用了 `sample` 或 `progress`，盒子、文字和子节点就先绘到同一张纹理，再由程序处理。Metal、D3D11、Linux GLES 3 和网页 WebGL 2 支持这条路径。网页要把 `boxEffects` 和 `setup: connectEffects` 一起传给 `startApp`，缺少支持或正在编译时显示原内容。

```moonbit nocheck
let dissolve = @effect.Effect::new(p => {
  p.sample(From, p.uv()).mix(p.sample(To, p.uv()), p.progress())
})
driver.bind_effect(card, dissolve,
  page=() => index.get().to_uint64(),
  progress=() => fraction.get(),
)
```

- `Content` 是盒子内的画面，`Backdrop` 是画它之前父层同一位置的内容。只包括本窗口，系统控件和桌面不能采样。
- `Previous` 是本程序上一帧被接收的输出，第一次为透明黑。改变盒子位置、像素尺寸或比例，换设备或卸载时清空。重试不替换已接收的帧。
- `page` 换值时，保留上一帧为 `From`，当前内容是 `To`。中途换页时，从当时看见的画面接着过渡。没有旧页时两端都取当前内容。`progress` 由应用给出，范围 0 到 1，减少动态效果时取 1。
- 坐标从左上角 (0,0) 到右下角 (1,1)，越界取最近的边。先在预乘 sRGB 上做双线性插值，再返回直通 RGBA。CPU 对照用 `effect.pixels(block, images~, progress~)`，`images` 按输入名给出与盒子等大的直通 RGBA8。
- 保留上一帧不自动请求下一帧。读时间的程序默认运行，其他程序须设 `running=() => enabled.get()`。运行时按 `fps` 请求帧，离开可见区域和减少动态效果时停。关闭请求后，窗口因别的内容重绘时仍会执行程序。
- 每点最多 16 次采样、2,048 次运算，最多 15 个输入。按设备倍率绘制，忽略 `detail`。每个窗口最多两个同时用历史的组，各预留三个槽，计入组的 128 MiB 上限。超过预算时显示原内容。程序先于组滤镜和透视执行，命中和读屏沿用原内容的几何。为覆盖父层变化和任意位置的采样，含画面程序的帧整窗重绘。

## 还没有的

- 直接写 MSL、HLSL 或 GLSL 文本。
- Firefox 没有测过。
