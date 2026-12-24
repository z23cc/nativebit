# 窗口语言和组件文案

在组件目录的 Labels 页切换英语、德语、简体中文和阿拉伯语。每个窗口保留自己的语言信号，切换语言会更新已挂载的文字，文件计数不变。这里的阿拉伯语示例只切换文字。

## 为应用生成 Texts

在应用的 `app/locales/` 下每种语言放一份 UTF-8 JSON。英文主表 `en.json` 定义键和具名参数。例如以下两份文件。

```json
{"greeting":"Welcome, {name}", "files":{"one":"{count} file ready","other":"{count} files ready"}}
```

`zh-Hans.json` 只需要一种整数形式。

```json
{"greeting":"你好，{name}", "files":{"other":"{count} 个文件已就绪"}}
```

在应用根目录运行 SDK 自带的命令。它只用 Python 标准库和 MoonBit 工具链中的 `moonfmt`，不联网。把 `app/texts.mbt` 连同 JSON 提交。在 CI 里用第二条命令，输入有误或生成结果过期都会失败，不写文件。

```sh
python3 "$SDK/scripts/nativebit.py" texts
python3 "$SDK/scripts/nativebit.py" texts --check
```

也可以在 `texts` 后指定包含 `locales/` 的包目录，输出就在该包。键和参数用小写字母开头的 MoonBit 标识符，后面可接数字或下划线。键不能用 `new` 或 `preferred`。每个译文和每个复数分支都要保留全部具名参数。重复键、缺键、未知键、缺分支、错误占位符都会报错。明确要沿用上一级时，把该键的值写成 `null`。查询 `zh-Hant-TW` 时依次尝试 zh-Hant-TW、zh-Hant、zh、en，忽略大小写，接受下划线。

## 在绑定中读取

下面的 `sc`、`ui` 和 `body` 是页面作用域、界面和父节点。生成的方法由编译器检查键名和实参。把读取放在回调里，别在挂载时存下翻译结果。

```moonbit
let language = sc.signal(Texts::preferred(["de-AT", "en"]))
let texts = Texts::new(() => language.get())
ui.text(sc, body, () => texts.greeting(name="Mina"), size=18, color=p => p.text_primary) |> ignore
ui.text(sc, body, () => texts.files(count=3), size=14, color=p => p.text_muted) |> ignore
language.set("zh-Hans")
```

复数消息以具名 `count : Int32` 的绝对值按 CLDR 48 整数规则分类，插值保留符号。其他参数都是 String。命中父语言时使用父语言的规则。生成器按需写入每组规则一次。

| 语言 | 必填分支 |
|---|---|
| zh-Hans、zh-Hant、ja、ko、th、vi、id | other |
| en-US、en-GB、de、nl、tr、sv、da、nb、fi、hi | one、other |
| fr、es、it、pt-BR、pt-PT | one、many、other |
| pl、ru、uk | one、few、many |
| cs | one、few、other |
| he | one、two、other |
| ar | zero、one、two、few、many、other |

