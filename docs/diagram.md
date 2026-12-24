# 流程图、时序图与状态图

`z23cc/nativebit/diagram` 排布 Mermaid 流程图、时序图和状态图，用方块、文字和[线条](strokes.md)绘制。它不需要浏览器和 JavaScript，三个宿主的排布规则相同。

给[文本视图](text-view.md)传入 `fence`，语言是 `mermaid` 的代码块就显示为图：

```moonbit
ui.text_view(
  sc,
  parent,
  50UL,
  () => Growing(answer.get()),
  fence=@diagram.markdown(),
)
|> ignore
```

`apps/catalog` 的“Text view”页有示例。支持流程图、时序图和状态图，类图、甘特图等其他类型显示源码。

图要么完整显示，要么整个显示源码，不会缺一部分。

## 流程图

| 类别 | 写法 |
|---|---|
| 方向 | `flowchart` 或 `graph`，后接 `TD`、`TB`、`BT`、`LR`、`RL` |
| 节点 | `[方框]` `(圆角)` `([胶囊])` `((圆))` `[[子程序]]` `[(数据库)]` `{菱形}` `{{六边形}}` `[/斜边/]` `[\斜边\]` `[/梯形\]` `[\梯形/]` `>旗形]` |
| 连线 | `-->` `---` `-.->` `==>` `~~~`，两端可以是箭头、`o` 或 `x`，`<-->` 是双向 |
| 连线文字 | `-->\|文字\|`、`-- 文字 -->`、`-. 文字 .->`、`== 文字 ==>` |
| 多个节点 | `A --> B --> C`、`A & B --> C` |
| 子图 | `subgraph 名称`、`subgraph 名称 [标题]`，可以嵌套，可以用 `direction` 指定方向，连线可以指向整个子图 |
| 标签 | 引号、`<br/>`、`\n` 和下面列出的字符实体 |

标签里有括号、方括号或竖线时要加引号，例如 `A["foo (bar)"]`，这与 Mermaid 相同。

### 与 Mermaid 不同的地方

- 颜色取自主题。`style`、`classDef`、`class`、`linkStyle` 和 `:::名称` 可以写，不起作用。它们到行尾或引号外的 `;` 为止。
- `click`、`%%` 注释、`%%{init}%%`、文件头的设置与标题，以及 `accTitle`、`accDescr` 都被跳过，标题不显示。`%%{` 没有对应的 `}%%` 时显示源码。
- 字符实体可以写成 `&lt;`、`#lt;` 或编号 `#35;`。认识的名称是 `lt`、`gt`、`amp`、`quot`、`apos`、`nbsp`、`le`、`ge` 和 `infin`，标签里有其他名称时整张图显示源码。
- 标签里的 `<b>`、`<i>`、`<span>` 等标签和 Markdown 的 `*` 被去掉，不改变字体。不认识的标签原样显示。
- 连线的长度由排布决定，`---->` 与 `-->` 相同。`(((双圆)))` 画成单圆。
- 子图里的节点与外面有连线时，这个子图的 `direction` 不起作用，沿用外层的方向。Mermaid 也是如此。
- 排布算法是自己的，节点的位置与 Mermaid 不同。连线经过子图标题时在标题处断开，Mermaid 会画过标题。
- 斜边形状、梯形和旗形只有轮廓，没有底色。

用 2,951 张公开的流程图与 Mermaid 11.17.2 对照：Mermaid 接受 2,845 张，其中 99% 这里也能显示。

语法有误、使用 `A@{ shape: … }`、连线从子图指向它自己里面的节点，或者超过以下上限时显示源码：

| 上限 | 数值 |
|---|---|
| 源码长度 | 50,000 |
| 每个标签的长度 | 1,000 |
| 节点 | 500 个 |
| 连线 | 500 条，`A & B --> C & D` 算四条 |
| 子图 | 200 个，嵌套 8 层 |
| 连线经过的层数 | 合计 5,000 |

长度以 UTF-16 计。标签的长度按显示出来的文字计，节点名和子图标题也算标签。

## 时序图

