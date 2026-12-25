# 窗口语言和组件文案

在组件目录的 Labels 页切换英语、德语、简体中文和阿拉伯语。每个窗口保留自己的语言信号，切换语言会更新已挂载的文字，文件计数不变。这里的阿拉伯语示例只切换文字。点 Load French 可装入法语包，同时更新问候、文件计数、复制按钮和日期金额。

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

## 运行时装入语言包

在包内创建空文件 `locales/runtime`，导入 `@widgets` 和 `@signal`，再运行 `texts`。生成的 `LiveTexts` 与 `Texts` 的消息方法同名同参。只用静态译文的应用不需要标记文件，也不链接运行时解析器。

```moonbit
let language = sc.signal("en")
let texts = LiveTexts::new(sc, () => language.get())
let localized = ui.with_translations(texts.packs)
let json =
  #|{"greeting":"Bonjour, {name}", "Copy":"Copier",
  #| "files":{"one":"{count} fichier","many":"{count} de fichiers","other":"{count} fichiers"}}
match texts.packs.add_translations("fr", json) {
  Ok(_) => language.set("fr-FR")
  Err(reason) => println(reason)
}
localized.copy_button(sc, body, 1118UL, () => texts.files(count=3)) |> ignore
```

应用键和组件键（如 `Copy`、`Results`）可放在同一对象里。只需组件时用 `@widgets.Translations::new(sc, () => language.get())`。同一语言可分批添加，`null` 撤销该键的覆盖。依次查询当前语言包、父语言包和原有内置译文。JSON 错误、重复键、未知键、缺少复数分支或占位符不符会返回错误，整批不生效。复数分支按上表校验。

在绑定里调用 `texts.packs.date(day)` 和 `texts.packs.number(value, precision=2)` 显示短日期与数字。两者和 `with_translations` 共用语言信号。日期和组件字段沿用下文的地区格式，法语包默认取法国地区，`packs.number` 还支持法语的窄不换行空格分组与小数逗号。未覆盖的语言仍回退到英语格式，语言包不定义新的格式规则。

## 组件的默认文案

`ui.with_words` 返回共享原窗口状态的 Ui。回调接收 `WidgetText` 和英文原文。应用可在这里读语言信号，按需翻译默认文字和读屏标签。显式传给组件的文字优先。带参数的键表示整句话，例如 `Results(title, count)`，译文可以调整顺序和复数形式。

应用可选择导入 `"z23cc/nativebit/words"`，内置简体中文、繁体中文、日语、德语、阿拉伯语和希伯来语。支持 `zh-Hans`、`zh-Hant`、`ja`、`de`、`ar`、`he` 和带地区后缀的标签，忽略大小写，接受下划线。应用译表和预置词都把 zh、zh-CN、zh-SG、zh-MY 归为简体，zh-TW、zh-HK、zh-MO 归为繁体。有明确文字标记时以标记为准，例如 zh-Hant-CN 用繁体。应用有精确地区译表时先用该表。其余预置词使用组件提供的英语。阿拉伯语按整数区分零、单数、双数、少数、多数和其他。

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

价格筛选可用 `optional_number_input` 绑定 `Double?`。回车或离开时，空白提交 `None`，零提交 `Some(0.0)`，无效文本保留并报错。空白时按步进键从零起算。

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

## 精确整数和拖动步进

`ui.int64_input` 和 `ui.uint64_input` 用十进制文本读写 64 位整数，支持 `min`、`max` 和 `step`。例如 `9007199254740993L` 提交后仍保留每一位。读屏协议的范围用浮点数近似表示，字段文本保留精确值。

这两个字段以及 `number_input`、`optional_number_input` 都可传 `scrub=true` 显示拖动手柄。横向拖动两点走一步，按住 Shift 加速十倍，按住 Alt 则每二十点走一步。松手后显示应用接收的值。

## 按需导入的地区格式

需要其他语言时，在应用的 `moon.pkg` 中导入 `z23cc/nativebit/format` 和所需的子包，例如 `z23cc/nativebit/format/es`、`z23cc/nativebit/format/ru`。每个包提供同一种 `Locale`，直接传给 `ui.with_locale(() => @es.locale)`，或在窗口里用 `@format.from_window(window, packs=[@es.locale, @ru.locale])`。日历、日期范围、金额和编辑框共用它。

