# 自定义控件外观

要使用默认按钮，继续调用 `@base.button`。要重排图标、标签或状态提示，可以让 `@headless.button` 处理输入和无障碍语义，自己返回一个带样式的容器。两种路径走同一套运行时。

## 一个带状态的按钮

在应用的 `moon.pkg` 中导入 `"z23cc/nativebit/element"`、`"z23cc/nativebit/headless"` 和 `"z23cc/nativebit/base"`。下面的例子在提交期间更换文案并禁用操作。应用收到 `Save` 后自行更新 `saving`。

```moonbit
///|
pub(all) enum Msg {
  Save
}

///|
pub fn save_button(t : @base.Theme, saving : Bool) -> @element.Element[Msg] {
  @headless.button(
    if saving { "Saving…" } else { "Save" },
    Save,
    42UL,
    state => {
      let style = t.control_style(Solid, size=Large, disabled=state.disabled)
      style.surface().w_pt(120.0).child(
        @element.text(
          state.label, size_pt=style.font_size_pt,
          color=style.foreground, wrap=false,
        ).ax_hidden(),
      )
    },
    disabled=saving,
  )
}
```

每次渲染返回一个新的 `div`。皮肤接收只读的 `ControlState`，包括 `key`、`label`、`selected` 和 `disabled`。复选框与开关的 selected 表示已勾选或开启。组内选项的 disabled 已合并整组和本项状态。

由控件设置根节点的稳定键、角色、标签、焦点和事件。皮肤只负责呈现，重复文案和装饰图形用 `ax_hidden()` 隐藏。不要把另一项可点击或可聚焦的操作嵌入皮肤。需要独立操作时，把它放在同级。为每个控件和选项分配非零且在视图内唯一的键。重排时保留原键。

## 行为与宿主要求

| 接口 | 键盘与状态 | 最低 NBAX |
|---|---|---|
| `button` | 点击、Space、Return 触发消息。替换根节点 keymap 会移除 Return 绑定 | v1 |
| `checkbox`、`toggle_switch` | 点击或 Space 触发消息。应用更新 checked，Return 留给祖先 | v2 |
| `radio_group` | 单选组与分段选择共用。Tab 优先落到已选且可用的选项，双轴方向键及 Home、End 跳过禁用项 | v2 |
| `tab_parts` | 返回 TabList 和 TabPanel，横向移动自动选择。面板引用匹配的选项，没有匹配项时不指定所有者 | v3 |

在宿主入口启用相应版本或更高版本，参见[组件示例](../README.mbt.md#component-gallery)。禁用操作不触发消息。组内选项用 `Choice::new(key, label, msg, disabled=...)` 构造，应用保持唯一的选中键。禁用标签列表只限制切换，面板内容是否禁用由应用决定。

`radio_group` 的返回值可接 `.row()` 或 `.col()`。对 `tab_parts` 返回的列表设 `.row()`，另给面板分配剩余高度。独立应用 RequestLab 的 `app/work_view.mbt` 展示了这种布局。宽度达到 720 点时，标签同时显示方法和请求名称。窄窗口隐藏方法，方向键切换逻辑保持一致。

## 统一样式

[Theme::control_style](../base/control_style.mbt) 接受 Outline、Solid、Ghost 三种外观。Ghost 默认不绘制背景和边框。Small 高 30 点，Medium 至少 34 点，Large 至少 40 点。Medium 和 Large 随主题行高增大。颜色方案、强调色和禁用状态不改变尺寸。同一个尺寸仍可按主题密度得到不同的内间距和字体。

`surface()` 提供水平居中布局、圆角、颜色、焦点环、按下和悬停效果。它本身不注册点击事件。把相同的禁用状态传给行为与样式。完全自绘时可以只导入 headless 和 element，需自行提供可见的焦点提示与足够的点击区域。

## 验证

从源码仓库运行 `moon test --target all --deny-warn headless base`。参见[双皮肤行为测试](../headless/controls_test.mbt)和[样式测试](../base/control_style_test.mbt)。自定义应用可以用 [UI 回放](ui-testing.md) 对比角色、名称、选择状态与焦点。只在相同环境且外观应保持一致时比较像素。

本阶段参考了 [Rune 的单控件](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune-headless/src/controls.rs)与[标签页](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune-headless/src/tabs.rs)的职责划分。NativeBit 复用已有的受控消息、焦点组与 NBAX。输入框、弹窗和下拉框仍使用原有 base 组件。
