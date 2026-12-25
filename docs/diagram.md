# Mermaid 图

`z23cc/nativebit/diagram` 排布 Mermaid 图，用方块、文字和[线条](strokes.md)绘制。它不需要浏览器和 JavaScript，三个宿主的排布规则相同。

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

`apps/catalog` 的“Text view”页有示例。未支持的类型显示源码。

图要么完整显示，要么整个显示源码，不会缺一部分。

## 流程图

| 类别 | 写法 |
|---|---|
| 方向 | `flowchart` 或 `graph`，后接 `TD`、`TB`、`BT`、`LR`、`RL` |
| 节点 | `[方框]` `(圆角)` `([胶囊])` `((圆))` `[[子程序]]` `[(数据库)]` `{菱形}` `{{六边形}}` `[/斜边/]` `[\斜边\]` `[/梯形\]` `[\梯形/]` `>旗形]` |
| 扩展形状 | `A@{ shape: doc, label: "发票" } --> B@{ shape: manual-file }`，多个属性用逗号分隔 |
| 连线 | `-->` `---` `-.->` `==>` `~~~`，两端可以是箭头、`o` 或 `x`，`<-->` 是双向 |
| 连线文字 | `-->\|文字\|`、`-- 文字 -->`、`-. 文字 .->`、`== 文字 ==>` |
| 多个节点 | `A --> B --> C`、`A & B --> C` |
| 子图 | `subgraph 名称`、`subgraph 名称 [标题]`，可以嵌套，可以用 `direction` 指定方向，连线可以指向整个子图 |
| 标签 | 引号、`<br/>`、`\n` 和下面列出的字符实体 |

标签里有括号、方括号或竖线时要加引号，例如 `A["foo (bar)"]`，这与 Mermaid 相同。

### 流程图的扩展形状

| 形状 | `shape` 的短名 |
|---|---|
| 常用轮廓 | `rect`、`rounded`、`stadium`、`circle`、`dbl-circ`、`diam`、`hex`、`odd`、`lean-r`、`lean-l`、`trap-b`、`trap-t` |
| 流程与输入 | `fr-rect`、`notch-rect`、`lin-rect`、`div-rect`、`tag-rect`、`st-rect`、`sl-rect`、`win-pane`、`notch-pent`、`tri`、`flip-tri`、`delay`、`curv-trap` |
| 文档与存储 | `doc`、`lin-doc`、`docs`、`tag-doc`、`flag`、`cyl`、`h-cyl`、`lin-cyl`、`datastore`、`bow-rect` |
| 标记与说明 | `sm-circ`、`fr-circ`、`cross-circ`、`f-circ`、`fork`、`bolt`、`hourglass`、`text`、`brace`、`brace-r`、`braces` |

支持这些形状的别名。换行、逗号或右花括号放在双引号里。部分轮廓只描边，标记的说明在下方。
`A@{ icon: "fa:user", form: "square", label: "访客" }` 用本地人像符号。
`img` 只画图片占位符，保留标签供显示和读屏，不请求地址。
宽高 `w`、`h` 各为 1 至 1024 的整数，默认高 48，宽与高相同。
`pos` 为 `t` 时标签在上，默认 `b` 在下。占位符不按远程图片的宽高比调整。

### 与 Mermaid 不同的地方

- 指令到行尾或引号外的 `;` 为止，配色和链接见下表。
- `%%` 注释、`%%{init}%%`、文件头的设置与标题，以及 `accTitle`、`accDescr` 都被跳过，标题不显示。`%%{` 没有对应的 `}%%` 时显示源码。
- 字符实体可以写成 `&lt;`、`#lt;` 或编号 `#35;`。认识的名称是 `lt`、`gt`、`amp`、`quot`、`apos`、`nbsp`、`le`、`ge` 和 `infin`，标签里有其他名称时整张图显示源码。
- 标签里的 `<b>`、`<i>`、`<span>` 等标签被去掉。反引号包围的 Markdown 字符串按行提取正文，保留换行，不改变字体。不认识的标签原样显示。
- 流程图标签中的 `fa:fa-twitter`、`fa:fa-ban`、`fa:fa-spinner`、`fa:fa-camera-retro` 和 `fab:fa-truck-bold` 用本地字符替代，其余图标名保留原文。
- 连线的长度由排布决定，`---->` 与 `-->` 相同。`(((双圆)))` 画成单圆。
- 子图里的节点与外面有连线时，这个子图的 `direction` 不起作用，沿用外层的方向。Mermaid 也是如此。
- 排布算法是自己的，节点的位置与 Mermaid 不同。连线经过子图标题时在标题处断开，Mermaid 会画过标题。
- 斜边形状、梯形和旗形默认只有轮廓，可以指定底色。