```moonbit
let f = @format.select("es-ES", [@es.locale, @ru.locale])
let day = @widgets.CalendarDate::new(2026, 12, 24).unwrap()
assert_eq(f.date(day, style=Long), "24 de diciembre de 2026")
assert_eq(f.currency(1234.5, "EUR"), "1234,50 €")
assert_eq(f.span(-1, Days), "ayer")
assert_eq(@format.span(@format.en_us, 2, Weeks), "in 2 weeks")
```

子包名为语言代码，默认地区分别为 es-ES、fr-FR、pt-BR、it-IT、nl-NL、ru-RU、ko-KR、ar-EG、he-IL、tr-TR、pl-PL、hi-IN。可直接用 `@es.locale`。`select` 忽略大小写并接受下划线。先取精确地区，再取同语言默认地区，未知语言或缺少对应包时整体回退为 en-US。内置五种语言仍按原规则。包内只保存下列地区与默认值不同的行：es-MX、es-US、es-AR、es-CO、fr-CA、fr-CH、fr-BE、pt-PT、it-CH、nl-BE、ar-SA、ar-AE。例如 es-MX 价格为 $1,234.50，es-XX 使用西班牙格式。

`month(1)` 返回独立月份名称，长日期使用句中的月份形式。`span` 接受有符号整数和 Seconds、Minutes、Hours、Days、Weeks、Months、Years。默认对 −1、0、1 使用语言提供的特殊词，传 `numeric=true` 改用数量表达。原来的 `RelativeUnit` 不变。除上述币种外另收录 MXN、ARS、COP、CAD、CHF、BRL、AED、SAR、INR。精度和舍入沿用上文，分组、数字字符、符号及位置由地区决定。短日期按当地顺序和分隔符显示，固定四位年和两位月日，保证输入可逆。百分比、列表连接词、时段位置来自地区数据，时分用冒号。compact 保留完整数值，字节单位采用 IEC 符号。旧的法语翻译包保留轻量数字规则，以免仅使用组件的应用引入格式包。

