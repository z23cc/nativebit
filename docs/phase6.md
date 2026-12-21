# NativeBit Phase 6 · 组件、工具与本地文件查看器

> 历史说明：文中的 Elm 示例对应旧版 SDK。当前项目请参阅[升级到 Signal](README.md#升级到-signal)和[控件接口](../widgets/pkg.generated.mbti)。

[Explorer](../examples/explorer_app/) 是第四个独立应用模板。它用一份 MoonBit 应用代码处理文件导航、跨文件搜索、排序和复制。桌面和浏览器都支持文件选择和拖放，桌面还可用启动参数指定文件。当前交付供本地开发使用，版本与发布条件见 [5.5 开发者预览准备](phase5-spec.md#55-开发者预览准备)。

[文档索引](README.md) · [运行 Explorer](#运行-explorer) · [文件限制](#62-文件合同) · [接入桌面工程](#接入其他桌面工程) · [验证记录](#本地构建记录)

## 运行 Explorer

在 SDK 根目录执行以下命令。新项目目录必须尚不存在。Windows 用户在 x64 Visual Studio 开发者终端中用 `python` 代替 `python3`。

```sh
python3 -B scripts/nativebit.py new "../Explorer" --template explorer
python3 -B scripts/nativebit.py doctor "../Explorer" --target web
python3 -B scripts/nativebit.py check "../Explorer"
python3 -B scripts/nativebit.py run "../Explorer" --open README.mbt.md --open LICENSE
python3 -B scripts/nativebit.py run "../Explorer" --target web
```

`check` 在四个后端运行 `app/` 测试，并在 native 上运行生成的 `desktop/` 测试。桌面窗口关闭后可继续运行 Web 命令，在浏览器打开终端打印的地址。按 Ctrl+C 停止服务。桌面 `run` 的 `--open` 路径相对调用命令时的目录解析，每个文件单独传一次。省略 `--open` 可查看 10 万行的 `session.log` 和另外两个示例文件。

| 操作 | macOS 与 Windows x64 | Web |
|---|---|---|
| 打开文件 | **Open files**、拖入、⌘O 或 Ctrl+O、启动时传 `--open` | 工具栏 **Open files** 或拖入，浏览器在本地读取 |
| 取消读取 | **Cancel import** 或 Esc | 读取期间点工具栏 **Cancel import**，分行期间也可按 Esc |
| 重新打开 | **Recent** 显示本窗口最近成功打开的四个文件，点击后重新读取 | 再次选择文件 |
| 恢复设置 | 正常关窗时保存主题、侧栏宽度和字号 | 同一来源的浏览器存储保存主题和侧栏宽度 |

- 用 **File** 查看当前文件。按左右键折叠或展开 Workspace，按上下键移动，按 Enter 选文件。宽度小于 800 pt 或高度小于 470 pt 时，底栏的 **Next file** 替代侧栏。
- 在 **Search files** 输入查询，完成组字后按 Enter。搜索期间可以继续操作原表格。点击 **Cancel search** 或按 Esc 取消，重新提交会替换查询。完成后 **Matches** 显示所有文件中区分大小写的匹配行。按行号、文件名或正文列标题排序，再按一次反向。选中项跟随原文件和原行号。
- 表格获得焦点后，方向键和翻页键移动选择，Home 和 End 定位首尾行。右键行内任意位置打开菜单。**Copy line** 复制完整行内容，不带换行符。只有宿主确认写入后才会显示 **Copied**。浏览器可拒绝剪贴板访问。
- F2、F3、F4 分别切换 File、Matches、Settings。侧栏宽度可调至 164–360 pt，正文字号范围为 12–18 pt。Web 的 `nativebit.explorer.preferences` 只存主题和侧栏宽度。存储不可用时仍可使用，恢复偏好前首帧可能短暂显示默认主题。

## 6.0 组件

| 接口 | 使用方式和边界 |
|---|---|
| [grid](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/grid.mbt) | 按行排列等宽列，末行保留空列位置。子内容裁剪到列宽 |
| [tree_view](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/tree_view.mbt) | 应用提供完整先序数组、深度、非零唯一键和展开状态，处理 `tree_update` 返回的意图。适用于小树，未虚拟化 |
| [data_grid_view](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/data_grid.mbt) | 表头与虚拟行共享列宽。稳定主键保存光标和单选项，应用负责排序与反查。按下后若该行已换键，松开不会选中另一项。支持整行右键回调 |
| [split_pane_view](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/split_pane.mbt) | 水平分栏。可拖动分隔条，也可用方向、翻页、Home 和 End 键调整 |
| [slider_view](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/slider.mbt) | 受控水平滑块。正步长时取范围内网格点，连续模式的方向键每次移动范围的 1% |
| [progress](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/progress.mbt) | 输入 0–1，越界时限幅。通过 NBAX v4 的 Status 提供名称和整数百分比 |
| [image](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/image.mbt) | 调用方管理 SurfaceRef、解码与上传。指定点尺寸，支持拉伸与左上角 1:1，加载和失败时保留占位。可提供替代文本或隐藏装饰图 |

[拖动](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/drag.mbt)按主指针序列匹配。Down 依据最近一次已接受帧的命中矩形，同时核对当前绑定是否仍可交互。离开原矩形后仍能移动。Esc、捕获失效或控件被禁用时结束拖动并回滚。Web 触摸手势仍可能被识别为滚动，触屏拖动待实机验证。

辅助技术复用现有协议。树使用 ListBox 和 ListOption，展开状态通过按钮名称表达。表格使用 List 与 Row，应用可在行名中标明选择。分隔条和滑块用可聚焦 Group 的名称报告值。树深度、专用滑块调整动作和表格单元格导航还需扩展协议。

## 6.1 工具和宿主消息

[保存后重启](dev-restart.md)以独立进程运行项目。编译失败后修正并保存即可再试。每次启动重建应用状态。用[打包命令](package-app.md)生成本机的 Release 应用或静态网站，目标目录必须是新的。

```sh
python3 -B scripts/nativebit.py dev "../Explorer" --target web
# 按 Ctrl+C 停止，再执行打包
python3 -B scripts/nativebit.py package "../Explorer" --target web --out-dir "../Explorer-site"
```

从 7.4 起，`dev` 与 `package` 和 `run` 共用入口检查。已验证的解压包可用 [`pin` 固定](phase7.md#74-开发命令与-sdk-快照)，随后在重启和打包时加 `--locked`。原独立脚本仍可用。

[WebDriver::post_message](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/web/driver.mbt) 接收异步回调。投递成功后由宿主唤醒。每一步先处理已显示内容收到的输入，再按顺序提交应用消息，最后渲染。即使文件在一次点击与下一帧之间读完，复制仍使用点击时的行。卸载会话时丢弃待处理消息。该接口用于 UI 线程投递，当前没有跨平台后台任务调度器。

## 6.2 文件合同

- 一批最多 8 个普通文件，原始字节总计最多 8 MiB，每个文件至多 120,000 行。只接受无 NUL 的有效 UTF-8，去掉开头的 BOM。行数按 LF 数加一计算，末尾换行保留空行。显示可截短长行，搜索和复制使用原文。
- [桌面入口](../templates/explorer/desktop/)按选择或传入的次序在后台读取文件。打开后核对文件类型和初始长度。读取时文件增长或截短均会拒绝该批。没有目录遍历、持续跟踪文件更新或写回功能。
- [Web 导入器](../templates/explorer/web/files.mjs.in)异步逐个读取文件，按文件数报告进度。选择新批次会中止旧批次，**Cancel import** 取消本批。读取、解码或校验失败保留旧文档。所有文件就绪后一次性换入，同时重建工作区视图。按住旧行或复制按钮时若文档被替换，随后松开不会作用到新文件。视图只挂载可见行和少量预读行，原文仍在内存。

## 6.3 可取消的分帧搜索

[Explorer](../examples/explorer_app/search.mbt) 把待查文本、扫描位置和分批命中的行号放在应用状态里。进度条按完成行数和当前行的位置计算。提交新查询、清空、切换文件、进入设置或开始导入都会撤销旧任务。只有扫描完成才替换表格、选择首条命中并回到顶部。按住旧表的 **Copy line** 时若结果已经切换，松开不会复制另一行。已发出的复制由命令 ID 匹配回执，结果显示在复制按钮旁。

每个搜索切片最多扫描 4,096 行、比较 131,072 次 UTF-16 码元，先达到的限制生效。KMP 匹配器跨帧保留前缀长度，可在代理对中间暂停。遇到换行或文件边界时清空匹配状态，每行至多返回一次。6.3 每帧执行一个切片。6.4 允许在同一帧内继续处理下一片。

### 接入自己的应用

给 [`Runtime::new`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/runtime.mbt)、桌面 `run` 或 `run_with_commands`、Web `driver.runtime_with_commands` 传入可选的 `frame_task`。生成的 Explorer 入口已传入 `frame_task=@app.frame_task`。已有项目若只迁移 `app/`，还需同步三个平台入口的这个参数。

1. 选择函数类型为 `(State) -> Msg?`。有工作返回一条推进消息，取消或完成返回 `None`。`needs_tick()` 也会查询它，因此函数应廉价且无副作用。
2. 在 `update` 中处理推进消息，为一次调用设置工作量上限。运行时先处理输入、待交付的命令回执与消息流，再根据此时的状态派发至多一条推进消息。单独处理输入、布局重试或同帧重提交都不会额外推进。
3. 遮挡暂停任务，恢复显示后继续。释放窗口后停止派发。没有其他待处理工作时，任务结束后宿主回到空闲。阻塞式文件读取和耗时计算仍需另行安排。

## 6.4 排序和导入也可取消

[排序](../examples/explorer_app/sort.mbt)期间可以滚动、选行、复制。点同一列反向，点另一列换排序条件。重复选中当前标签会继续排序。**Cancel sort** 或 Esc 保留原顺序。完成后表头和行序一起更新，定位到最后选择的原行。相同值按文件和原行号打破平局。新搜索、清空、切换文件、进入设置或开始导入都会终止排序。对旧表发起排序也会终止未完成的搜索。

[分行](../examples/explorer_app/import_files.mbt)按传入顺序处理文件。跨切片的 CRLF 和 UTF-16 代理对会保留到整行完成。等待读取时没有待处理文本就停止请求帧。浏览器读取期间用工具栏的 **Cancel import** 中止读取。选择文件后焦点回到画布。全部文本到达后，可用进度条旁的 **Cancel import** 或 Esc 放弃剩余的分行。旧文件一直可读，整批成功才切换。按住取消按钮时换入新批次，松开不会取消新批次。导入期间暂停发起搜索和排序。

[调度](../examples/explorer_app/tasks.mbt)仍在应用线程执行。每帧只派发一条推进消息，在切片之间读单调时钟，到达时间或片数上限就让出控制权。

| 任务 | 单片最多处理 | 每帧时间目标 | 每帧片数上限 |
|---|---|---:|---:|
| 搜索 | 4,096 行或 131,072 次码元比较 | 2 ms | 16 |
| 分行 | 4,096 个 LF 或 65,536 个 UTF-16 码元 | 2 ms | 16 |
| 归并排序 | 写入 4,096 个行号 | 3 ms | 128 |

每次至少处理一片。时间目标允许超出，尤其是长字符串比较、分配和最终合并。最多 128 行直接排序。查询前缀表构造及结果合并仍在应用线程同步执行。

迁移现有 Explorer 时保留 `frame_task=@app.frame_task`，并同步应用包、桌面和 Web 入口。已有解码文本的调用方可以用 `with_files(..., incremental=true)` 将总长至少 16,384 个 UTF-16 码元的输入交给帧任务处理，默认调用仍返回完整结果。`explorer_app(now_ms=...)` 接收返回毫秒数的单调时钟。未传时每条推进消息只执行一个切片。Web 入口使用新增的 [host.monotonic_ms](../platform/web/WEB_ABI.md)，Wasm 与宿主脚本须一起部署。

## 6.5 后台读取文件

桌面端用 `--open` 启动时，窗口先显示原表和导入进度。用户从首帧就能点 **Cancel import** 或按 Esc。一个后台线程顺序打开文件、检查字节上限和文本格式、解码 UTF-8。线程只持有自己的路径副本和结果缓冲区。UI 线程把就绪的 UTF-16 文本复制成 MoonBit 字符串，交给现有的分行任务。取消或关窗后不再接收结果。已经进入系统调用的读取可能稍后才返回，窗口关闭无需等待读取结束。

### 桌面消息源

现行模板使用 [`TaskSlot`](phase7.md#生命周期) 管理当前读取句柄。更换导入批次时先释放旧句柄，已进入应用队列的消息仍需检查批次编号。

在 macOS 和 Windows 上，`run` 和 `run_with_commands` 都接受可选的 [`WindowSource`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/window_source.mbt)。窗口每轮先处理输入，再用最新状态非阻塞地查询一次。回调只在 UI 线程执行。按取消时已经就绪的旧结果也会被丢弃。自定义导入器应给每批使用递增票号。

已有外部导入尚未结束时，请先停掉该来源再调用 `with_files`。这个辅助函数沿用状态中的票号，旧来源的迟到错误可能终止新的分行任务。生成的入口使用独立的导入流程。

- `Waiting` 表示暂无消息。默认情况下，宿主将本轮系统等待上限设为 16 ms，保留更短的已有期限。轮询本身不请求重绘。
- `Message(msg)` 交付一条消息并请求帧。只有待分行的文本进入队列后，`frame_task` 才继续推进导入。
- `Finished` 永久移除回调，解除等待上限。调用方用 `defer launch.dispose()` 覆盖提前关闭的路径。

### 浏览器与迁移

[Web 入口](../templates/explorer/web/app.mjs.in)为一批文件创建一个[模块 Worker](../templates/explorer/web/files-worker.mjs.in)，将文件对象交给它，在后台完成读取、校验和解码。按文件顺序传回字符串，UI 线程仍承担接收字符串、交给 Wasm 和分行的开销。只有 Worker 启动失败才退回 FileReader。开始处理后遇到错误会终止该批，保留原文档。取消、重选或卸载会终止对应的 Worker。

迁移时用新版 SDK 在新目录生成 Explorer，对照合并 `app/`、`desktop/`、两个桌面入口和 `web/`。将 `files-worker.mjs` 与 `app.mjs`、`files.mjs` 放在同一级目录。只使用 FileReader 的 6.4 项目仍可直接打包。文件限制、Web 宿主接口和协议版本沿用 6.4。

## 6.6 桌面文件选择与偏好

启动后可点 **Open files**，在 macOS 上按 ⌘O，或在 Windows 上按 Ctrl+O。也可以把文件拖入窗口。取消系统面板不改变当前导入。选中或拖入新的一批文件会停止接收上一批结果。文件数量、总字节数、编码和行数限制见[文件合同](#62-文件合同)。读取或分行中途按 Esc，原文档保持不变。

**Recent** 只列出本窗口成功导入的文件，最多四项。同批按选择顺序显示，重复路径只保留一次。点击条目会从磁盘重新读取该文件。列表只显示序号和文件名，同名文件用不同的内部标识区分。**Clear recent** 清空列表，不会删除文件或关闭当前文档。关闭窗口后 Explorer 不保留这些路径。系统选择器可能有自己的历史记录。

桌面端在正常关窗时保存修改过的主题、侧栏宽度和字号。macOS 使用 `~/Library/Application Support/NativeBit Explorer/preferences.bin`，Windows 使用 `%LOCALAPPDATA%\NativeBit Explorer\preferences.bin`。同一用户的 Explorer 模板实例默认共享这三项设置。关窗时只合并相对启动值有变化的字段。先后关闭的窗口如果修改同一项，以后关闭的窗口为准。可将 `NATIVEBIT_EXPLORER_PREFS_DIR` 指向已存在的独立目录。偏好缺失或格式错误时使用默认值。这个十字节记录不含文件路径、正文或查询词。

要隔离一次测试，可在 macOS 终端运行 `NATIVEBIT_EXPLORER_PREFS_DIR="" python3 -B scripts/nativebit.py run "../Explorer"`。变量显式为空时停用偏好读写，未设置时使用默认位置。[偏好存储](../templates/explorer/desktop/explorer_prefs.c.in)以临时文件替换整份记录。并发关窗的进程之间没有写锁，不能保证同时写入的修改都保留。

### 接入其他桌面工程

生成工程的桌面适配器在应用挂载时把系统选择器和拖放绑定到本窗口（[window.mbt.in](../templates/explorer/desktop/window.mbt.in) 的 `bind_window`）：选择器面板与拖入文件都经驱动的输入队列按到达顺序交给 `deliver`，只有该窗口接收拖放。宿主先将拖放或选择反馈交给窗口，再处理后续按键，确保紧接着按下的 Esc 能取消新任务。自己接入桌面工程时不要再照搬旧的 `@host.FileInbox` 加 `run_with_commands` 入口，应重新生成工程并对照合并 `app/`、`desktop/` 与两个桌面入口。

[生成工程的桌面适配器](../templates/explorer/desktop/session.mbt.in)为每次导入分配新票号，整批提交后才把文件加入最近列表。适配器在有工作时登记 `FrameWork::on_frame`，每帧轮询一次，空闲时不请求帧，系统选择器和拖放的结果经输入队列唤醒窗口。迁移时请重新生成工程，对照更新 `app/`、`desktop/` 和两个桌面入口，并重建宿主库。

[脚手架](../scripts/nativebit.py)将 Explorer 初始化逻辑填入共用的 Signal 桌面入口（[macOS](../templates/counter/macos/main.mbt.in) 和 [Windows](../templates/counter/windows/main.mbt.in)）：入口先执行 `@desktop.start()` 创建 `Launch`，并以 `defer launch.dispose()` 覆盖退出路径，再加载应用并交给 `run_signal`。生成后可查看项目的 `macos/main.mbt` 和 `windows/main.mbt`，窗口关闭时适配器保存偏好。窗口空闲时保留消息源以便下一次选择，只有不再需要任何消息时才返回 `Finished`。

## 本地构建记录

下表保留 6.6 的数据。复建现行模板请参见 [7.4 本地验证记录](phase7.md#74-本地验证记录)。

**6.6 验收基线** · [`5ae3f52` 的七项 CI](https://github.com/z23cc/nativebit/actions/runs/49122090445) 通过。四模板均在 Windows x64 上用 MSVC 链接。生成的 Explorer 桌面测试在 macOS 通过 24 项，在 Windows 通过 23 项，差异是一项 POSIX 文件类型测试。两个平台的 `FileInbox` 分别通过 5 项和 4 项测试。

macOS 实窗验证通过程序发送 ⌘O，确认系统面板允许多选并取消，随后用独立粘贴板将两个文件送入拖放入口。另测了拖入后紧接着按 Esc、正常关闭后恢复偏好和清空 Recent。手工从 Finder 拖入、在面板确认选取和 Windows 交互桌面仍需人工验证。复测步骤见 [Windows 手册](windows-acceptance.md#explorer-桌面交互)。

2026-12-13，MoonBit `0.1.20261207`，macOS arm64。用 `package_app.py` 生成四套 Release 产物。Web 按实际部署文件求和，gzip 逐文件使用级别 9。前三个站点各 9 个文件，Explorer 另有 `files.mjs` 和 `files-worker.mjs`。原生列为应用包内的可执行文件大小。此工具链生成的 Explorer 最低系统版本是 macOS 27.0。

| 模板 | macOS 可执行文件 | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,440,408 B | 485,061 B | 174,738 B |
| Gallery | 1,559,032 B | 526,419 B | 191,901 B |
| Logviewer | 1,501,016 B | 511,256 B | 184,884 B |
| Explorer | 1,664,184 B | 582,530 B | 211,969 B |

macOS 的 Explorer 应用包分别用示例和两份本地文件启动。首帧接受时分别有 206、209 个存活节点，关闭时在途提交均为零。

6.4 在生成项目的应用更新函数外加计时，使用 60 Hz Metal 真窗。下列时间从第一次推进到最后一次更新返回，包含帧间等待，不含文件读取、解码和最后一帧呈现。

- 8 个文件各 120,000 行，每行均为 `needle`。搜索该词命中 960,000 行。6.3 的三轮中位数为 3,959 ms、235 次更新。6.4 的三轮中位数为 234 ms、15 次更新。两个版本在同机分批测量。
- 同样的行数，以全局行号 `i` 从零开始生成正文 `1000000 + (i * 1999) % 960000`。搜索 `1` 后按 Text 升序排序。三轮分别用时 967、1,653、1,170 ms，单次排序更新最长 5.13 ms。6.4 两组共六次测量，每 150 ms 取样，最多观察到 276 个存活节点。末尾四条记录的接受帧数保持不变，退出时在途提交均为零。

[浏览器回放](../bench/web/verify_explorer.mjs)在 Chromium 和 WebKit 中途取消示例搜索，重搜验证 16,666 条结果，取消并重试十万行排序和两份各十二万行文件的导入，并在 DPR 2 下完成 1060×720 → 390×600 → 1060×720、文件选择、拖放、排序、设置、复制及同帧替换。剪贴板使用可延迟确认的替身。两款浏览器都观测到了 Worker 创建和关闭。测试对选中的大文件记录了主页面的读取调用次数，均为零。第二个文件包含无效 UTF-8 时，旧表和选择仍然保留。另测了 Worker 缺失和构造报错时的回退。Windows CI 在链接 Explorer 后，额外运行生成工程的桌面读取测试。Windows 交互桌面、Safari、读屏器和系统输入法仍按[设备手册](device-evidence.md)分别验收。

### 后台导入测量

在外部生成的 macOS Release 工程里给后台线程注入延迟，生产模板不含延迟。以首帧后的 400 ms 为预热期，每 100 ms 采样，统计到宿主计时 1,700 ms 之前。无文件对照组和延迟读取组分别得到 11 和 12 个样本，两组在各自采样区间内均没有新增提交。

- 延迟 1,800 ms 读取，首帧在宿主开始计时后 89 ms 被接受。另一轮延迟 3,000 ms，在 750 ms 请求关窗，进程从启动到退出共 875 ms。
- 另两轮分别注入取消消息和第二个文件解码失败，均保留原来的三个文档。8 个文件各 120,000 行的用例一次提交了 960,000 行，采样时最多 226 个存活节点。
- 单行文件为重复的 `漢字🙂`，共 8,388,600 字节。五轮从桌面消息源取出已解码字符串的中位耗时为 0.44 ms，包含复制为 MoonBit 字符串。该数值不含后台 I/O、解码、分行和绘制，不能用作端到端加载时间。
