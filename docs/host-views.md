# 宿主视图

[文档目录](README.md) · [组件对照表](parity.md)

Signal 布局可容纳 macOS 的 AppKit 视图、Windows 的 Win32 控件、Linux 的 GTK 控件和 Web 的 DOM 元素。它适合需要系统输入法或原生无障碍子树的控件。只有显式安装的窗口使用透明绘制层和完整重绘。

## 在 macOS 接入一个文本框

在应用的 macOS 平台包中实现 [NbHostedView](../platform/macos/native/nb_views_macos.h)，把实现文件编译并链接进可执行文件。工厂名由应用指定。只按类名引用的静态库成员要确保被链接器保留。

```objc
#import "nb_views_macos.h"

@interface CityField : NSTextField <NbHostedView>
@end

@implementation CityField
+ (NSView *)newViewForWindow:(uint32_t)window
                     packed:(uint64_t)packed
                   instance:(uint64_t)instance {
  CityField *field = [CityField new];
  field.placeholderString = @"城市";
  return field;
}
@end
```

在 `run_signal` 的 `on_window(ctx, win)` 回调中安装。多窗口用 `run_signal_windows` 的 `on_window(ctx, win, request)`，从 `request.host.driver()` 取得当前窗口的驱动。每个窗口只装一次，要在显示和安装其他帧扩展之前完成。宿主重启时更换 `session`。下面的 `root` 是同一驱动的布局父节点。

```moonbit
let views = win.install_host_views(ctx, driver, session=1UL, commands=["p"]).unwrap()
let sc = root.scope().child()
let (node, id) = views.host_view(
  sc, root, 10UL, win.view_factory(sc, "CityField"),
  label="城市", radius=8,
  layout=@engine.LayoutStyle::default().with_w(Pt(220)).with_h(Pt(32)),
)
```

工厂和节点使用同一个作用域。返回的 `node` 可以绑定布局和绘制属性，不能再挂子节点。框架管理圆角和焦点标志，其他控制标志仍可绑定。创建原生对象只在主线程执行，工厂要返回新视图。可以实现 `nbSetSuspended:` 暂停和恢复后台工作，实现 `nbInvalidate` 注销观察者。卸载会立即停止按旧身份派发回调，等覆盖原位置的帧被接受后再释放对象。窗口关闭也会清理尚存的对象。

## macOS 的画面和输入

- 通过 `views.state(id)` 读取已挂载视图的状态。创建中、失败或暂停时保留有名称的占位节点。找不到工厂或工厂不符合协议会得到 `Failed(Unsupported)`。自定义异步工厂可用 `report` 按实例回报就绪。macOS 的类名工厂同步返回视图。
- 顶层 Metal 在节点的绘制位置按圆角、裁剪和透明度开孔，菜单、提示和遮罩按后续指令绘制。宿主视图随滚动、等比缩放和裁剪更新。位置和绘制内容在同一个 Core Animation 事务内提交。仅在开孔区域修正 Core Animation 的合成亮度。黑色遮罩盖在白色控件上时与场景一致，其他颜色混合时可能仍有偏差。设备须支持 Metal 片元着色器读取当前颜色附件，否则安装返回 `None`。拒帧保留上次被接受的位置。首次显示重放时，已卸载的实例只画占位。
- 两个原生视图的可见矩形相交时，下方视图显示占位。非等比缩放、非轴对齐变换或不支持的裁剪也会报告具体原因。窗口隐藏、完全裁掉或透明度为零时暂停。需要快照时，应用应提供占位内容，离屏快照不创建原生控件。
- 指针命中扣除后绘制的交互区域。模态层或点击外部关闭的菜单打开时，下层视图不接收按压或滚轮。拖动分隔条时保持原来的捕获。滚轮先交给原生控件，只有沿响应链传出的未处理事件才交给外层。
- Tab 正向进入首个控件，反向进入末个控件。关闭临时菜单后回到原控件和选区。原生点击会通知 `on_press_outside`，监听器无法拦下已交给原生控件的点击。没有可聚焦子项时跳过。原生编辑和组字由 AppKit 管理。示例中的 `commands=["p"]` 把 ⌘P 交给应用。组字期间保留给输入法，⌘Q 仍由系统处理。未消费的 Esc 沿响应链返回窗口。
- 无障碍树中始终保留以 `label` 命名的 Group。真实子树只挂到对应的已显示节点下。可用 VoiceOver 检查朗读顺序、组字时的焦点交接和弹层打开时的隔离。

## 在 Windows 接入一个文本框

在 `@win_signal.run_signal_windows` 的 `on_window(ctx, win, request)` 中，从 `request.host.driver()` 取得驱动。安装时机和节点用法同 macOS。把上例的工厂换成 `win.view_factory(sc, "EDIT")`。单行输入框默认横向滚动，使用与窗口 DPI 匹配的系统消息字体。多行输入框可用 `win.view_factory(sc, "EDIT", style=0x00200044U)`（`WS_VSCROLL | ES_MULTILINE | ES_AUTOVSCROLL`）。也可以传入已注册的窗口类名，在 `WM_CREATE` 中创建带 `WS_TABSTOP` 的子控件。控件由窗口线程创建和销毁。自定义控件应在 `WM_SHOWWINDOW` 隐藏时暂停后台工作。

