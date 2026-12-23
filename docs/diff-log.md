# 差异与日志视图

[目录示例](../apps/catalog/page_code.mbt) 的页面名是 `diff` 和 `log`。两个视图都用 Signal 的固定行高虚拟列表，每个窗格独立提供 `list`、`scroll`、`horizontal` 和 `region`。高度单位为 pt。

## 比较两份源码

在 `moon.pkg` 中导入 `z23cc/nativebit/widgets`。应用持有文本，视图持有文件折叠状态、上下文展开范围和滚动位置。

```mbt
let texts = sc.signal((before, after))
let view = ui.diff_view(sc, parent, 402UL,
  () => Texts(texts.get().0, texts.get().1),
  viewport_h=450.0, layout=Split, context_lines=3,
  on_change=(a, b) => texts.set((a, b)),
  actions=(owner, row, h) => {
    ui.link(owner, row, ui.next_key(), () => "接受", h.accept) |> ignore
    ui.link(owner, row, ui.next_key(), () => "撤销", h.revert) |> ignore
  })
```

- `Split` 默认左右对照，两边横向和纵向同步。`Unified` 先列出删除行，再列出新增行。`soft_wrap=true` 根据可用宽度估算等宽字符列数，长行分成连续的显示行。制表符按八列、宽字符按两列估算，实际宽度依赖字体。
- 新增和删除行有整行底色、行号和符号，改动的词有更深的底色。`highlight` 接收去掉末尾 LF 的单行字符串，返回按 UTF-16 位置排列、不重叠的 `Array[@engine.TextRun]`。视图使用其中的前景色。
- `stats()` 返回新增、删除的行数，包含折叠文件。`next_change()` 和 `previous_change()` 在展开文件中的改动之间循环。`scroll_to_file(i)` 定位文件头，`toggle_file(i)` 切换展开状态。文件和改动索引都从零开始。
- 每处改动前后默认保留三行。第 `i` 处改动前的空隙编号为 `i`，最后一处之后的编号等于改动总数。`expand(i, Down)` 从上往下展开 20 行，`Up` 从下往上展开 20 行，`All` 全展开。修改输入会重置已展开的上下文。
- `accept_hunk(i)` 把第 `i` 处新内容写到旧文本，`revert_hunk(i)` 把原内容写回新文本。两者都通过 `on_change` 报告结果，应用更新信号后画面才变化。自定义操作行在同时传入 `actions` 和 `on_change` 时显示。

### 纯计算和补丁

单独导入 `z23cc/nativebit/diff` 即可使用 `@diff.compare(a, b)`，无需界面或 Signal。每个 LF 都归入它结束的那一行。末行是否换行参与比较，CR 也是内容。`ignore_whitespace=true` 忽略空格、制表符、换页符和 CR，保留 LF 和原始显示文字。`hunks` 的左右范围均从零开始、左闭右开，`stats` 给出行数。纯函数 `accept_hunk` 和 `revert_hunk` 返回新文本，索引无效时返回 `None`。

`@diff.parse_patch(text)` 读取 git diff、git format-patch 或 diff -u，返回多个 `FilePatch`。把解析结果传给 `Patch(files)` 即可显示节选，行号来自补丁头。保留重命名、复制、新增、删除、模式、二进制标记、引号路径和末行换行信息。`file.apply(source)` 检查位置和原文，返回目标文本。解析或应用失败时捕获 `BadPatch(line, reason)`，行号从 1 开始。二进制载荷只显示状态，不应用。补丁没有完整文件，视图不提供接受和撤销操作。

## 追加日志

再导入 `z23cc/nativebit/terminal`。

```mbt
let log = @terminal.LogBuffer::new(line_limit=10000, max_columns=4096)
let view = ui.log_view(sc, parent, 403UL, log, viewport_h=420.0,
  line_numbers=true, filter=() => query.get())
log.append_text("\u001b[32mPASS\u001b[0m\n")
```

`append(bytes)` 和终端共用增量 UTF-8 和转义序列解析器。分块可停在任意字节，流结束时用 `finish()` 收尾。支持 16 色、256 色、RGB、粗体、暗淡、斜体、下划线、删除线、反色和重置。主题决定基础色，前景与背景亮度接近时会调整前景。回车回到行首，退格退一格，后续字符覆盖原内容。其他光标指令和控制字符串被丢弃。

默认保留一万行，当前非空行占一行。每行默认最多 4096 个 Unicode 标量，可配置为 1 到 65536，超出部分丢弃。`line(i)` 从目前最早的一行算起，`first_key()` 和每行的 `key` 是从 1 开始、随淘汰持续递增的序号。`timestamp` 回调按序号提供时间文字，优先于行号。过滤按字面、区分大小写，匹配处高亮。

在底部时自动跟随，向上滚动就暂停。删除最早的行时尽量保留原来正在阅读的行及行内偏移。该行也被淘汰时从剩下的最早一行继续。`follows_end()` 可响应式读取，`jump_to_latest()` 跳到末尾恢复跟随。默认不请求实时播报，`live=true` 将跟随状态和计数标为 `Status`，实际播报取决于宿主。

## 选择、开销和边界

[文字选择](text.md#虚拟列表与自定义排版)使用源行键。拖动和全选只复制已展开、符合过滤条件的文字，包括视口之外的行。软换行之间不插入换行符，行号、增删标记、折叠条和按钮都不复制。分栏的选择留在起始侧。辅助技术从行名读到变更类型，文件头和展开条使用 `Disclosure`。

- 设行数为 n。比较时去掉共同前后缀，按唯一行做一次 patience 排序。通常耗时为扫描文本加 O(n log n)，存储为文本加 O(n)。其余区间共用 262144 个动态规划单元的预算，超出预算的区间合并为一块。纯增删块在两侧最多各滑动 64 行，按空行和缩进选择边界。
- 行配对在前后四行内按相邻字符的相似度选择，每块限制比较量。视图对超过 2048 行的变更块直接按顺序对齐。词级比较把汉字、假名和韩文音节逐字分开，组合字符等保守合并。超过 512 个 UTF-16 单元、词数乘积超过 16384 或共同部分不足四分之一时只显示行底色。
- 默认布局在打开时扫描文本并建立区间索引。连续大段只记录起点和长度。软换行需为各片段记录偏移。滚动时按区间二分查找，仅为可视行和虚拟列表预留行建节点，词级比较和着色也按需运行。行高 30 pt。
- 日志按块解析，多个追加通知合并到同一次帧更新。默认视图只索引新行，过滤或软换行时每次更新重新扫描保留内容。大吞吐时优先使用默认布局。

暂不支持行内评审批注、在差异视图中编辑，以及按行选择评审范围。
