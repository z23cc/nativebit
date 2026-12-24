# 宿主视图

[文档目录](README.md) · [组件对照表](parity.md)

macOS 和 Web 可以把真实的 AppKit 视图或 DOM 元素放进 Signal 布局。它适合需要系统输入法或原生无障碍子树的控件。普通窗口继续使用原来的 Metal 提交路径。只有显式安装的窗口使用透明绘制层和完整重绘。Windows 还没有平台适配。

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