### 流程图和状态图的配色

| 指令 | 例子 |
|---|---|
| 样式类 | `classDef done fill:#163,stroke:#2b7,color:white`，流程图可用 `default` 作默认类 |
| 指定节点 | `class A,B done` 或 `A:::done`，也能先引用后定义 |
| 直接指定 | `style A stroke-dasharray:5 3`，同一属性优先于类 |
| 连线 | `linkStyle 0,2 stroke:#d80,color:#850,fill:#ffe`，按书写顺序从 0 编号，`default` 指全部。底色和字色用在连线文字上 |

可以写不透明的颜色名、十六进制或函数颜色。虚线长度和间距各为 1 到 1,000 的整数，只写一个数时两者相同。无效的值忽略，没指定的颜色跟随主题。文字在指定底色上的对比度不到 4.5∶1 时改为黑或白。

### 流程图的链接

写 `click A href "https://example.org" "说明"`，`href` 和说明可省。传入 `fence=@diagram.markdown(on_link=处理链接)` 后，点击、回车、空格和读屏操作都把 `@markdown.Link` 交给应用，和文本视图的链接一样。仅接受 `https:`、`http:` 和 `mailto:`，不执行函数，也不自行打开地址。没有回调时是普通节点。

用 2,951 张公开的流程图与 Mermaid 11.17.2 对照：Mermaid 接受 2,845 张，其中 99% 这里也能显示。

语法有误、形状名或属性不受支持、连线从子图指向它自己里面的节点，或者超过以下上限时显示源码：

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

- 配色见流程图。状态图不支持默认样式类，`click` 不起作用。`accTitle`、`accDescr`、`%%` 和 `#` 开头的注释被跳过。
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

## 类图

| 类别 | 写法 |
|---|---|
| 声明 | `classDiagram`，可写 `direction LR`、`namespace 库 { … }` 和 `class 架~T~` |
| 内容 | 花括号内每行一个成员，或 `架 : +取件() T`。标注如 `<<interface>>` |
| 关系 | `架 "1" o-- "0..*" 包裹 : 存放`。实线 `--`、虚线 `..`，两端可加 `<|`、`<`、`*`、`o`、`()`，右端箭头反向 |
| 备注 | `note "说明"` 或 `note for 架 "说明"` |

泛型用尖括号显示，不支持逗号分隔的类型参数。属性和方法分段，保留可见性等符号。两端的数量合写在关系名上方。命名空间可以用点分层，里面只声明类和命名空间，连线写在外面。同名的棒棒糖接口各自独立。类图的回调和链接显示源码。类和实体沿用流程图上限，各图另限 1,000 行成员或属性。

## 实体关系图

| 类别 | 写法 |
|---|---|
| 实体 | `erDiagram` 后写实体名，可加别名 `SCAN["扫描"]`，方向同类图 |
| 属性 | 实体的花括号内写类型、名称、可选的 `PK`、`UK`、`FK`（多个用逗号分隔）和双引号备注 |
| 关系 | `包裹 ||--o{ 扫描 : "经过"`。标识关系用实线，非标识用 `..`。右端 `||`、`o|`、`|{`、`o{` 分别是一、零或一、一至多、零至多，左端镜像 |

也支持基数别名如 `one or more`、`many(0)`，关系可写 `to`、`optionally to`，用 `subgraph`、`end` 分组。多词关系名应加双引号，否则显示源码。两种图都可用 `:::`、`classDef` 和 `style` 配色。实体关系图的样式值会去掉空格，例如 `5 5` 读成 `55`。两种图的读屏摘要在公开的 `Said` 增加了 `Classes`、`Entities`，穷举匹配要补上这两项。读完数量后按声明顺序读成员和关系。

## 饼图

