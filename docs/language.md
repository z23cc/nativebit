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