| 类别 | 写法 |
|---|---|
| 参与者 | `participant 名称`、`actor 名称`，可以加 `as 显示的名字`。消息里第一次出现的名称也是参与者 |
| 消息 | `A->>B: 文字`。实线是 `->` `->>` `-x` `-)` `<<->>`，虚线多一个 `-`，例如 `-->>`。`A->>A` 发给自己 |
| 备注 | `Note left of A: 文字`、`Note right of A: 文字`、`Note over A,B: 文字`。跨多个参与者时，文字可以用满这段宽度 |
| 激活 | `activate A` 与 `deactivate A`，或者写在消息里：`A->>+B`、`B-->>-A`。可以叠加 |
| 编号 | `autonumber`、`autonumber 10 5`、`autonumber off`。起始值和步长是 1 到 999999 的整数 |
| 框 | `loop`、`alt` 与 `else`、`opt`、`par` 与 `and`、`critical` 与 `option`、`break`、`rect`，以 `end` 结束，可以嵌套 |
| 分组 | `box 标题` 到 `end`，里面只写参与者 |

文字到行尾、`;` 或 `#` 为止，`#lt;`、`#35;` 一类的字符实体除外，能用的名称与流程图相同。这里没有 `&lt;` 的写法，它的 `;` 会结束文字。文字里只有 `<br/>` 和字符实体起作用，引号、反引号和 `\n` 原样显示。

### 时序图与 Mermaid 不同的地方

- 颜色取自主题。`rect` 和 `box` 后面的颜色不起作用，`box` 的颜色也不算在标题里。
- 编号写在文字前面，例如 `3. 提交订单`。
- 框的每一部分都写出关键字，例如 `else [缺货]`。
- 生命线在文字和备注处断开。消息超过 12 条时，图的下端再画一次参与者。
- 没有结束的激活一直画到底。`accTitle`、`accDescr` 和 `%%` 注释被跳过。

用 1,165 张公开的时序图与 Mermaid 11.17.2 对照：Mermaid 接受 1,145 张，其中 98.9% 这里也能显示。

以下写法显示源码：`create`、`destroy`、`title`、`link`、`links`、`properties`、`details`、`par_over`、`participant A@{ … }`、半边箭头（如 `-|\`）和 `()`，以及没有参与者或参与者不相邻的 `box`。上限是：

| 上限 | 数值 |
|---|---|
| 源码长度 | 50,000 |
| 每个名称和每段文字的长度 | 1,000 |
| 语句 | 500 条 |
| 参与者 | 50 个 |
| 框 | 嵌套 8 层 |
| 生命线与激活条被断开的段数 | 约 30,000，几十个参与者或几十层激活，再加上几百条语句时才会接近 |

## 状态图

| 类别 | 写法 |
|---|---|
| 开头 | `stateDiagram-v2` 或 `stateDiagram`。方向单独写一行，如 `direction LR` |
| 状态 | 名称本身，或者加说明：`名称 : 说明`、`state "说明" as 名称`。同一个状态的第二条说明另起一行 |
| 转换 | `A --> B`、`A --> B : 文字`，可以指向自己 |
| 开始与结束 | `[*] --> A`、`A --> [*]` |
| 复合状态 | `state 名称 {` 到 `}`，可以嵌套，有自己的开始、结束和 `direction`，转换可以指向整个复合状态 |
| 选择、分叉与汇合 | `state c <<choice>>`、`state f <<fork>>`、`state j <<join>>` |
| 备注 | `note left of A : 文字`、`note right of A : 文字`，或者把文字写在下面几行，以 `end note` 结束 |

文字里只有 `<br/>`、`\n` 和字符实体起作用。实体写成 `#lt;` 或 `#35;`，能用的名称与流程图相同。

### 状态图与 Mermaid 不同的地方

- 颜色取自主题。`classDef`、`class`、`style`、`click` 和 `:::名称` 可以写，不起作用。`accTitle`、`accDescr`、`%%` 和 `#` 开头的注释被跳过。
- 备注在状态的左边或右边。状态从左到右或从右到左排列时，`left` 的备注在上面，`right` 的在下面。
- 单独一行 `state A` 也显示这个状态。`<<choice>>`、`<<fork>>` 和 `<<join>>` 写在用到它的转换后面时同样有效，Mermaid 要求写在前面。
- 复合状态不写 `direction` 时从上到下排列，与 Mermaid 相同。它里面的状态与外面有连线时沿用外层的方向。