| 类别 | 写法 |
|---|---|
| 开头 | `pie`，同一行可以跟 `showData` 和 `title 标题`，标题也可以单独写一行 `title 标题` |
| 每一份 | `"名称" : 数值`，名称要加引号，数值是大于等于 0 的数，可以带小数 |

圆饼从顶部顺时针排，右侧图例带色块、名称、百分比，写了 `showData` 时还有数值本身。颜色取自主题，第六份之后把主题色向底色混合再用一轮。每一份用一段粗弧画出，弧的半径是一半、粗细等于半径，两端就是这一份的边。

### 饼图与 Mermaid 不同的地方

- 每一份之间不用 `;` 分隔，与 Mermaid 相同。用 17 张饼图与 Mermaid 11.17.2 逐项对照（名称、数值、占比）：Mermaid 接受 10 张，这里显示 9 张，画出的数据与 Mermaid 内部的数据完全一致；Mermaid 拒绝的 7 张这里也拒绝。
- 全部数值都是 0 时显示源码；Mermaid 能通过语法检查，但画不出圆饼。
- 上限与流程图相同：500 份，每段文字 1,000。

## 甘特图

| 类别 | 写法 |
|---|---|
| 开头与标题 | `gantt`，`title 标题` |
| 日期形式 | `dateFormat YYYY-MM-DD`，可带 `HH:mm`，也可以是 `DD-MM-YYYY` 等由 `YYYY MM DD HH mm ss` 和分隔符组成的形式，也可以是 `X`（自 1970 年起的秒数）或 `x`（毫秒数） |
| 轴 | `axisFormat %m/%d`（可用 `%Y %y %m %d %H %M %b %a %s %%`），`tickInterval 1week`（`day`、`week`、`month`、`year`，别的单位读过不用） |
| 分组 | `section 名称` |
| 任务 | `名称 :done, id, 2025-01-06, 2025-01-10`。标记有 `done`、`active`、`crit`、`milestone`、`vert`（一条沿全图向下的竖线）；可以是 `after id` 或 `until id` 加时长或日期；时长可以是 `3d`、`1.5d`（保留半天）、`2w`、`12h`、`30m`、`1M`、`1y`，日期也可以只给一个：单独一个日期是结束日期，开始是它前面那个任务的结束；只给开始时用 `开始, 时长` |
| 排除 | `excludes weekends`、`excludes friday, 2025-12-25`，或带周几名字与日期；时长从开始的第二天起逐天往后走，被排除的日子把结束日往后推一天；条画到最后一次推之前的结束日，`after` 用推完的结束日（里程碑不移动）。`weekend friday` 或 `weekend saturday` 决定周末是哪两天。`inclusiveEndDates` 让结束日期也算在内；`includes` 显示源码 |

时间只来自源码，从不读钟表，所以没有“今天”的竖线。可以写但不起作用的：`todayMarker off/on`、`click`、`link`、`weekday monday`（一周从哪天开始，只影响 Mermaid 的周显示）、`init` 里的颜色。画不出的写法显示源码：`topAxis`、指向不存在或绕成一圈的 `after`/`until`、第一个任务不给开始日期、日期写错（如 13 月、2 月 30 日）、结束日既不是日期也不是时长、`excludes` 里不认识的词。

### 甘特图与 Mermaid 不同的地方

- 里程碑画在它那段时间的中间，`vert` 是主题的警告色竖线，`done` 是灰条，`active` 是绿色，`crit` 是红色，一般任务是主题的强调色。
- `after` 与 `until` 可以指向写在后面的任务。
- 用 54 张甘特图与 Mermaid 11.17.2 逐项对照（每个任务的起止、标记、分组）：Mermaid 接受 44 张，这里显示 42 张且数据完全一致，另外 2 张显示源码（`after` 指向不存在的任务、任务成圈）；Mermaid 拒绝的 10 张这里也拒绝。Mermaid 文档页的 11 个例子全部画出。
- 刻度间距至少留 56，`tickInterval` 小于这个间距时按间距画。
- 上限是：500 个任务，200 个分组，每个任务最多 12 段说明，时长最长 36,500 天。

## 时间线、旅程图与思维导图

