# 电子表格

导入 `z23cc/nativebit/sheets`。工作簿不依赖界面。行列从 0 起，公式里用 A1 记法。

```moonbit
let b = @sheets.Book::new()
ignore(b.add_sheet("销售"))
ignore(b.set("销售", 0, 0, "12"))
ignore(b.set("销售", 1, 0, "36"))
ignore(b.set("销售", 0, 1, "=SUM(A:A)*2"))
let result = b.value("销售", 0, 1).display() // 96
```

目录的 Data 页有可编辑发票。单元格显示 `value` 的结果，`GridFeatures` 通过 `input` 取得原文。双击或 F2 编辑，回车提交后调用 `set`，触发视图刷新。空串清空单元格，开头的单引号强制按文字处理。

## 引用与重算

- 表名忽略大小写。跨表写作 `'My ''Q1'' sheet'!A1`。表名含空格或标点时请加单引号。`rename_sheet` 更新引用，`remove_sheet` 使引用变为 `#REF!`。
- `copy` 在同一表内复制一个单元格。相对引用随之移动，`$A1` 锁列，`A$1` 锁行。`splice_rows` 和 `splice_columns` 从指定位置先删后插，同时调整各表引用。若移动后的单元格越界，操作整体失败。结构变更会重建索引，普通输入只使依赖项失效。
- 支持 1,048,576 行和 16,384 列。整列 `A:C` 和整行 `2:2` 只访问已存入的格。公式最长 8192 个 UTF-16 码元，表达式解析深度最多 64 层，过限返回 `Error(Value)`。求值和失效用显式栈，循环返回 `Error(Cycle)`。
- `value` 默认给一次读取 500,000 个求值步骤。超限返回 `Pending`，不会写进结果缓存。已算完的依赖可复用，未完成的表达式从头求值。大范围可传入更高的 `budget`。用 `Error(e)` 匹配错误，用 `e.text()` 取错误码。显示数字最多 15 位有效数字。

## 支持的公式

算术、百分数、比较、`&` 拼接。文本比较忽略大小写。支持 SUM、AVERAGE、MIN、MAX、COUNT、COUNTA、COUNTIF、SUMIF、ROUND、ABS、MOD、POWER、SQRT、IF、AND、OR、NOT、IFERROR、LEN、LEFT、RIGHT、MID、TRIM、UPPER、LOWER、FIND、SUBSTITUTE、TEXT、VALUE、DATE、YEAR、MONTH、DAY、TODAY、VLOOKUP、XLOOKUP、INDEX、MATCH。

单个引用和区域都保持引用语义。SUM、AVERAGE、MIN、MAX 会略过引用中的文字和逻辑值，直接传入的数字文本则参与计算。`=Z9` 引用空单元格时结果为 0。只有十进制数字（可以有指数）才当作数字输入，NaN、Infinity 和 1_000 都是普通文本。比较和 ROUND 按 15 位有效数字处理。

- COUNTIF、SUMIF 支持比较条件，数字条件不把标题、空白、逻辑值和错误当成数字。SUMIF 从求和区域的左上角起，按条件区域的尺寸取值。通配符条件返回 `Error(Value)`。
- MATCH 支持 0（精确）和 1（升序近似），降序和其他模式返回 `Error(Value)`。VLOOKUP 支持精确和升序近似，XLOOKUP 支持同尺寸的单行或单列精确匹配和未找到时的返回值。没有动态数组，单格公式直接返回范围时取左上角。
- TEXT 接受数值和可转换的数字，仅支持 `0`、`#,##0`、可选的 1 至 15 位小数和百分号，以及 `yyyy-mm-dd` 和 `yyyy/mm/dd`。其他格式（例如 `mm/dd`、`yy-mm`、`$0.00`）、非数字文本或需科学计数法显示的数值返回 `Error(Value)`。

`packages/nativebit/sheets/reference.py` 用 openpyxl 写入固定数据、LibreOffice Calc 24.2.7 无界面重算，导出 812 条公式和结果。表中逐行注明使用 Excel 规则或以 INDEX、MATCH 等代算 XLOOKUP 的原因。四端测试直接读提交的表，明确要求上面未支持的 11 个 TEXT 和 4 个 MATCH 用例返回错误。

日期采用 Excel 的 1900 系统，1 是 1900 年 1 月 1 日，0 按 1 月第 0 日处理。为兼容原有工作簿，60 表示虚构的 1900 年 2 月 29 日，61 是 3 月 1 日。用 `Book::new(today=...)` 提供当天序号，跨日调用 `refresh_today()`。未提供时钟时 TODAY 返回 `#N/A`。

## 读写 .xlsx

```moonbit
let file = @sheets.Xlsx::new(b)
file.widths[("销售", 0)] = 20
file.formats[("销售", 0, 1)] = Pattern("#,##0.00")
file.frozen["销售"] = (1, 0)
file.merges["销售"] = ["A5:B5"]
let bytes = file.write()
let copy = @sheets.Xlsx::read(bytes)
```

`read` 和 `write` 都可能抛出 `XlsxError`。只在内存中处理字节，不读取路径或访问外部链接。`read` 可传 `today`，通过 `copy.book` 读写数据。加载后先检查 `copy.warnings`，其中按名称列出未保留的部件、元素和属性，例如主题、字体、图表、筛选及打印设置。富文本仅保留文字。写回会生成新文件，保留原件以便恢复未支持的内容。

- `formats` 的键是（原样表名，行，列），使用内置格式号 `Builtin(4)` 或自定义格式 `Pattern("yyyy-mm-dd")`。格式供电子表格软件呈现，`Value::display` 始终返回通用表示。
- `widths` 按表名、列保存文件中的字符宽度。`frozen` 是冻结的行数、列数。`merges` 使用 A1 范围。它们记录导入导出时的位置，应用重命名工作表或改变行列结构时要同步修改这些表。
- 支持共享字符串和内联字符串，读入共享公式时按相对地址展开。若首格公式无法解析，保留首格原文，其余格使用文件中缓存的普通值，没有缓存时留空。此时 warnings 会提示 `shared formula: cached values`。写文件不会触发求值或写入 Pending，打开文件时由表格软件重算。只读缓存的查看器在重算前会显示空值。仅支持 1900 日期系统。
- 写入时为 XLOOKUP 等函数调用添加 Excel 所需的 `_xlfn.` 或 `_xlfn._xlws.` 前缀，读入时去掉前缀。能往返保存的函数不一定能在本地求值，具体见上面的函数清单。
- 只收 ZIP 的存储和 DEFLATE 两种方法，拒绝加密、分卷、重复名称和重叠数据。最多 512 项，单项解压至多 16 MiB，压缩比至多 250 倍，整个文件和解压合计分别不超过 64 MiB。校验各项的长度和 CRC32。XML 仅接受 UTF-8，允许五种预定义转义和数字字符引用，拒绝 DTD 及自定义实体。每份 XML 最多 40 层、65 万个元素，每元素至多 128 个属性。读入的单元格和展开列宽合计最多 50 万个。

互验脚本 `python3 packages/nativebit/sheets/xlsx_test.py nb-office` 需要一个已启动且装有 Python、openpyxl 和 LibreOffice Calc 的容器。它分别读取两款软件写入的文件，核对四个后端的输出，再交给 Calc 重算、openpyxl 复核。常规单元测试无需容器。