用 302 张公开的状态图与 Mermaid 11.17.2 对照：Mermaid 接受 294 张，其中 98.3% 这里也能显示。

以下写法显示源码：

- 并行区域 `--`
- 冒号后面的文字里的 `;`，Mermaid 会把它后面的内容当成另一个状态。写成 `#59;`
- 复合状态与它里面的状态之间的转换，或者互相包含的状态
- `[*]`、选择、分叉和汇合的说明，以及 `[*]` 的备注
- `[H]`、`<<history>>`、`hide empty description`、`scale` 和 `note "文字" as 名称`
- 名称里的 `-`，`state` 声明里的除外

上限与流程图相同：500 个状态、500 条转换与备注、200 个复合状态、嵌套 8 层，每段文字 1,000。开始、结束、选择等标记也算状态。

## 尺寸、选择与无障碍

- 图比视图宽时先缩小，最多缩到 80%，仍然放不下就横向滚动，操作方式与宽表格相同。
- 图在选区里是一个字符。复制得到带围栏的 Mermaid 源码。
- 辅助技术先读出整张图的大小。流程图和状态图接着逐个读出节点，以及它的连线和方向；时序图逐条读出消息，带上双方的名字，框是带条件的分组。这些说法默认是英文，用 `say` 翻译：

```moonbit
fence=@diagram.markdown(say=said => {
  let lead = (link : @diagram.NodeLink) => {
    match link.way {
      To => "，通往 \{link.node}"
      Both => "，与 \{link.node} 互通"
      Plain => "，与 \{link.node} 相连"
    }
  }
  match said {
    Flowchart(nodes~, links~) => "流程图，\{nodes} 个节点，\{links} 条连线"
    States(states~, transitions~) => "状态图，\{states} 个状态，\{transitions} 个转换"
    Mark("start") => "开始"
    Mark("end") => "结束"
    Mark("choice") => "选择"
    Mark("fork") => "分叉"
    Mark(_) => "汇合"
    Node(name, links) => name + links.map(lead).join("")
    Sequence(participants~, messages~) =>
      "时序图，\{participants} 个参与者，\{messages} 条消息"
    Message(from, link) => "\{from}\{lead(link)}：\{link.label}"
    Note(names, text) => "\{names.join("、")} 的备注：\{text}"
    Frame(kind, text) => "\{kind} \{text}"
  }
})
```

连线和消息都有另一端的名字 `node`、文字 `label` 和方向 `way`，没有文字时 `label` 是空字符串。流程图里双向的和没有箭头的连线在两端的节点里都有，单向的只在起点有。圆点和叉也算箭头。`Frame` 的第一项是 Mermaid 的关键字，例如 `loop` 或 `else`。`Mark` 给状态图里没有名称的标记起名，`Node` 和 `NodeLink` 里用的就是这个名字。

流式文本里，结束围栏所在的那一行写完之前显示源码，换行后换成图，只变化一次。文本在结束围栏处收尾时，改传 `Markdown` 后换成图。之后的文字不会让它重新排布。

## 体积

没有引用 `diagram` 包的应用不链接它。它给 Web 应用增加约 137 KB，压缩后约 52 KB，其中时序图约占三成，状态图约 11 KB。

## 显示其他代码块

`fence` 是文本视图的通用参数，`@diagram.markdown()` 只是它的一种实现。它收到代码块，返回 `None` 时照常显示代码，返回 [`ShowFence`](../packages/nativebit/widgets/text_fence.mbt) 时由这个函数把内容加进给它的父节点：

```moonbit
fence=block => {
  guard block.language == "badge" else { return None }
  Some((ui, sc, parent, _width) => {
    ui.text(sc, parent, () => block.code, size=13.0, color=p => p.accent) |> ignore
  })
}
```

最后一个参数在布局之后返回视图的宽度。内容的高度只能取决于代码块、主题和这个宽度，这样长文档里的块滚出屏幕再滚回来时高度不变。