| 类别 | 写法 |
|---|---|
| 时间线 | `timeline`，后面可以跟 `TD`（也可以第一行就是 `title 标题`），`section 分组`，然后 `时间 : 事件 : 事件`（一个时间可带几个事件），同一时间的下一个事件写成行首带冒号的 `: 事件`；只写时间不写冒号时是一个还没有事件的时间。写成 `LR` 的横排显示源码 |
| 旅程图 | `journey`，`title 标题`，`section 分组`，然后 `任务: 分数: 参与者, 参与者`，分数是 0 到 999 的整数，画时按 0 到 5 的刻度，超出的站在端点 |
| 思维导图 | `mindmap`，下面按缩进写树：`名称[方框]`、`(圆角)`、`((圆))`、`{{六边形}}`、`)云(`，没有括号就是圆角框。括号少写一个也认。`:::类别` 和 `::icon(...)` 可以写，不起作用 |

时间线沿一条竖线排：各分组有一条浅色带，时间在左，事件在右。旅程图的圆点按分数高低排成一条线，各分组也有一条浅色带，参与者写在任务下面。思维导图从左向右展开，结点都画成圆角框（图里不再区分方框、圆、六边形、云形），颜色按结点轮换主题色。思维导图的含义在缩进里，所以它读的是源码原文，缩进可以是空格或制表符。

### 与 Mermaid 不同的地方

- 用 49 张图与 Mermaid 11.17.2 逐项对照（时间与事件、分数与参与者、树的父子）：时间线 22 张里 Mermaid 接受 20 张、这里显示 19 张（写成单词的时间段那种多拒绝 1 张），拒绝的 2 张也拒绝；旅程 7 张里接受 6 张、显示 5 张（分数写成单词如 `six` 的显示源码），拒绝的 1 张也拒绝；思维导图 20 张接受与显示都是 18 张。三份文档页的例子（6、2、13 个）全部画出。
- 思维导图只有一个根，第二个根显示源码，深度最多 16 层，结点最多 300 个，与 Mermaid 相同。时间线最多 200 个时间、每个时间 50 个事件；旅程最多 500 个任务、每个任务 20 位参与者。

## Git 图、象限图与 XY 图

| 类别 | 写法 |
|---|---|
| Git 图 | `gitGraph`（后面可跟 `LR`、`RL`、`TB`、`BT` 或一个冒号），`commit`（可带 `id: "…"`、`tag: "…"`、`type: NORMAL/REVERSE/HIGHLIGHT`）、`branch 名称`（可带 `order: 数`，写了名字的分支会成为当前分支）、`checkout 名称` 或 `switch 名称`、`merge 名称`、`cherry-pick id: "…"`（可带 `parent: "…"`） |
| 象限图 | `quadrantChart`，`title 标题`，`x-axis 左 --> 右`，`y-axis 下 --> 上`，`quadrant-1 名称` 到 `quadrant-4 名称`，然后 `名称: [0.3, 0.6]`，点名后面可以带 `:::类别`；`classDef` 可以写，不起作用 |
| XY 图 | `xychart-beta`（也可以只写 `xychart`），`title "标题"`，`x-axis [一, 二]`（前面可加轴名，引号可写可不写），`x-axis "轴名" 0 --> 100` 给数字轴，`y-axis "轴名" 0 --> 100`，然后 `bar […]` 和 `line […]`，行首可带 `"行名"`（两行以上有名字时，图上方画一行带色块的图例）；数值可为负，超出纵轴范围的点停在边上；`horizontal` 把图横过来 |

Git 图按方向长：`LR` 向右、`TB` 向下、`RL`、`BT` 反着来。每个分支一条线（按 `order:` 排，没有的接在后面），提交是点，名字和标签写在点上方，`HIGHLIGHT` 是黄色点，`REVERSE` 带叉，合并的提交有两个父点，cherry-pick 出来的提交带上被摘的那个提交作第二个父点。`%%{init}%%` 和文件头里只改主题、字体、颜色与各图外观的设置照常读过；改分支名字或分支顺序的（如 `mainBranchName`、`mainBranchOrder`，写在文件头 `config` 里也一样）显示源码。象限图是四格方框，点的位置是 0 到 1 的坐标，颜色按顺序取主题色。XY 图的条按名称分组并排，折线连点（源码里给点写的字不画在图上），纵轴刻度按 1、2、5 的步长自动取整，除非源码写了范围。

