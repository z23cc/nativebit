# 流程图

`z23cc/nativebit/diagram` 把 Mermaid 流程图排成节点和连线，用方块、文字和[线条](strokes.md)绘制。它不需要浏览器和 JavaScript，三个宿主的排布规则相同。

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

`apps/catalog` 的“Text view”页有示例。目前只支持流程图，时序图、状态图等其他类型显示源码。

## 支持的写法

| 类别 | 写法 |
|---|---|
| 方向 | `flowchart` 或 `graph`，后接 `TD`、`TB`、`BT`、`LR`、`RL` |
| 节点 | `[方框]` `(圆角)` `([胶囊])` `((圆))` `[[子程序]]` `[(数据库)]` `{菱形}` `{{六边形}}` `[/斜边/]` `[\斜边\]` `[/梯形\]` `[\梯形/]` `>旗形]` |
| 连线 | `-->` `---` `-.->` `==>` `~~~`，两端可以是箭头、`o` 或 `x`，`<-->` 是双向 |
| 连线文字 | `-->\|文字\|`、`-- 文字 -->`、`-. 文字 .->`、`== 文字 ==>` |
| 多个节点 | `A --> B --> C`、`A & B --> C` |
| 子图 | `subgraph 名称`、`subgraph 名称 [标题]`，可以嵌套，可以用 `direction` 指定方向，连线可以指向整个子图 |
| 标签 | 引号、`<br/>`、`\n`、`&lt;` 和 `#35;` 一类的字符实体 |

标签里有括号、方括号或竖线时要加引号，例如 `A["foo (bar)"]`，这与 Mermaid 相同。

### 与 Mermaid 不同的地方

- 颜色取自主题。`style`、`classDef`、`class`、`linkStyle` 和 `:::名称` 可以写，不起作用。它们到行尾或引号外的 `;` 为止。
- `click`、`%%` 注释、`%%{init}%%`、文件头的设置与标题，以及 `accTitle`、`accDescr` 都被跳过，标题不显示。
- 标签里的 `<b>`、`<i>`、`<span>` 等标签和 Markdown 的 `*` 被去掉，不改变字体。不认识的标签原样显示。
- 连线的长度由排布决定，`---->` 与 `-->` 相同。`(((双圆)))` 画成单圆。
- 子图里的节点与外面有连线时，这个子图的 `direction` 不起作用，沿用外层的方向。Mermaid 也是如此。
- 排布算法是自己的，节点的位置与 Mermaid 不同。连线经过子图标题时在标题处断开，Mermaid 会画过标题。
- 斜边形状、梯形和旗形只有轮廓，没有底色。

用 2,951 张公开的流程图与 Mermaid 11.17.2 对照：Mermaid 接受 2,845 张，其中 99% 这里也能显示。

### 无法显示的图

图要么完整显示，要么整个显示源码，不会缺一部分。语法有误、使用 `A@{ shape: … }`、连线从子图指向它自己里面的节点，或者超过以下上限时显示源码：

| 上限 | 数值 |
|---|---|
| 源码长度 | 50,000 |
| 每个标签的长度 | 1,000 |
| 节点 | 500 个 |
| 连线 | 500 条，`A & B --> C & D` 算四条 |
| 子图 | 200 个，嵌套 8 层 |
| 连线经过的层数 | 合计 5,000 |

长度以 UTF-16 计。标签的长度按显示出来的文字计，节点名和子图标题也算标签。

## 尺寸、选择与无障碍

- 图比视图宽时先缩小，最多缩到 80%，仍然放不下就横向滚动，操作方式与宽表格相同。
- 图在选区里是一个字符。复制得到带围栏的 Mermaid 源码。
- 辅助技术先读出整张图的节点数和连线数，再逐个读出节点，以及它的连线和方向。这些说法默认是英文，用 `say` 翻译：

```moonbit
fence=@diagram.markdown(say=said => {
  match said {
    Flowchart(nodes~, links~) => "流程图，\{nodes} 个节点，\{links} 条连线"
    Node(name, links) => {
      let links = links.map(link => {
        match link.way {
          To => "，通往 \{link.node}"
          Both => "，与 \{link.node} 互通"
          Plain => "，与 \{link.node} 相连"
        }
      })
      name + links.join("")
    }
  }
})
```

`links` 里的每一项有另一端节点的标签 `node`、连线文字 `label` 和方向 `way`，没有文字时 `label` 是空字符串。双向的和没有箭头的连线在两端的节点里都有，单向的只在起点有。圆点和叉也算箭头。

流式文本里，结束围栏所在的那一行写完之前显示源码，换行后换成图，只变化一次。文本在结束围栏处收尾时，改传 `Markdown` 后换成图。之后的文字不会让它重新排布。

## 体积

没有引用 `diagram` 包的应用不链接它。它给 Web 应用增加约 80 KB，压缩后约 30 KB。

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
