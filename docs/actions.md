# 命令面板与多标签应用

[Studio](../apps/studio/view.mbt) 给出了多文档窗口的完整示例。先确定命令编号与文档身份，再把快捷键、菜单和命令面板接到同一组应用操作。

## 从声明到执行

用 `CommandItem::new` 指定稳定的命令编号与显示名称。把 `CommandPaletteModel::closed()` 放进当前窗口的 Signal，调用 [Ui::command_palette](../packages/nativebit/widgets/command_palette.mbt)，由 `items` 提供可选命令，`on_run` 根据编号执行操作。过滤会改变显示顺序，因此不能把列表位置当作命令编号。可用性取决于当前文档时，执行前再核对一次。

## 标签的所有权

每份文档保留自己的 ID、编辑缓冲和保存状态。将 [布局](dock.md) 中的面板 ID 映射到该文档。重新排序或切换标签时保持 ID 稳定，后台任务的结果按启动时的 ID 投递，避免写入用户后来切换到的文档。

## 模块订阅与生命周期

为独立面板创建 `Scope::child()`。面板卸载时调用 `dispose()`，保留在窗口级的文档状态仍可用于重新挂载。需要随面板取消的工作可以交给 [FrameWork::tasks](../packages/nativebit/signal_work/tasks.mbt)。需要在后台继续的工作由窗口持有，收到回执时核对文档 ID 和任务编号。可运行 [任务测试](../packages/nativebit/signal_work/tasks_test.mbt) 查看作用域释放和迟到回执的处理。

旧版 `ActionCatalog` 与 `ModuleSet` 的示例保存在[迁移前的指南](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/docs/actions.md)。