### 与 Mermaid 不同的地方

- 象限图与 XY 图点后面的 `radius:`、`color:` 等样貌写法可以写，不起作用，与其他图的颜色规则相同。象限坐标必须在 0 到 1 之间，在外面时显示源码，Mermaid 也拒绝。
- 用 71 张图与 Mermaid 11.17.2 逐项对照（提交与父点、分支、标签；点的坐标；轴与每一行数值）：Git 图 47 张接受与显示都是 43 张，拒绝的 4 张也拒绝；象限图 8 张是 6 对 6，拒绝 2 张；XY 图 16 张是 14 对 14，拒绝 2 张；画出的数据全部一致。三份文档页的例子（20、3、6 个）全部画出。
- 上限是：Git 图 500 个提交、200 个分支；象限图 500 个点；XY 图 20 行数据、每行 500 个数、100 个名称。

## 桑基图

| 类别 | 写法 |
|---|---|
| 开头 | `sankey-beta` 或 `sankey` |
| 每一行 | 三列 CSV `起点,终点,流量`，含逗号、换行或引号的字段用双引号括起，引号内 `""` 表示双引号；空行跳过 |

结点按最长路径分列，汇点排在最后一列，柱高与流量成正比，流向用半透明三次曲线带连接，标签写出结点名与流量且互不重叠。自环、有环、负数、总流量为 0 或超过 500 个结点、500 条流向时显示源码。结点名允许中文等非 ASCII 字符。公开的 `Said` 增加了 `Sankey`，穷举匹配需补上这一分支。

## 块图

| 类别 | 写法 |
|---|---|
| 开头与列数 | `block-beta` 或 `block`；`columns 3` 指定每行列数（1 到 100），`columns auto` 按一行排列 |
| 块与跨度 | 沿用流程图的节点括号形状（引号可写可不写）和 `@{ … }`，后面可接 `:2` 表示跨列，`space` 或 `space:2` 留空位 |
| 块箭头与分组 | `id<["文字"]>(right)`（方向可写 `right`、`left`、`up`、`down`、`x`、`y` 或逗号组合）；`block`、`block:名称["标题"]:跨度` 到 `end` 嵌套子网格 |
| 连线与配色 | 连线、`style`、`classDef`、`class`、`:::`、`linkStyle` 和 `click` 与流程图相同 |

列数或跨度超过 100、块超过 500 个、连线超过 500 条、嵌套超过 8 层或 `block` 未闭合时显示源码。公开的 `Said` 增加了 `Blocks`，穷举匹配需补上这一分支。

## 需求图

| 类别 | 写法 |
|---|---|
| 开头与方向 | `requirementDiagram`，可写 `title 标题` 与 `direction TB`、`BT`、`LR`、`RL` |
| 需求与元素 | `requirement`、`functionalRequirement`、`interfaceRequirement`、`performanceRequirement`、`physicalRequirement`、`designConstraint`（含 `id`、`text`、`risk`、`verifymethod`）和 `element`（含 `type`、`docref`），名称可加双引号 |
| 关系与配色 | `甲 - satisfies -> 乙` 或 `乙 <- copies - 甲`，关系有 `contains`、`copies`、`derives`、`satisfies`、`verifies`、`refines`、`traces`；可用 `:::`、`classDef`、`class` 和 `style` 配色 |

`risk` 取 `low`、`medium`、`high`，`verifymethod` 取 `analysis`、`demonstration`、`inspection`、`test`（大小写不限）；`contains` 画带十字圆圈的实线，其余关系画虚线箭头。沿用流程图上限，字段总数上限 1,000 行。公开的 `Said` 增加了 `Requirements`，穷举匹配需补上这一分支。

## C4 图