- 需要 Windows 10 或以上系统和 DirectComposition。打包器和测试程序嵌入[兼容性清单](../platform/windows/native/views.manifest)。自行链接时也要声明 Windows 10 的 `supportedOS`，否则安装返回 `None`。类名无效、分层子窗口创建失败或控件自行销毁时，该节点显示占位并报告 `Failed(Unavailable(reason))`，其他节点继续绘制。
- 系统隐藏分层子窗口的直接显示，DirectComposition 用它的内容作为下层画面。上层按指令顺序开孔，只在孔内修正合成亮度。控件首次显示、恢复或改变尺寸时，先调整位置和大小并要求系统绘制，再把滚动、等比缩放、裁剪和上层像素一起提交。拒帧保留已接受的位置和命中区域。设备恢复或窗口改尺寸后重新建立绘制表面。
- 父窗口按已接受的区域扣除遮挡，再从上到下询问控件的 `WM_NCHITTEST`。隐藏、禁用和返回 `HTTRANSPARENT` 的控件让出命中。滚动条等非客户区接收对应的系统消息。原生左键按下也通知 `on_press_outside`。控件捕获鼠标后独自接收拖动。控件将滚轮消息交给默认窗口过程时，外层可以继续滚动。
- Tab 和 Shift+Tab 在控件之间移动，到边界时交回场景。原生编辑和组字由系统处理。组字以外的 Esc 和预留的 Ctrl 组合键交回场景。例如 `commands=["p"]` 对应 Ctrl+P。每项须为当前键盘布局可以映射的单个可打印 ASCII 字符，无法映射时安装返回 `None`。
- UIA 将原生子树接到命名的 Group 下，与鼠标共用命中逻辑。控件增删、移动、显隐和焦点变化由系统事件更新，无须等待场景重绘。仍需在真机上检查讲述人、跨屏 150% 缩放、输入法候选框位置和原生右键菜单。

### Windows 帧节奏和开销

普通窗口使用不透明翻转交换链和 `Present(1, 0)`，无需创建合成设备。启用视图的可见窗口每次 `Commit` 后在工作线程调用 `DwmFlush`。窗口线程的等待超时设为 50 ms。若调用立即失败，或上次等待仍未结束，本次按约 16 ms 限速，每个窗口最多保留一个未完成的等待。安装前设置 `NB_WIN_PRESENT_STATS=1` 后，`NB_DCOMP` 输出帧号、设备和尺寸代次、等待结果、合成刷新率、上次合成时间和下次预计时间。它们描述桌面合成周期，无法证明每次提交都单独上屏。

