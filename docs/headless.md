# 自定义控件外观

在应用的 `moon.pkg` 导入 `z23cc/nativebit/signal` 和 `z23cc/nativebit/widgets`。可从[组件示例](../apps/gallery_app/)开始。旧版无样式控件的接口见[迁移前的指南](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/headless.md)。

## 一个带状态的按钮

给 [Ui::button](../packages/nativebit/widgets/button.mbt) 传入当前作用域、父节点、稳定键、标题函数和点击回调。保存状态由应用持有。标题函数读取 `saving.get()`，保存期间显示“保存中”，`enabled` 函数返回 `!saving.get()`。操作完成后重新设置状态，按钮会恢复。

## 行为与宿主要求

同一作用域中的控件要使用不同的键。为文本框设置 `label`，即使 `show_label=false` 也要提供有意义的名称。测试时同时检查鼠标、键盘和无障碍操作。

## 统一样式

用 [Palette::light() 或 Palette::dark()](../packages/nativebit/widgets/theme.mbt) 选择配色，并在 `Ui::new` 中传入 `palette` 和 `metrics`。尺寸和间距由布局决定，见[控件接口](../packages/nativebit/widgets/pkg.generated.mbti)。

## 搜索和选择

[Ui::select](../packages/nativebit/widgets/select.mbt) 通过稳定键读取和提交选项。命令搜索使用[命令面板](actions.md)，过滤和高亮行为可对照[测试](../packages/nativebit/widgets/command_palette_test.mbt)。

## 弹层与菜单

[菜单](../packages/nativebit/widgets/menu.mbt)通过命令编号回调应用。[浮层](../packages/nativebit/widgets/overlays.mbt)负责弹出内容。关闭弹层后应检查焦点是否返回触发控件。

## 验证

在仓库根目录运行 `moon test --target all packages/nativebit/widgets`。