数据来自 [Unicode CLDR JSON 48.0.0](https://github.com/unicode-org/cldr-json/releases/tag/48.0.0)，许可见 `packages/nativebit/format/LICENSE-UNICODE`。用 `python3 -B scripts/generate_locale.py --check` 离线核对 `scripts/locale48.json` 和生成的包。更新时按脚本说明使用指定版本的四个 npm 数据包。

## 阅读方向

默认从左到右。系统语言、地区格式和文案表都不会自行改变布局。应用在创建窗口时用实际选中的译文语言绑定方向，切换语言时复用原来的控件和焦点。

```moonbit
driver.bind_direction(scope, () => @signal.WritingDirection::for_language(language.get()))
```

常用的阿拉伯语、希伯来语、波斯语和乌尔都语等从右开始。显式文字标记优先，`ar-Latn` 从左开始，`az-Arab` 从右开始。未知语言从左开始。也可直接指定 `Ltr` 或 `Rtl`。同一窗口或子树只绑定一次，后续通过信号切换。

为子树创建独立的子作用域，构建控件前调用 `driver.bind_direction(child, () => Ltr, root=box)`。子项沿布局树继承，弹层沿声明它的作用域继承。根节点本身的位置仍由父容器决定。代码、图表、播放器和时间轴可用此方式固定方向。照片、图标和文字字形不会翻转，应用按 `driver.direction(child)` 选择前进、返回等方向图标。

行和换行中的每一行从起侧排起，网格列、列内横向对齐、文字 Start 和 End、弹层的起止对齐和左右弹出侧随方向切换。纵轴、声明顺序、读屏顺序和绝对坐标保留。物理边距 `pad_l`、`margin_r` 等始终指同一侧。在布局绑定里用 `style.with_inline(driver.direction(child), pad_start=12, margin_end=8)` 指定逻辑边距。对自绘浮层，`dir.offset(distance, available_width)` 把距起侧的距离换成左侧偏移，可用宽度为容器宽减去浮层宽。

横向滚动从起侧算起。`Scroll::offset`、`set_offset`、`scroll_by` 的横向正值在从右到左时朝左，`at_edge` 仍按左、上、右、下返回，底层 Scene 保留物理坐标。方向改变或内容增减时，尽可能保留原来距起侧的距离。目录 Labels 页提供独立的方向开关。显式绑定的方向也是段落的基础方向。换行、截断及字体切换都保留它。未绑定时沿用各宿主的自然段向。


### 混排与自绘区域

例如 `Inbox 42 · שלום · مرحبا` 在两种段向下，英文、数字和从右书写的文字各自保持读序，只有片段相对位置和对齐随段向变动。绘制、光标、命中和选区共用同一个塑形结果，UTF-16 原文不加控制字符。单独调用塑形器时可向 `StyledText::new` 传 `direction=Rtl` 或 `direction=Ltr`。更换方向后不可复用旧方向的形状。

CoreText 和 DirectWrite 使用系统段落排版。Canvas 按文字、数字和中性字符分段，显式嵌入控制符和成对括号的特殊规则未完整实现。测试塑形器只近似拉丁文、阿拉伯文、希伯来文与数字的常见组合，不能替代宿主校验。绑定方向后，单行、多行和富文本编辑器的左右键按视觉字素移动，按词移动也沿视觉方向。Home 和 End 分别去行的起侧和末侧，Shift 保留原文中的选择起点。方向交界处的同一 UTF-16 位置可能对应两个光标，`Upstream` 贴前一字素末尾，`Downstream` 贴后一字素开头。点击按字形左右半边选位置，选区按实际文字片段绘制，复制和删除保持原文顺序。

代码编辑器、差异视图、终端和日志、时间轴、图表及缩放画布（含节点图）保留物理横坐标。自定义坐标区可在建立根节点后调用 `let content = driver.physical_scope(scope, root)`，用返回的作用域创建内部控件、滚动观察者和弹层。外层布局仍可镜像。

横向列表、标签页、树、菜单、轮播和表格的左右键按屏幕方向移动。横向滑块、分栏、抽屉和列宽拖动也随方向翻转。冻结列的 Left 指起侧，Right 指末侧。上下键和竖向滑块不变。

键帽、菜单热键和代码块保持从左到右。提示、链接和描述列表值中的 ⌘K、Ctrl+K、网址、常见路径、版本号和反引号标明的代码，在从右到左的段落里只对显示文字加方向隔离，读屏名称保留原文。应用自行绘制的图片不会自动翻转。返回、前进等有方向的图标需按当前方向选择，文字中的成对尖括号由排版器处理。

### 指定时区

桌面用 `platform/zone` 的 `load("America/New_York")`。浏览器把
`platform/web/zones.mjs` 的 `zoneImports` 展开到 host imports，再调
`platform/web_services/settings` 的 `zone(name)`。传 IANA 名，不能传文件路径。
`zone.at(Unix 秒)` 返回公历日期时间和相对 UTC 的秒数，再用应用的语言显示。
反向调用 `zone.resolve(日期时间)`，结果是 `Unique(秒)`、跳过的 `Gap`
或按先后排列的 `Fold(早, 晚)`，由应用决定如何处理。年份范围 1–9999。

macOS、Linux 读系统 zoneinfo，限制 1 MiB，解析 TZif 2–4 的 64 位区段和
POSIX 固定偏移、M 规则，不支持闰秒表或 J、年内日数规则。应用也可在任意平台
给 `format/zone.parse` 同一份字节来固定版本。Windows 动态加载系统 ICU，
浏览器用 Intl longOffset，两者反查时取钟面值及前后两天的偏移再逐一验证，
可能遗漏两天内连续切换产生的短暂偏移。系统数据库版本可能不同。名称不合法、
未知时区、平台或规则不支持、文件损坏、时间越界均为 `ZoneError`。

窗口时区名和系统短日期模式由 [设备时钟](system.md#设备时钟和绝对期限)
提供。用 `let clock = source.clock(scope)` 取得信号，传入
`@format.from_window(window, packs=[@es.locale], clock~)` 可让输入框跟随系统短日期。
也可用 `locale.with_short_date(pattern)`。支持数字年、月、日和相同的分隔符
（点、斜杠、连字符或空格）；单个 M 或 d 不补零，年份始终四位，避免两位年歧义。
月份名称、纪年等模式仍用地区默认值。短日期的显示和解析共用顺序和分隔符，
长日期和本地数字不受影响。

在响应式文本内用 `@format.relative_time(locale, clock, due_ms, now_ms=read_wall_clock)`。
系统调钟后立即重新计算，绝对差值按秒、分钟、小时或满 24 小时的天数截断；
需要随时间自然流逝刷新时，由应用在 `now_ms` 中读取相应频率的信号。