启用视图后每帧重绘并复制整张画面。局部重绘留待后续实现，需要保留上一帧的绘制目标，并把新旧开孔范围都计入重绘区域。下表记录了 [Windows CI 运行 51522743019](https://github.com/z23cc/nativebit/actions/runs/51522743019) 使用 WARP 软件光栅化时的耗时。窗口为 1440 × 900，每项预热 4 帧后取 32 帧的平均耗时，包含等待刷新。

| 操作 | 普通窗口 | 启用宿主视图 |
| --- | ---: | ---: |
| 光标闪烁 | 16.281 ms | 16.842 ms |
| 滚动 8 像素 | 16.822 ms | 20.281 ms |

这次运行的桌面合成周期为 15.625 ms。启用视图后，光标闪烁和滚动平均每帧分别多用 0.56 ms 和 3.46 ms。两项平均耗时都超过一个刷新周期，可能错过刷新。尚未测量硬件 GPU 上的开销。

另用两种模拟情况检查窗口线程的等待时间。模拟 `DwmFlush` 立即失败时，窗口线程等待了 17.07 ms。模拟它阻塞 500 ms 时，窗口线程在 51.41 ms 后返回。实测时间包含线程调度开销。尚未在熄屏、锁屏和远程桌面下实测。

## 在 Linux 接入一个文本框

在 `@linux.run_signal_windows` 的 `on_window=(ctx, win, request) => { ... }` 中调用 `win.install_host_views(ctx, request.host.driver(), session=1UL, commands=["p"])`。单窗口使用 `on_window=(ctx, win) => { ... }` 和已创建的驱动。安装要早于窗口显示，不能同时启用透明穿透或系统模糊。节点用法同上，工厂为 `win.view_factory(sc, "GtkEntry")` 或 `win.view_factory(sc, "GtkTextView")`。

安装后也可以通过应用自己的 C++ 绑定调用 [nb_linux_register_view](../platform/linux/native/nb_linux.h)。传入 `ctx.surface_context()`、`win.window_id()`、工厂名和函数指针。工厂在 GTK 线程接收窗口编号、无障碍编号、实例编号和应用的 style 值，返回新建且没有父节点的 GtkWidget。GTK 取得浮动引用。内置工厂忽略 style。自行移除控件会使该实例进入失败状态。

- GTK 控件在 GL 画面下面，只有此类窗口每帧完整重画。按绘制顺序开孔，保留圆角、裁剪、缩放和后绘制的遮挡。拒帧不移动控件。半透明遮罩使用与 Windows 相同的亮度近似。
- 控件处理编辑与输入法。Tab、Esc 和预留的 Ctrl 组合键交给场景。按压从 GTK 回报给场景，后绘制的交互区域和模态层阻止命中。当前 Tab 按整个宿主节点进出，复合控件内部的多级焦点和组字时的快捷键尚未验证。
- 无障碍树保留场景中的 Group。GTK 暴露独立的原生子树，未把它重挂到该 Group 下面。无障碍客户端读取原生控件的顺序可能与场景顺序不同。

## 在 Web 接入一个文本框

让画布和镜像容器在同一个相对定位的父元素内铺满相同的区域，沿用模板的 HTML 和 CSS。接入适配器后，页面每帧都会重绘整个画布。应用入口从 `./js/host_views.mjs` 导入适配器。打包器只为导入它的应用复制该文件。

```js
import { connectHostViews } from "./js/host_views.mjs";

const factories = new Map([["city", () => {
  const field = document.createElement("input");
  field.setAttribute("aria-label", "城市");
  return field;
}]]);

await startApp(canvas, mirror, wasmURL, {
  setup: context => connectHostViews(context, factories, ["p"]),
});
```

在应用初始化时创建扩展并安装视图表。下例中的 `session` 在每次重新加载时更换，`window` 标识当前画布。把 `ext` 和 `views` 保存在应用中，在 `SignalWebExtEntry` 首次初始化前调用一次 `entry.bind_host_views(app => app.views)`。

```moonbit
let ext = @signal.WorkbenchExt::new(driver)
let views = ext.install_host_views(session~, window~).unwrap()
```

在 Wasm 入口导出原生输入回调，通知场景有控件获得焦点或收到按压。

```moonbit
#export_name("nb_wb_view_input")
pub fn nb_wb_view_input(instance : UInt64, kind : Int32, x : Float, y : Float) -> Unit {
  if entry.entry().app() is Some(app) {
    app.views.native_input(instance, kind, x, y)
  }
}
```

挂载节点时使用同名工厂，作用域和节点寿命一致。

```moonbit
let sc = root.scope().child()
let (node, id) = views.host_view(
  sc, root, 10UL, @web_signal.web_view_factory(sc, "city"),
  label="城市", radius=8,
  layout=@engine.LayoutStyle::default().with_w(Pt(220)).with_h(Pt(32)),
)
```

- 工厂同步返回未挂载的新元素，或返回 `{ element, suspend(asleep), destroy() }`。页面隐藏或节点暂停时停止后台工作，重新显示时恢复。元素的大小、位置和缩放由宿主管理。找不到工厂或无法创建元素时显示占位。
- 画布在上方开孔，真实元素留在无障碍镜像里。命名的 Group 用 `aria-owns` 关联它，同一控件只存在一份。菜单的交互区域、圆角外部和模态层遮住的区域都归应用处理。拖动开始后即使指针越过输入框，原有捕获也继续有效。
- 浏览器处理组字和控件内部的 Tab。边界的 Tab、未消费的 Esc 和应用声明的快捷键交回 Signal。上例声明了 ⌘P 或 Ctrl+P，浏览器保留的系统快捷键可能无法转交。原生元素无法继续滚动时，滚轮交给外层。以上事件转交只覆盖当前文档，跨域 iframe 内部事件不会冒泡到宿主页。
- `node bench/web/verify_views.mjs` 在 Chromium 和 WebKit 以 DPR 1 和 2 检查半滚出视口的按钮、半透明菜单、圆角弧线上的中间色、命中、焦点、拒帧和释放。真实屏幕阅读器的朗读顺序和系统输入法还需要人工检查。

## 在文章中嵌入多个应用

在 Web 入口从 `./js/island.mjs` 导入 `mountIsland`。每次 `await mountIsland(parent, "./web.wasm", { label: "住宿天数" })` 在容器内创建独立的画布、读屏树和 Wasm 实例。其他选项沿用 startApp，请勿跨实例共用带状态的 setup 返回值。调用返回对象的 `dispose()` 卸载。见[两个独立计数器](../tests/embed_web/article.html)和[入口](../tests/embed_web/main.mbt)。

根节点下放一个随宽度排版、高度为 Auto、`flex_shrink: 0` 的内容盒子。导出 `nb_wb_content_height() -> Float`，返回该盒子布局后的高度（逻辑点）。宿主在画面提交后向上取整，最多连续调整两次。内容高度不应按可用高度计算。滚轮入口返回 `entry.try_scroll(...)`，到边界后交给网页。普通 Tab 可双向进出画布，模态对话框仍限制焦点。