| 类别 | 写法 |
|---|---|
| 开头 | `C4Context`、`C4Container`、`C4Component`、`C4Dynamic`、`C4Deployment`，可写 `title 标题` |
| 角色与元素 | `Person`、`System`、`Container`、`Component`，以及 `Db`（圆柱）、`Queue`（横置队列）和 `_Ext`（外部虚线框）组合；支持位置参数与 `$techn`、`$descr`、`$shape`、`$link` 等具名参数 |
| 边界与部署 | `Enterprise_Boundary`、`System_Boundary`、`Container_Boundary`、`Boundary`、`Deployment_Node`、`Node`、`Node_L`、`Node_R`，以 `{ … }` 嵌套 |
| 关系与样式 | `Rel`、`BiRel`、`Rel_Back`、`Rel_U`、`Rel_D`、`Rel_L`、`Rel_R`、`Rel_Neighbor`、`RelIndex`；`C4Dynamic` 自动为关系按序编号；`UpdateElementStyle`、`UpdateRelStyle` 可指定配色，`UpdateLayoutConfig` 读过不用 |

沿用流程图上限（500 个元素、500 条关系、200 个边界、嵌套 8 层）。公开的 `Said` 增加了 `C4`（本轮共增加 `Sankey`、`Blocks`、`Requirements`、`C4` 四项），穷举匹配需补上这些分支。

## 尺寸、选择与无障碍

- 图比视图宽时先缩小，最多缩到 80%，仍然放不下就横向滚动，操作方式与宽表格相同。
- 图在选区里是一个字符。复制得到带围栏的 Mermaid 源码。
- 辅助技术先读出整张图的大小。流程图和状态图接着逐个读出节点，以及它的连线和方向；时序图逐条读出消息，带上双方的名字，框是带条件的分组；饼图逐份读出名称、数值和占比，甘特图逐个读出任务和它的起止日期。这些说法默认是英文，用 `say` 翻译：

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
    Classes(n, m) => "类图，\{n} 个类，\{m} 条关系"
    Entities(n, m) => "实体关系图，\{n} 个实体，\{m} 条关系"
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
    Pie(slices~) => "饼图，\{slices} 份"
    Slice(name, value, part) => "\{name}：\{value}，占 \{part}%"
    Gantt(sections~, tasks~) => "甘特图，\{sections} 个分组，\{tasks} 个任务"
    Dated(name, from, to) =>
      if to == "" { "\{name}，在 \{from}" } else { "\{name}，从 \{from} 到 \{to}" }
    Period(name, events) => "\{name}：\{events.join("；")}"
    Scored(name, score, actors) => "\{name}，\{score} 分，\{actors.join("、")}"
    Commit(name, branch) => "\{name}，在 \{branch} 上"
    Point(name, _, _) => name
    Row(bar, n, title, values) =>
      "\{if title != "" { title } else if bar { "bar" } else { "line" }}：\{values.join(", ")}"
    Timeline(periods~) => "时间线，\{periods} 个时间"
    Journey(tasks~) => "旅程图，\{tasks} 个任务"
    Mindmap(nodes~) => "思维导图，\{nodes} 个结点"
    Git(commits~, branches~) => "Git 图，\{commits} 个提交，\{branches} 个分支"
    Quadrant(points~) => "象限图，\{points} 个点"
    Xy(series~, points~) => "XY 图，\{series} 行数据，\{points} 个点"
    Sankey(nodes~, links~) => "桑基图，\{nodes} 个结点，\{links} 条流向"
    Blocks(blocks~, links~) => "块图，\{blocks} 个块，\{links} 条连线"
    Requirements(items~, relations~) =>
      "需求图，\{items} 个条目，\{relations} 条关系"
    C4(elements~, relations~) =>
      "C4 图，\{elements} 个元素，\{relations} 条关系"
  }
})
```

连线和消息都有另一端的名字 `node`、文字 `label` 和方向 `way`，没有文字时 `label` 是空字符串。流程图里双向的和没有箭头的连线在两端的节点里都有，单向的只在起点有。圆点和叉也算箭头。`Frame` 的第一项是 Mermaid 的关键字，例如 `loop` 或 `else`。`Mark` 给状态图里没有名称的标记起名，`Node` 和 `NodeLink` 里用的就是这个名字。

流式文本里，结束围栏所在的那一行写完之前显示源码，换行后换成图，只变化一次。文本在结束围栏处收尾时，改传 `Markdown` 后换成图。之后的文字不会让它重新排布。

## 体积

没有引用 `diagram` 包的应用不链接它。它给 Web 应用增加约 137 KB，压缩后约 52 KB，其中时序图约占三成，状态图约 11 KB；本节八种图（饼图到 XY 图）合计约 108 KB，压缩后约 45 KB。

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