接入[窗口偏好](system.md#窗口偏好)后，可用 `let language = sc.memo(() => Texts::preferred(prefs.languages.get()))` 跟随系统首选语言。地区与语言独立。

## 组件的默认文案

`ui.with_words` 返回共享原窗口状态的 Ui。回调接收 `WidgetText` 和英文原文。应用可在这里读语言信号，按需翻译默认文字和读屏标签。显式传给组件的文字优先。带参数的键表示整句话，例如 `Results(title, count)`，译文可以调整顺序和复数形式。

应用可选择导入 `"z23cc/nativebit/words"`，内置简体中文、繁体中文、日语和德语。支持 `zh-Hans`、`zh-Hant`、`ja`、`de` 和带地区后缀的标签，忽略大小写，接受下划线。应用译表和预置词都把 zh、zh-CN、zh-SG、zh-MY 归为简体，zh-TW、zh-HK、zh-MO 归为繁体。有明确文字标记时以标记为准，例如 zh-Hant-CN 用繁体。应用有精确地区译表时先用该表。其余预置词使用组件提供的英语。应用文案可以独立选择语言，例如目录的阿拉伯语模式下，问候和计数用阿拉伯语，复制按钮用英语。

```moonbit
let localized = ui.with_words(@words.for_language(() => language.get()))
localized.copy_button(sc, body, 1118UL, () => texts.files(count=3)) |> ignore
```

需要覆盖个别词时，把其他键交给预置函数。例如下面把“复制”明确为“复制摘要”。

```moonbit
let defaults = @words.for_language(() => language.get())
let summary = ui.with_words((key, english) => match key {
  Copy if language.get() == "zh-Hans" => "复制摘要"
  _ => defaults(key, english)
})
```

维护内置译表时，编辑 `packages/nativebit/words/locales/` 下的 JSON，运行 `python3 -B scripts/generate_words.py`。CI 加 `--check` 检查全部 `WidgetText` 键、参数、复数分支和生成结果。只使用 widgets 的应用不会链接内置译表。

已接入命令面板、表单输入、选项、标签、按钮和反馈组件。必填项用 `localized.required()`，已有的 `@widgets.required("请输入姓名")` 继续使用应用指定的提示。日期和时间字段、导航、颜色、表格、代码和富文本编辑器、差异与日志视图也通过同一入口读取默认文案。检查器、键盘键名、应用传入的字符串和表情数据集里的名称保留原文。表格的排序标签和表情面板的标签留空时使用对应的默认译文。

## 窗口格式

导入 `z23cc/nativebit/format`。每个窗口从[偏好](system.md#窗口偏好)读取首选语言、地区、周首日和时制，应用也可直接选用 `@format.de_de` 等常量或调用 `@format.Locale::new("en-GB", hour24=false, first_day=7)`。周一为 1，周日为 7。没有进程级设置。

```moonbit
let locale = sc.memo(() => @format.from_window(prefs))
let fields = ui.with_locale(() => locale.get())
fields.number_input(sc, body, 1UL, "金额", () => amount.get(), n => amount.set(n)) |> ignore
fields.date_input(sc, body, 2UL, "日期", () => date.get(), d => date.set(d)) |> ignore
```

`with_locale` 同时设置组件词条、日历、日期选择器、时间框和数字框。需自定义文案时在它后面调用 `with_words`。显式 `week_start` 和 `hour12` 优先。切换时制或上下午位置会重建时间段，未完成的单个数字会丢弃。12 小时制的标签不补小时的前导零，时间框的可编辑段仍保留两位。

这是一份手写的小表，四端运行相同的 MoonBit 代码，不读取宿主格式器。支持英语、德语、简体中文、繁体中文和日语，其他语言用英语，保留窗口或标签给出的地区。未提供地区或标为未知（ZZ）时才使用语言的默认地区。例如 fr-FR 和 pt-BR 都按日/月/年显示，使用 24 小时制。英语短日期在美国用月/日/年，加拿大用年-月-日，英国及其他地区用日/月/年。德语用日.月.年，瑞士用撇号分组、小数点分隔，其余德语地区用点分组、小数逗号分隔。中文和日语用年/月/日。简繁优先使用语言标签中的文字标记或地区，只有标签为 zh 时才根据窗口地区推断。

| 方法 | 示例 |
|---|---|
| `de_de.number(1234.5)`、`de_de.percent(0.25)` | 1.234,5、25 % |
| `de_de.currency(-1234.5, "EUR")` | -1.234,50 € |
| `en_us.compact(1200)`、`zh_hans.compact(12000)` | 1.2K、1.2万 |
| `de_de.bytes(1536)` | 1,5 KiB |
| `en_gb.date(d, style=Long)`、`en_gb.weekday(d)` | 10 January 2024、Wednesday |
| `zh_hant.time(t, seconds=true)` | 下午1:15:00 |
| `en_us.relative(-3, Minutes)`、`en_us.relative(-1, Days)` | 3 minutes ago、yesterday |
| `de_de.list(["A", "B", "C"])` | A, B und C |

`number` 和 `percent` 最多保留十位小数，显式 `precision` 固定为 0 到 10 位，正中远离零。非有限值返回空串，负零显示为零。货币支持 USD、GBP、EUR、JPY、CNY、TWD、HKD，其他使用传入的代码。日元默认零位小数，其他两位。字节用 1024 进位。相对时间由调用者传有符号的 Minutes、Hours 或 Days。

`date` 和 `range` 可选 Short、Medium、Long。公历年份限 1 到 9999，不换时区。键入日期时用 Short 的顺序和分隔符，`parse_date` 与 `parse_number` 失败返回 None。数字可省略分组符，写出时每组三位。接受全角数字和多种负号。数字或日期草稿在切换地区时保留原解析规则，回车或失焦后用新地区显示提交值。
