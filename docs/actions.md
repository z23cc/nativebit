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

## 模块订阅与生命周期

需要分发后台消息时，用 `ModuleSet::subscribed(first, describe)` 创建集合。纯函数 `describe` 只读取传入的子状态。每次打开或替换子状态时，集合会复制它返回的订阅列表。不要就地修改子状态中的数组或依赖外部可变值。只需要切换标签时仍可使用 `ModuleSet::new`。

- **共享状态**。用 `Topic("window")` 订阅外观、历史等不可变快照。调用 `publish` 时传入主题、消息和更新函数，把返回的集合存回父模型。发布开始时的订阅者按模块顺序各收到一次消息。新订阅从下一次发布生效。重复声明同一主题只投递一次。`subscribers` 返回独立的 ID 数组。
- **定向回执**。子模块仅在等待结果期间声明 `Ticket("http", ticket)`。对当前集合调用 `owner("http", ticket)`，只有恰好一个模块认领时才返回引用。不同通道可以使用相同编号。同一通道由父模型分配不复用的编号。消费结果后更新子状态，撤销对应订阅。
- **跨帧引用**。`ref_for(id)` 返回的 `ModuleRef` 只保存身份，不持有子状态。投递前用最新集合的 `resolve(ref)` 检查模块是否仍在。切换或替换状态会保留身份，关闭再打开会获得新身份。独立窗口以及同一旧快照分别打开的新模块即使数字 ID 相同，引用也不互通。最后一个模块仍不能关闭。
- **任务释放**。每个窗口的每个任务通道各建一个 `ModuleTasks`。先更新订阅，再按递增的正整数编号调用 `start`。宿主在提交状态后调用 `sync`，特别是在停止轮询之前。`start`、`post_status` 和 `poll` 也会先同步。关闭、取消、所有者改变或冲突会丢弃未读消息并释放句柄。切换到其他标签时仍可收取结果。窗口退出时调用 `dispose`。打开、轮询和释放回调只在 UI 线程执行，应快速返回且不能重入。
- **已出队消息**。`poll` 返回模块引用、任务编号和更新。若消息要排队，消费时还要检查当前引用和在途编号。旧集合仍可用于读取历史状态，不能用来驱动当前窗口的任务。

[RequestLab](https://github.com/z23cc/RequestLab) 的 HTTP 与剪贴板各用一个回执通道。窗口尺寸变化通过主题发送，外观和历史使用同一份不可变的窗口状态。HTTP 句柄仍由平台适配器按在途集合管理，无需再交给第二个任务组。更多用法见[模块任务示例](phase7.md#710-模块订阅与任务归属)。
