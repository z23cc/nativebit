# 拾色器

[文档目录](README.md) · [组件目录示例](../apps/catalog/page_color.mbt) · [公开接口](../packages/nativebit/widgets/pkg.generated.mbti)

应用用 Signal 保存当前颜色。把同一个 `ColorPicker` 交给面板、弹层和独立控件，所有控件就会同步。拖动时，`on_change` 更新预览，松开后 `on_commit` 只调用一次，适合写入撤销记录或最近使用的颜色。

```moonbit
let color = sc.signal(@nb.Color::rgb(39, 134, 218))
let saved = sc.signal(color.peek())
let picker = @widgets.ColorPicker::new(
  sc,
  () => color.get(),
  c => color.set(c),
  on_commit=c => saved.set(c),
)
ui.color_picker(
  sc, parent, 101UL, "主题色", picker,
  swatches=[@nb.Color::rgb(39, 134, 218), @nb.Color::rgba(189, 71, 173, 128)],
) |> ignore
ui.color_button(sc, parent, 102UL, "主题色", picker) |> ignore
```

`color_picker` 默认宽 240 pt，包含饱和度与亮度面板、色相和不透明度滑条、预览和 CSS 输入框。`color_button` 在浮层里打开面板。两者都可以传入应用维护的 `swatches` 数组。传入 `pick=done => …` 时会多一个屏幕取色按钮。宿主取色成功后调用 `done(Some(color))`，取消时调用 `done(None)`。控件本身不读取屏幕。

## 自行组合

- `color_area` 的 `x` 从左向右增大，`y` 从下向上增大。用 `space=Rgb, x=Red, y=Green` 可以固定蓝色通道。
- `color_slider` 可选任一通道，`vertical=true` 时向上增大。透明度滑条和半透明色样下方有棋盘格。
- `color_field` 默认接受整种颜色，回车或失焦时提交，格式错误时恢复显示。指定 `channel` 后，合法的数字会实时预览，超出范围时取端点。
- `color_swatch` 只显示颜色。`color_swatches` 是一组单选项，默认用十六进制颜色命名。
- 在 `ColorPicker::new` 传入 `enabled=() => …` 统一控制可用性。所有调整即时显示，无动画。窗口不支持画布时，纯色背景、滑块、键盘与输入框仍可使用。

方向键调整全量程的 1%，按住 Shift 调整 10%。Page Up 和 Page Down 调整 10%，在面板上调整纵轴。Home 和 End 跳到端点。拖动时按 Escape 恢复起点，不提交。用 Tab 聚焦控件，方向键切换色样，空格或回车选中。面板向辅助技术提供两个可调滑条。

## 通道与 CSS

`picker.channels(space)` 保留编辑坐标。把亮度调到零再调回来，原色相和饱和度仍在。应用回写同一个颜色不会重置坐标，换成其他颜色时重新换算。需要单独换算时用 `ColorChannels::from_color(color, space)` 和 `channels.to_color()`。

| 空间 | x | y | z |
|---|---|---|---|
| Rgb | Red 0–255 | Green 0–255 | Blue 0–255 |
| Hsl | Hue 0–360° | Saturation 0–100 | Lightness 0–100 |
| Hsb | Hue 0–360° | Saturation 0–100 | Brightness 0–100 |
| Oklch | Lightness 0–100 | Chroma 0–0.4 | Hue 0–360° |
| Oklab | Lightness 0–100 | LabA −0.4–0.4 | LabB −0.4–0.4 |

Alpha 在所有空间都是 0–100。OKLCH 超出 sRGB 色域时，显示颜色保持明度和色相，逐步降低彩度。原始坐标仍可从拾色器读取。

`parse_color` 接受 3、4、6、8 位十六进制和 `rgb()`、`rgba()`、`hsl()`、`hsla()`、`hsb()`、`oklch()`、`oklab()`。可以用逗号分隔，也可以用空格分隔并在斜线后写透明度，例如 `rgb(39 134 218 / 50%)`。无法解析时返回 `None`。

`format_color(c, format=Hsl)` 默认使用空格，`legacy=true` 使用逗号。省略格式时输出十六进制，`ShortHex` 只在不丢精度时缩写。`contrast_ratio(a, b)` 计算两个不透明 sRGB 颜色的 WCAG 对比度。半透明颜色请先与实际背景合成。
