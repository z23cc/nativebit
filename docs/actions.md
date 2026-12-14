# 动作目录与多标签应用

同一个“发送”动作可以出现在按钮、快捷键、命令面板和 Web 回放里。用稳定的字符串 `request.send` 标识它。在每次渲染时根据状态计算可用性，在处理消息时再检查一次。这样即使上一个画面的按钮尚未消失，也不会重复发送。

## 从声明到执行

下面的函数假设应用已定义 `Msg`、`Send` 和 `Cancel`，并导入了 `base`。由调用方处理构造错误。

```moonbit
fn commands(
  busy : Bool,
  primary : UInt32,
) -> @base.ActionCatalog[Msg] raise @base.ActionCatalogError {
  @base.ActionCatalog::new([
    @base.action("request.send", "Send", Send,
      shortcut="Primary+Enter", enabled=!busy),
    @base.action("request.cancel", "Cancel", Cancel,
      shortcut="Escape", enabled=busy),
  ], primary_mod=primary)
}
```

- **标识**。首字符限 ASCII 字母或数字，后续还允许 `- . : _`。标识与上下文区分大小写。重复 ID、非法快捷键、同一上下文内解析为同一组合的快捷键都会报错，禁用项也参与检查。
- **按钮与消息**。按钮可用 `catalog.resolve("request.send") is None` 决定禁用。点击时发送携带所有者和 ID 的消息。更新函数检查所有者仍有效，再用当前目录的 `resolve` 取得消息。未知或禁用的动作返回 `None`。
- **快捷键**。用 `catalog.bind(root, lift)` 绑定默认的 `window` 上下文。`lift` 将 ID 转为应用消息。对编辑器的祖先节点另用 `context="editor"`。每个节点绑定一次，匹配沿焦点祖先链进行。禁用项不会拦截父级快捷键。打开模态面板时显式禁用底层动作。Primary 默认是 Meta，Windows 和其他使用 Ctrl 的宿主应传入对应的主修饰键。
- **面板与菜单**。`items()` 只含可执行项，`menu_items()` 保留禁用项，应用负责挂载菜单。两者的数字命令号取声明位置，从 1 开始。用生成这批条目的目录调用 `id_for`，然后按字符串重新检查。若只改变可用性，可保持完整声明顺序不变。跨版本和跨会话只保存字符串 ID。
- **自动化**。`json()` 只序列化 id、title、context、shortcut 和 enabled。上下文限制快捷键绑定，显式调用依据当前可用性。不要把请求参数或正文写进标题。Web 可选导出见 [Web ABI](../platform/web/WEB_ABI.md#7-optional-action-inspection)，使用方法见 [UI 回放](ui-testing.md)。

## 标签的所有权

用 `@element.ModuleSet::new(first)` 创建有序且非空的状态集合。每次操作返回新集合。把结果存回父模型，子模块按不可变值更新。单个集合内新开的标签有递增的 UInt64 标识。关闭中间的活动标签后优先选择右侧，其次左侧。最后一个标签不能关闭。

1. `tabs.view(render, lift)` 仅构造活动子视图，`lift(id, msg)` 捕获渲染时的所有者。为切换的面板提供随 ID 变化的元素 key，避免复用另一个标签的输入状态。
2. 对交互消息先核对 `tabs.active_id()`。对后台结果使用启动时的所有者和任务序号，再调用 `tabs.update(id, msg, reducer)`。不存在的 ID 不会重新创建模块。
3. 由父模型管理跨标签的策略。独立应用 RequestLab 限制为四份内存草稿，共享历史与外观。[并发任务组](phase7.md#79-并发任务组)允许每份草稿各有一个网络请求，窗口统一分配递增编号。切换标签允许后台完成，关闭所属标签会撤销客户端等待。已取消、已关闭或序号过期的结果无法写进新草稿。

## 设计依据

- [NSH 的命令模型](https://github.com/longbridge/nsh/blob/5d7c37b268119ba23f282ad4245dc8bb477836a0/crates/nsh-base/src/command.rs)启发显式应用标识。NativeBit 将同一份声明用于 UI 和 CLI。
- [Rune 的状态管理](https://github.com/anomalyco/rune/blob/98d376e20a28eae2e04c77de868925f5721d88b0/crates/rune/src/states.rs)启发按身份路由子模块事件。NativeBit 保留单个 MVU 更新入口，工具可以读取实时动作。
- [GPUI 的键盘分派](https://github.com/zed-industries/gpui/blob/b0c463b31c2548c3387f92b499a9b180a73968be/crates/gpui/src/key_dispatch.rs)启发按焦点范围绑定。当前支持精确上下文和单次组合键，未引入谓词语言或多段快捷键。
