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

## 搜索和选择

固定选项直接使用 `@base.select_view`。需要筛选时，使用 [combo_box_view](../base/combobox.mbt) 和 `combo_box_update`。以下示例沿用前文的包导入。初始化时使用 `@base.ComboBoxModel::closed()`，将视图消息交给 `choose` 并保存它返回的模型和选中键。

```moonbit
///|
let cities : Array[@base.SelectOption] = [
  @base.SelectOption::new(1UL, "杭州"),
  @base.SelectOption::new(2UL, "Shanghai"),
  @base.SelectOption::new(3UL, "Shenzhen", disabled=true),
]

///|
pub fn choose(
  model : @base.ComboBoxModel,
  selected : UInt64,
  event : @base.ComboBoxEvent,
) -> (@base.ComboBoxModel, UInt64) {
  let (next, outcome) = @base.combo_box_update(model, event, cities, selected)
  match outcome {
    Picked(key) => (next, key)
    Idle | Closed => (next, selected)
  }
}

///|
pub fn picker(
  model : @base.ComboBoxModel,
  selected : UInt64,
  theme : @base.Theme,
) -> @element.Element[@base.ComboBoxEvent] {
  let (trigger, popup) = @base.combo_box_view(
    model, event => event, "城市", cities, selected, theme, 101UL,
    placeholder="选择城市", search_label="筛选城市", empty_text="没有匹配项",
  )
  @element.layer_stack(trigger, match popup {
    Some(entry) => [entry]
    None => []
  })
}
```

- **选择**。应用持有选中键。打开时优先高亮已选项。输入后按连续子串筛选，ASCII 字母忽略大小写，其他字符按原文匹配。新查询从第一项可用结果开始。选项重排时高亮跟随键，原项删除或禁用后直接回车不会误选相邻项。
- **焦点**。触发器保留 NBAX v3 ComboBox 语义，弹层内有独立的单行输入框和 ListBox。输入框保持焦点，方向键跳过禁用项，回车选择，Esc 或点击外部关闭。组字时保留上一组已提交结果，候选确认期间不会选择列表项。关闭后清空筛选。
- **分页**。视图与更新函数传入相同的 `visible_rows`，默认 8。每次筛选扫描调用方提供的选项，列表只创建当前页的行。请按窗口高度和皮肤行高设置可见行数。应用负责数据加载。

自绘时把 [select_trigger、select_list](../headless/select.mbt) 与 [combo_box_input](../headless/combobox.mbt) 组合。输入框和列表传同一触发器键、筛选结果和高亮行号。导航回调传入带方向的步长，交给与触发器共用的更新逻辑处理禁用项和分页。确认回调传入稳定的选项键。当前页全部禁用时，方向键会从该页沿指定方向寻找可用项。提供给触发器、选项和翻页按钮的皮肤只做显示。

## 弹层与菜单

- [dialog、popover](../headless/overlays.mbt) 接受应用创建的内容。对话框居中并限制焦点。锚定浮层通过 `anchor_key` 指向可见触发器，可分别设置点击外部关闭、自动聚焦和焦点恢复。Esc 触发 `Cancel`，应用收到关闭消息后从 `layer_stack` 移除对应条目。带关闭回调的弹层在自身边界拦截点击，点击留白不会触发下层按钮或把焦点交给下层输入框。默认皮肤使用 [base.popover](../base/overlays.mbt)。
- `tooltip` 和 `toast` 的装饰内容不参与交互。提示关联触发器，状态通知由应用控制展示时长。
- [menu_view](../headless/menu.mbt) 根据菜单层级生成浮层。应用提供菜单项、行皮肤和面板皮肤，行高需与 `row_h_pt` 一致。使用默认菜单时沿用原有的 [base 接口](../base/menu.mbt)。

## 验证

从源码仓库运行 `moon test --target all --deny-warn headless base`。参见[双皮肤行为测试](../headless/controls_test.mbt)和[样式测试](../base/control_style_test.mbt)。自定义应用可以用 [UI 回放](ui-testing.md) 对比角色、名称、选择状态与焦点。只在相同环境且外观应保持一致时比较像素。

本阶段参考了 [Rune 的单控件](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune-headless/src/controls.rs)与[标签页](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune-headless/src/tabs.rs)的职责划分。NativeBit 复用已有的受控消息、焦点组与 NBAX。搜索交互也参考了 [Rune ComboBox](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune-headless/src/combobox/mod.rs) 的选项标识与组字处理。
