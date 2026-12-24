# NativeBit Phase 5 实施规范

> 历史说明：文中的 Elm 示例对应旧版 SDK。当前项目请参阅[升级到 Signal](README.md#升级到-signal)和[控件接口](../packages/nativebit/widgets/pkg.generated.mbti)。

**实施稿 R4 · 2026-12-13 · 初始基线 `bb7c656`**。目标是让外部开发者用同一份 MoonBit 应用逻辑构建、运行并验证自己的窗口。版本号 `0.2.0` 是开发者预览目标。本文中未在实测记录列出的 API、命令和阈值均为拟议合同。发布、签名、上传和修改默认分支另行执行。

当前[源码 SDK 候选版](preview.md)为 `0.2.0-rc.1`。[5.5 开发者预览准备](#55-开发者预览准备)列出了升级步骤和待验项目。[Phase 6](phase6.md) 记录第四个模板。[Phase 7.4](phase7.md#74-开发命令与-sdk-快照) 说明现行 CLI、快照标识与复建流程。[5.2 外部日志查看器](#52-外部日志查看器验收)已在 macOS 和 Web 运行。[5.3 性能与资源](#53-资源与性能验收)分别记录应用、工作台和引擎的测量口径。macOS 工作台 W7 已测 60 Hz 和 120 Hz，Windows 交互桌面仍待验。[5.4 移动端](#54-移动端准入决定)保留探针，等待实体设备证据。

## 1. 范围和交付顺序

[Phase 4](phase4-spec.md#验证记录) 的工作台已验证多种宿主。Phase 5 以没有工作台依赖的外部模块为验收对象。Phase 4 的[人工验收](phase4-spec.md#63-下一轮验证顺序)继续并行，证据按平台独立记录。Linux 原生宿主留给后续阶段。

| 编号 | 进入条件 | 交付和退出条件 |
|---|---|---|
| 5.0A 外部消费 | 架构评审完成，阻塞问题已决策 | 干净外部目录、独立模块名、共享 counter、四后端可测。实测本地依赖解析与 macOS 原生链接，失败退出可诊断 |
| 5.0B 单窗 SDK | A 的本地路径通过 | macOS 单窗、构建与启动一条命令。正常关闭、初帧、点击、缩放、空闲、重试和释放有证据 |
| 5.0C 平台适配 | B 的入口冻结 | Windows x64 与 Web 分别复用 counter。Windows MSVC 链接、WARP 和桌面交互分列。Web 真正加载生成的模块并点按。三端不复制业务逻辑 |
| 5.0D 分发 | A–C 有可复现命令 | 模板、资源、构建清单、打包与离线复建。注册表安装和热重启按 §3 独立晋级 |
| 5.1 组件与 Gallery | A 后可开发，B/C 分端验证 | §5 的首批受控组件、示例、主题、键盘和无障碍验收 |
| 5.2 应用 | B 与第一批组件通过 | §6 的只读日志查看器从外部项目运行，完成检索、查看、复制和大列表任务 |
| 5.3 性能 | A 起记录基线，5.2 固定工作负载后优化 | 同环境比较，守住现有体积、正确性和空闲预算。未达触发条件可保留原实现 |
| 5.4 移动端 | 独立于桌面，分别满足 §8 | 准入、单窗渲染、编辑和辅助技术逐级验证，缺真实设备的项保持开放 |
| 5.5 预览准备 | 5.2–5.4 有可复查的记录 | 离线复建、体积余量、四模板链接、交互桌面和真实浏览器验收 |

**预览范围**包含 5.0A–D 的源码接入、5.1 首批组件、5.2 与 5.3。三端分别标记可用范围。注册表、自动热重启、移动生产宿主和扩展组件单列，不计入已验证能力。预览和生产发布分开决策。

## 2. 分层和 API

应用逻辑依赖 `element`，按需使用 `base`。引擎只依赖根包与标准库。各平台入口依赖应用逻辑与选中的宿主，宿主不反向依赖应用。根包已有颜色和几何用户，禁止让根包再依赖 `element`。共享层保持纯 MoonBit、无原生桩、无平台分支，保留场景中不存用户闭包、泛型消息或反向对象引用。

| 决策 | 采用 | 取舍 |
|---|---|---|
| 应用模型 | 复用 [`App[State, Msg]`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/element.mbt) 的 `update`、`view`、`on_host`，初值由调用者提供 | 继续使用纯函数和显式状态，无额外订阅图或第二套 Runtime |
| 平台选择 | 不同可执行叶子包把目标平台导入为同一别名 `@host` | `native` 无法区分 macOS 与 Windows，独立包隔离链接选项。避免引入每帧动态分发 |
| 帧边界 | 复用 [`step_window`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/host_command.mbt)、[`Runtime`](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/runtime.mbt) 和现有端口 | 保留整帧 NBFP v1、可选 NBEX v1、NBAX 和版本握手。多窗口工作台继续使用专有调度 |
| 文本与图形 | 平台字体和图集留在宿主，布局用逻辑单位，编辑偏移用 UTF-16 | 逻辑测试可用确定性桩，真机字形、候选窗和屏幕显示各有单独测试 |

### 2.1 入口与职责

[macOS](../templates/counter/macos/main.mbt.in) 和 [Windows](../templates/counter/windows/main.mbt.in) 使用相同的单窗调用。[Web](../templates/counter/web/main.mbt.in) 通过 Wasm 导出连接同一份应用。各平台的已验证范围见 §11。

```text
app/        counter_app() -> App[Int32, Msg]
macos/      @host.run(@app.counter_app(), 0, title="NativeBit Counter", width=480, height=320)
windows/    同一调用，使用 Windows 宿主
web/        绑定同一 counter_app 与初值，由浏览器驱动初始化、输入和帧回调
```

- 桌面提供静态泛型单窗 `run`，参数为应用、初值、标题和初始内容区逻辑宽高。非法尺寸在创建窗口前失败。默认标准标题栏。返回正常退出或可诊断的错误，入口决定进程退出码。库不吞掉帧编码和宿主异常。
- 首版只处理一个普通窗口和系统关闭。初值与 `App` 分离，避免为了启动再设计一套 builder。应用不创建 GPU 设备、不写 FFI、不依赖 `apps/workbench_app`。布局优先使用已有 Flex 约束。确有响应式断点需求时，在纯包显式传递视口变更，禁止偷读平台状态。
- 多窗、文件面板、托盘、外部表面、菜单、检查器保留现有低层入口。主修饰键、双击间隔、渲染和外壳能力从宿主注入。仅公布 SDK 真正接通的能力。

**可选命令接口的边界**。5.0B 保留最小的 `run`。5.2 增加独立的 `run_with_commands`，共用同一个单窗驱动。纯应用按操作顺序积累带单调编号的命令，投影只读出队列，不保存 Runtime 或系统句柄。驱动在输入批次后按序消费，结果以消息回送，应用收到确认再删除。重试绘制不能重放已消费命令。同一批内两次复制不得合并。

- 复制把原文交给剪贴板端口并显式回送成功、拒绝或不可用。滚动命令携带列表键与目标偏移，等待目标布局可用后请求滚动，目标消失时报告失败。
- 追加数据由驱动持有 `StreamGate`，切换查询和关闭时取消旧代。观测端只读取帧统计与资源计数，不在绘制中回调更新应用。无头驱动使用同样的顺序、确认和取消语义。5.2 在独立生成的应用上验收这条路径。

**6.6 可选参数**。桌面 `run` 和 `run_with_commands` 都可接收 [`frame_task`](phase6.md#接入自己的应用) 与 [`source`](phase6.md#桌面消息源)。使用文件面板与拖放时，将同一个 `FileInbox` 传给 `run_with_commands` 的 `files` 参数并在消息源中消费结果。完整签名见 [macOS](../packages/nativebit/platform/macos/pkg.generated.mbti) 和 [Windows](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/windows/pkg.generated.mbti)。Web 使用[浏览器自己的文件入口](../platform/web/WEB_ABI.md#5-explorer-template)。

### 2.2 初始化、单帧与退出

1. 主线程校验参数及六项协议版本（NBFP、NBEX、事件环、调度账本、NBAX、wire ABI）。零值和任一项不符均在创建上下文前报错。依次创建应用上下文、窗口、与该窗口同域的文本和图标端口、剪贴板、IME/光标适配器与 AX 桥。取得资源后立即安排反向清理。读取窗口像素尺寸和比例，创建 Runtime 并配置能力。初次可见帧不能依赖输入。预期值来自引擎的 frame_version、sidecar_version、元素层 nbax_version 与新增的事件环、调度账本、wire ABI 对应版本常量。
2. 宿主按顺序交付 `DispatchBatch`。按窗口 ID 过滤事件、AX 动作，保留系统命令次序。事件处理和绘制分开。通过 `step_window(render_due=false)` 或相同的 Runtime 入口立即处理输入并同步 IME 模型和光标，退出派发栈后确认非零 `max_ack_serial`。确认不依赖帧是否已提交，已消费的事件不得在重试中重放。
3. 前后两次读取 `metrics_gen`，同代才能使用尺寸和缩放。像素只除一次比例。零尺寸、遮挡或无效快照暂停绘制，恢复时刷新视口。初帧、重绘、AX 捕获或动画需要时触发绘制。视图、编码和提交不能重入。macOS Live Resize 使用宿主允许的受控非阻塞取批能力，禁止回调中再次安装 resize hook。回调最多驱动一帧，处理完嵌套批次即可记账，关闭仅置位。不得阻塞等待或拆窗，保存第一个错误并在外层轮询返回后抛出。拖动未结束时须已有新尺寸的 Accepted 帧与呈现记录，另测拖动中关闭。
4. 空闲无动画时撤销帧需求，结合 `WindowAxSync::next_wait_ms` 等待事件。显示时钟提供节奏，超时唤醒兜底。不得因帧未接受而连续零等待轮询。系统查询使用已发布的镜像，IME 文本与几何按各自提交边界同步。
5. 单窗宿主独立识别本窗 `CloseRequested`，即使应用 `on_host` 返回 `None` 也能退出。每批进入 step 前检查本窗关闭信号。单窗和多窗都通过 `on_close` 决定是否接受 `AppQuitRequested`。拒绝或退回令牌时调用 `cancel_quit`，接受时 macOS 调用 `accept_quit`，Windows 调用 `confirm_quit`。完成本批屏障后依次停止帧请求、`Runtime::dispose` 释放形状和图标、销毁窗口（原生侧撤销 IME/AX）、销毁上下文、返回。正常、异常、半初始化路径均须覆盖。
6. macOS 可挂起退出 Apple 事件，等应用决定后再回复。Windows 必须立即回答 `WM_QUERYENDSESSION`。单窗和多窗入口在每次轮询前读取 `shutdown_reason`，仅在内容变化时同步给宿主。未提供或返回空串时，Windows 直接收到 TRUE，应用不会收到退出询问。有未保存的工作时可返回“还有 3 个文件未保存”，宿主答复 FALSE，多个窗口共用一个退出请求。系统可能显示阻止关机的应用和原因，用户可强制继续或取消。拒绝后保留原因，保存后应返回空串。接受退出时宿主撤销阻止原因，已取消的关机不会自动重启。强制结束、无可见窗口等情况下无法保证有机会保存。

### 2.3 提交和失败行为

5.0B 的最小入口为 `pub fn[S, M] run(app : App[S, M], init : S, title~ : String, width~ : Int32, height~ : Int32) -> Unit raise`。宿主原有错误直接透传，元素层定义共用的尺寸错误、协议字段错误（期望值与实值）、渲染中止及连续失败（最后结果与次数）。可见且未遮挡时，按每轮最终的提交结果计数。Accepted 清零，无提交不计数，连续 120 次未接受则退出并报告。遇到 UnsupportedFeature 且剩余能力为空时立即报告渲染中止。用可注入的提交回调验证恒定 Retry、耗尽能力、恢复和遮挡。重试按显示节奏。初帧、跟踪回调和主循环共享截止时间，同代失败不能提前再次提交，新尺寸可立即尝试。macOS 显示序号为零时按帧周期兜底，非零序号停滞时额外容忍一个周期再重试。Windows 缺时钟时至少间隔一个帧周期。

AX 同步请求捕获而常规 step 无绘制需求时，显式协调一次 `frame_with_host_ext`。禁止在同一轮重复消费输入或把未接受的几何当作已提交内容。

| 结果 | 处理 |
|---|---|
| 无提交 | 维持已接受快照，复查帧需求。区分静止、不可见和字体版本未稳定 |
| `Accepted` | 发布该帧几何、命中、动作绑定和可用的 AX 快照。AX 失败沿用宿主退避，不能把一次重试当成新点击 |
| `Retry` | 保持绘制脏位，延至下一次调度，不得发布候选几何 |
| `NeedFull` | 重读同代指标后调用 `apply_need_full_metrics`，仅更新本窗。不得清其他资源域 |
| `NeedReshape` | 引擎已使旧 shape 失效，下一帧重新整形，禁止二次释放 |
| `NeedIconRefresh`、`UnsupportedFeature` | 沿用 `frame_with_host_ext` 已有有界刷新和降级。剩余不支持的能力须显式报告，不允许黑屏静默成功 |
| 宿主或编码异常 | 按已取得的资源执行清理并传出错误，CLI 保留非零退出码和失败阶段 |

## 3. 构建、依赖与分发

### 3.1 构建实验与约束

在 macOS、`moon 0.1.20261207` 下，用 `bb7c656` 的 `moon package` 压缩包解压到含中文和空格的独立路径。另一个模块 `outside/counter` 在 `moon.mod` 中声明 `"z23cc/nativebit@0.1.0"`，能导入旧版 `element` 包。用解包后的脚本重新编译原生库，外部项目的 Debug 与 Release 运行均得到 `@macos.host_arc_enabled() == true`。这只证明工具链和静态链接，未调用注册表或创建窗口。

| 反例 | 实施约束 |
|---|---|
| 从子目录调用 `moon run` 找不到工作区根下的相对静态库。在已有构建缓存时移走库，旧程序仍可启动 | 构建 cwd 固定，每次使用全新目录。只运行本次成功构建返回的目标产物 |
| `moon work init` 会写绝对路径并可能向上查找项目 | 新建模板不带工作区，工具只在私有临时目录操作工作区 |
| 评审实验中 workspace 覆盖错误依赖版本只告警，`moon package` 不编译未展开模板 | 核对依赖版本，CI 在独立目录展开模板并执行实际测试。单看退出码和包文件清单不足以验收 |

### 3.2 交付合同

**目录约定**。S 为 SDK 源码或解包后的只读目录。P 为外部项目，包含独立 `moon.mod`、纯 `app/` 和平台入口。W 是每次在 P 的 `_build/` 下创建的唯一临时目录。应用进程结束后只清理本次创建的 W。入口模板的模块与包清单使用非生效后缀，避免改变 SDK 的包发现。Gallery、日志查看器和 Explorer 的应用源码均为 SDK 内参与编译的纯包，生成项目时按原样复制到 `app/`。5.0B 起由项目根下的 `nativebit.json` 标识启动格式 1。旧探针模板与新模板的 SDK 版本相同，不能据此判断入口支持开窗。缺少格式标记时 `run` 在构建前提示新建项目并迁移 `app/`，保留新入口。

1. `python3 scripts/nativebit.py new <目标目录>` 仅创建不存在的目标。默认模板为 `counter`。`--template` 还可选 `gallery`（组件示例）、`logviewer`（生成日志）或 [`explorer`](phase6.md#运行-explorer)（本地文件）。保留已有项目和符号链接，失败不回收其他目录。模板不含开发机路径、签名材料、构建产物或 `moon.work`。模板的导入版本与 S 的模块名和版本必须一致。
2. 工具在 W 先写入 `members = []` 的 `moon.work`，再从 W 执行 `moon work use "$P" "$S"`。路径按参数数组传递。禁止在 S 或 P 根生成、更新工作区。检查传入 `--no-mbti`，避免覆盖项目已有的接口文件。禁止对消费者整个工作区运行无路径的 `moon info` 或 `moon fmt`。
3. 5.0A 的 `python3 scripts/nativebit.py check <项目目录>` 从 W 显式选包运行 `moon check --frozen --no-mbti --deny-warn --target all "$P/app"` 和 `moon test --frozen --target all "$P/app"`，至少验证一次真实动作分发。三系统 CI 物化模板并检查纯度，拒绝零测试、工作台和平台包依赖。
4. macOS 从 A 起复用 [ARC 构建脚本](../scripts/build_macos_host.sh) 的源码清单，输出到 W 下的 `_build/macos/`。Windows 从 C 起仅复用 [MSVC 库构建](../scripts/build_windows_host.py)，不启动工作台。叶子包独占 `cc-link-flags`。首次接入始终重建，后续评估缓存前须覆盖编译器、架构、SDK、参数、源码和头文件。
5. 从 W 执行 `moon build --frozen --deny-warn --output-json --target native "$P/macos"`。Windows 用 x64 MSVC 编译，指定 `"$P/windows"`。Web 用 `--target wasm-gc --release --strip "$P/web"`。仅在退出成功后取唯一匹配包名和后端的 artifact，确认路径在 W 内且文件存在。原生应用在 P 启动并传播进程退出码。缺库、错误版本、错误产物、构建失败均在启动前失败，报出具体阶段。
6. `python3 scripts/nativebit.py probe <项目目录>` 仅适用于 Counter，检查六项版本握手及 macOS 的 ARC 配置，B 的 `python3 scripts/nativebit.py run <项目目录>` 选择本机宿主并打开窗口。C 扩展 Windows 和显式 Web。未知系统须明确拒绝，不能把类型检查标为原生运行成功。

- Web 复用 [Web ABI](../platform/web/WEB_ABI.md) 的传输、文字、输入和 AX 约定，抽离与应用无关的队列与帧驱动。保留工作台专属调试计数器在示例内。使用独立发布目录，仅复制实际用到的 Wasm、JS、HTML 与静态资源，回环地址服务。宿主、输入和 ARIA 镜像提供幂等的 `dispose()`，取消 rAF、Observer、DPR 和字体监听，释放镜像和调试挂载。脚本在同页挂载、发起异步粘贴、失焦、销毁两次并重建，再完成旧请求，验证新会话无旧输入且点按只触发一次。
- 5.0D 构建清单记录 SDK 版本、目标、资源相对路径和摘要，纳入许可证。逐一核对模板依赖、解包的 moon.mod 和清单版本。以打包内容在第二个干净目录断网复建。模板不得包含开发机绝对路径、签名材料或构建产物。实际可行前不对用户承诺 `moon add` 后直接 `moon run`。不自动运行下载脚本或执行发布。
- [开发重启工具](dev-restart.md)等待编辑稳定后停止原进程，重新构建并启动。每次启动都创建新会话。Phase 5 设想的跨进程 `PersistSlice` 传递尚未实现。Explorer 通过[应用偏好](phase6.md#66-桌面文件选择与偏好)独立保存显示设置。

### 3.3 外部消费验收

在 SDK 根目录下运行下列命令。目录名与模块名独立，四个模板的初始模块名分别为 `outside/counter`、`outside/gallery`、`outside/logviewer`、`outside/explorer`。脚手架使用 SDK 当前的精确版本，示例只依赖本地 SDK 和已安装的工具链。

```bash
python3 scripts/nativebit.py new "../Counter 示例"
python3 scripts/nativebit.py check "../Counter 示例"
# macOS 或 Windows x64，Windows 开发者终端中用 python 替换 python3
python3 scripts/nativebit.py probe "../Counter 示例"
python3 scripts/nativebit.py run "../Counter 示例"
# Windows x64 独立验证离屏首帧、合成点击与第二帧
python scripts/nativebit.py probe "../Counter 示例" --warp
# Web 在浏览器打开打印的地址，在终端按 Ctrl+C 退出
python3 scripts/nativebit.py run "../Counter 示例" --target web
```

`check` 的成功条件包括 wasm、wasm-gc、js、native 各有至少一个实际通过的应用测试。Explorer 还会运行 `desktop/` 的原生测试。`--open` 只用于 Explorer 的桌面 `run`，每个路径传一次，最多八次。测试 Web 入口需另跑[浏览器回放](../bench/web/README.md#explorer-replay)。

5.0B 模板中没有 Windows 与 Web 入口，升级时新建项目并迁移 `app/`。外部项目的叶子包与宿主包同名，须显式给宿主指定别名 `@host`，避免与 MoonBit 的黑盒测试隐式导入冲突。

| 情形 | 必须看到 | 失败判定 |
|---|---|---|
| 外部项目 | 不依赖仓库内部包名以外的相对源码路径，独立解析 SDK，编辑 counter 后输出变化 | 复制 `engine/`、偷用工作台或依赖已有 `_build` |
| 失败与恢复 | 目标已存在时原文件不变。缺编译器、静态库、协议不合或应用编译失败时非零退出 | 误报成功、继续启动旧应用、写入 SDK 安装目录 |
| 单窗运行 | 首帧 Accepted，点按一次状态加一，缩放后命中仍正确。静止 10 秒无新增提交，关闭按钮和 Cmd+Q 分别触发入口返回标记 | 空转、无输入时黑屏、一次动作多次变更、退出后进程存活 |
| 可移植性 | 从不同 cwd 和有空格的路径构建，macOS 检查 ARC，Windows 检查 x64 MSVC，Web 检查入口实际加载 | 只有开发机路径可用、换目录后找不到资源、Web 只编译未运行 |

## 4. 平台验证与兼容

- **macOS** 从单窗原型与 [多窗工作台](../apps/workbench/main.mbt) 提炼单窗必需职责。保持 ARC、CoreText、Metal、IME、AX 与系统菜单行为。脚本验证不能代替 WindowServer 的真实关闭和输入。
- **Windows** 按 [Windows 工作台](../apps/workbench_win/main.mbt) 的端口合同接入，先验证 MSVC、WARP 和现有 14 条回放，再执行[实体机流程](windows-acceptance.md)。混合 DPI、跨窗拼音、Narrator 与单屏 DXGI 独立报告。
- **Web** 校验模块协议版本、启动、单击、缩放、组合期间滚动、字体版本、失焦异步粘贴和销毁重建。复跑 Chrome 和双引擎回退。正式 Safari、中文系统输入与读屏仍须人工验收。
- 禁止为了 SDK 把工作台的特殊行为写入核心。旧工作台作为对照保留。任何 `.mbti` 变化要逐项列明，破坏性变更先给出迁移路径。

## 5. 受控组件与 Gallery

把可复用交互放在现有 `base` 与 `element`，默认样式读取 [Theme](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/theme.mbt)。已有输入、焦点、快捷键、菜单、列表和检查器优先复用。应用持有受控值，组件只发消息。样式、业务值、交互状态分离。禁用态应统一阻止指针、键盘和辅助动作。

[NBAX v1](../packages/nativebit/host/ax_packet.mbt) 支持 Group、Button、TextField、TextArea、StaticText、List、Row、Menu、MenuItem、Dialog。None 仅供应用内部推断角色。v2 增加复选、单选和开关，v3 增加标签页与下拉选择，v4 增加模态对话框、提示关联与状态播报。各批控件在完成协议评审、跨端编解码、旧宿主兼容与真实辅助动作验证后才能计入发布范围。

| 批次 | 范围 | 退出依据 |
|---|---|---|
| 5.1A | 行、列、间距与分隔，按钮与已有文本输入、焦点、菜单和列表 | 明暗主题、指针、Tab、Space/Enter、禁用、焦点环和 AX 角色状态均有脚本。验证可表达性后才承诺原生角色 |
| 5.1B | 协议准入后接入复选框、单选组、开关、Select 和 Tabs。复用已有弹层构建 Dialog、Tooltip 与 Toast | Esc、焦点恢复、外部点击、长列表可见项上限、缩放和中文 IME 场景 |
| 后续扩展 | Grid、SplitPane、Slider、TreeView、DataGrid、富文本、图像与代码编辑能力 | 由实际应用给出布局、键盘、文本或资源需求再启动独立设计 |

键盘规则按角色分派。Tab 跳过禁用项。按钮的 Space 由已有的焦点激活路径处理，Enter 在快捷键层指向当前按钮，消费后禁止再触发 Dialog 的默认操作。复选框、单选和开关只用 Space 激活，单选组另支持方向键。输入法组字期间 Enter 先交给输入法。测试分别计数指针、键盘、辅助动作与禁用时的消息。

5.1B 按批次协商 NBAX 版本，分别通过 v2、v3 引入 checked、selected、expanded 状态，不向仅支持 v1 的解码器写入保留位。v1 继续支持原角色集，新语义缺失时显式拒绝启动相关示例。同步变更三端编解码和 [ABI 校验](../scripts/check_wire_abi_parity.py) 的角色上限、标志掩码及版本。验证 macOS 原生角色和值、Windows UIA Toggle 和 SelectionItem、Web ARIA 状态和反向动作。旧版宿主、新旧包交叉、未知位拒绝和空树更新均须有测试。

Gallery 保持纯应用包，桌面与 Web 用 5.0 的标准入口。每个组件展示默认、禁用、键盘操作与深浅主题，至少一条可回放操作和一条语义断言。发布前逐一验证 NBAX 与宿主角色映射，不能以外观近似冒充完整语义。

### 5.1B1 可勾选角色的协议准入

首批支持勾选状态和独立的键盘聚焦能力。复用 32 字节头部、72 字节节点、原有的文本池与动作队列。应用通过 `.ax(role=CheckBox(checked), label="…")` 等形式提供受控状态。宿主从最近一次成功提交的快照读值，反向操作走已有的 `Press`。单选消息指定要选中的项目，重复选择同一项保持选中。拒绝的候选帧不能改变已发布状态。

| 线值 | MoonBit 角色 | macOS | Windows UIA | Web |
|---|---|---|---|---|
| 11 | `CheckBox(Bool)` | AXCheckBox | CheckBox + Toggle | checkbox |
| 12 | `RadioGroup` | AXRadioGroup | Group + Selection | radiogroup |
| 13 | `RadioButton(Bool)` | AXRadioButton | RadioButton + SelectionItem | radio |
| 14 | `Switch(Bool)` | AXButton + AXSwitch | Button + Toggle | switch |

- **桌面**保留六项 v1 握手，旧客户端仍可连接新宿主。新宿主通过 shell 能力位 `1 << 11` 声明支持 v2。显式调用 `@host.run(..., nbax_v2=true)` 时，创建上下文后、开窗前检查该位，缺失时抛出 `ProtocolMismatch("NBAX", 2, 1)`。未启用的单窗应用在首次接受带 v2 角色的视图时报告错误，无需等待读屏器查询。
- **Web** 在 `WebDriver::new(nbax_v2=true)` 上启用，入口通过 `driver.protocol_version(index)` 声明要求。只有索引 4 变成 2。JS 在启动前检查版本，Wasm 在创建 Runtime 前复核能力位。错配的驱动不得提交无障碍树。详见 [Web ABI](../platform/web/WEB_ABI.md#4-nbax-versions-and-aria-mirror)。
- **编码**保留 v1 角色 1–10 和标志掩码 `0x3f`。v2 允许角色 1–14 和掩码 `0x27f`。`CHECKED`（`0x40`）只对 11、13、14 合法，未置位表示未勾选。`FOCUSABLE`（`0x200`）只对启用的 11–14 合法。它独立于 `PRESS`，Windows UIA 据此报告键盘聚焦能力并校验 `SetFocus`。第 7、8 位保留。未知版本、越界角色和未分配位均拒绝。空树仍检查版本。自定义宿主需要先协商再选择编码器，直接把 v2 角色交给底层 `encode_nbax_v1` 会中止程序。
- **版本隔离**。v2 解码器继续拒绝 v3 新增的角色和保留位。

### 5.1B2 受控选择组件

[组件实现](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/checkable.mbt)沿用 `view(state) -> Element[Msg]`。应用持有勾选值和选中键，在 `update` 中处理消息。Gallery 在 5.1B2 启用 NBAX v2，在 5.1B3 升到 v3，在 5.1B4 升到 v4。Counter 保持 v1。

- `@base.checkbox` 与 `@base.toggle_switch` 接收标签、布尔值、消息、主题和稳定键。可点击整行，Space 在聚焦时激活，Enter 留给上层快捷键。禁用时仍显示当前值，阻止点击、聚焦和辅助操作。装饰与行内文字从辅助树隐藏，控件本身提供名称。
- `@base.radio_group` 接收组名、选项数组、选中键、主题和组键。通过 `@base.RadioOption::new` 提供非零且唯一的稳定键、标签和选中消息。再次选择同一项也会发送消息，应用应将选中键设为该项。单项及整组都支持 `disabled=true`。
- Tab 和 Shift+Tab 将单选组视为一个停靠点。进入时优先聚焦已选且可用的项，否则聚焦首个可用项。进入本身不发送消息。四个方向键跳过禁用项并循环，Home 和 End 选首尾可用项，焦点实际移动时才发出目标项的消息。普通焦点组继续保留上次焦点。
- 同一批输入可能先切页再按 Tab。键盘遍历在布局前按最近一次提交的节点代次识别新挂载的定高行。已布局节点仍按可见区域过滤。指针命中取最近提交的几何信息，设置焦点前复核当前节点是否可聚焦。切回 Basics 时列表从首行重新导航，保留用户已确认的颜色。

### 5.1B3 标签页与下拉选择

[Gallery](../apps/gallery_app/gallery.mbt) 通过 `@base.tabs` 展示 Basics、Choices 和 Schedule。History 用于验证禁用项。Schedule 的 Time zone 演示可选择的下拉框，Language 演示禁用状态。控件只发消息，应用在 `update` 中写入选中键。

- [标签页](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/tabs.mbt)用 `TabItem::new` 声明稳定键、名称、选中消息和可选的禁用状态。整个标签栏占一个 Tab 停靠点。进入时优先定位可用的选中项。左右键、Home 和 End 移动焦点并选择，跳过禁用项。Space 激活当前项。应用传入活动面板，面板的 `owner_key` 指向选中标签。
- [下拉选择](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/select.mbt)将 `SelectModel::closed()` 与已确认的选项键分开保存。`select_view` 返回触发器和可选浮层。将触发器放进布局，把浮层交给常驻的 `layer_stack`。每次 `select_update` 返回新模型和结果，只有 `Picked(key)` 改变应用的选择。两处传入相同选项和 `visible_rows`，默认最多显示 8 项。
- 展开后焦点留在触发器。上下键、Home 和 End 移动活动项，Enter 或 Space 确认。翻页按钮按整页移动，末页与尾项对齐。整页禁用时没有活动项，确认无效。选项点击按键值提交。Esc、外部点击和 Tab 导航取消本次选择。Tab、Shift+Tab、Ctrl+Tab 在遍历前收起列表并取消尚未释放的指针捕获。输入法组字期间不激活触发器。
- 指针位置取最近一次 `Accepted` 的几何信息，操作前校验弹层实例仍然存在。同一批次内取消再展开时，新弹层没有已提交的命中区域，外部按下会关闭它并消费整段点击。键盘和辅助操作按当前展开状态决定行为。

**版本协商**。桌面单窗入口和 Web 驱动传入 `nbax_v3=true`。桌面六项基线握手不变，创建窗口前检查能力位 `1 << 12`。Web 入口在索引 4 声明 3，宿主传入 v2 和 v3 两个能力位。缺位时拒绝初始化，保留已有会话。v3 优先于 v2。已有项目可继续选择 v1 或 v2。扩展了 `AxRole` 和 `AxAction` 枚举，使用穷尽匹配的调用方需补齐分支。

| 编号 | 角色 | macOS | Windows UIA | Web |
|---|---|---|---|---|
| 15 | TabList | AXTabGroup | Tab + Selection | tablist |
| 16 | Tab | AXRadioButton / AXTabButton | TabItem + SelectionItem | tab |
| 17 | TabPanel | AXGroup | Pane | tabpanel |
| 18 | ComboBox | AXPopUpButton | ComboBox + ExpandCollapse + 只读 Value | combobox |
| 19 | ListBox | AXList | List + Selection | listbox |
| 20 | ListOption | AXStaticText | ListItem + SelectionItem | option |

[线协议](../platform/common/nb_ax_wire.h)沿用 32 字节头和 72 字节节点。v3 掩码为 `0x7ff`。`SELECTED`（0x80）仅用于 16、20，`EXPANDED`（0x100）仅用于 18，`ACTIVE`（0x400）仅用于启用的 20。`FOCUSABLE` 在 v2 基础上允许启用的 16、18 使用。17、19 的 `row_index` 表示同一快照中排在前面的所有者索引，分别指向选中标签和展开的触发器。没有关联时填 -1。截断后重新映射索引，丢失目标时清除关联。解码器拒绝非法目标、未知角色、版本及标志组合。

`Expand`（4）和 `Collapse`（5）表达目标状态。同一快照上连续展开两次仍保持展开。宿主基于已接受的树发出通知。macOS 比较容器实际报告的子项身份，Windows 将辅助焦点投影到活动选项并独立报告值变化，[Web](../platform/web/WEB_ABI.md#4-nbax-versions-and-aria-mirror) 用 `aria-controls`、`aria-labelledby` 和 `aria-activedescendant` 关联节点。镜像去重同步比较已提交的聚焦能力。

### 5.1B4 对话框、提示与通知

[浮层组件](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/overlays.mbt)返回 `OverlayEntry`，使用独立的稳定键。应用把它们交给常驻的根 `element.layer_stack`。在 [Gallery](../apps/gallery_app/gallery.mbt) 的标签栏按 End 进入 Layers。

- `@base.dialog` 接收标题、内容和关闭消息。应用提供可聚焦的按钮并控制浮层的增删。打开后背景立即停止接收键盘输入，布局完成后焦点移入弹窗。Tab 和 Shift+Tab 在弹窗内循环。Enter 作用于聚焦按钮。Esc 和外部点击发出关闭消息，可用 `dismiss_on_outside=false` 关闭外部点击行为。移除弹窗后焦点回到打开它的控件。示例中 Cancel 先获焦，只有 Save 会保存并显示 Changes saved。
- `@base.tooltip` 的 `anchor_key` 指向触发器。声明提示后，[运行时](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/tooltip.mbt)按悬停和焦点决定显隐，悬停优先，每次只显示一个。Esc 单独抑制当前提示，直到该触发器同时失去悬停和焦点。提示不参与键盘遍历。
- `@base.toast` 在右下角显示状态文本，应用决定何时撤下。Show toast 反复使用相同文案，每次换键以请求再次播报。Dismiss toast 清除通知。通知不获取焦点，也不启动定时器。

桌面 `run` 和 Web 的 `WebDriver::new` 传入 `nbax_v4=true`，同时启用多个版本时以最高版本为准。桌面保留六项基线握手，在建窗前检查 v2、v3 和 v4 能力位。Web 的 `driver.protocol_version(4)` 返回 4，初始化要求 `1 << 11`、`1 << 12`、`1 << 13` 三位齐全。缺位时返回 4，保留原会话。运行中出现未协商的 v4 角色时停止发布快照，Web 返回 -4，诊断见 [Web ABI](../platform/web/WEB_ABI.md#4-nbax-versions-and-aria-mirror)。

| 编号 | 角色 | macOS | Windows UIA | Web |
|---|---|---|---|---|
| 21 | Tooltip | 触发器的 AXHelp | ToolTip，触发器的 DescribedBy 和 HelpText | tooltip，触发器的 aria-describedby |
| 22 | Status | AnnouncementRequested，优先级 Medium | StatusBar，Polite 和 LiveRegionChanged | 常驻的 status 实时区域，polite 和 atomic |
| 23 | ModalDialog | AXGroup / AXDialog，AXModal | Pane，IsDialog | dialog，aria-modal=true |

[NBAX v4](../platform/common/nb_ax_wire.h) 沿用 32 字节头、72 字节节点和 v3 掩码。新角色仅允许标志 0 或 1，名称放在 label，交互由子控件或触发器承担。原角色 10 的语义保持不变。Tooltip 的 `row_index` 取 -1 或指向同一快照中更早的角色 1–20，截断丢失目标时回写 -1。每个触发器取首个提示，每个窗口取首个 Status。只有已接受的非空状态与最近一次实际播报的节点 ID 或文本不同时才发出通知。隐藏、空文本和拒绝的帧均保留上次播报记录。桌面实时缩放结束时仅处理最新已提交状态。

## 6. 真实应用验证

首个独立应用选只读日志查看器，避免首轮引入在线账号、模型服务和文件写入。用确定性 10 万行混合中英文、Emoji 和长行样本。平台文件输入适配器仅交付内容，首版支持固定样本，真正的文件加载须另验取消、编码失败及大小限制。

1. 输入搜索词，确认组字未结束时结果不误提交。确认后可定位下一个命中、键盘切换选择、复制原文、清除过滤并恢复锚点。
2. 切换主题、窗口缩放、列表滚动期间保持当前选择。空结果给出明确提示。追加数据沿用 `StreamGate` 限流，旧查询结果不得覆盖新查询。
3. 用相同输入在无头与宿主检查选择行 ID、命中数和复制文本。记录布局次数、提交次数、常驻节点和内存。外部模块不得导入 `apps/workbench_app`，不得为应用添加私有引擎分支。

在 SDK 根目录执行以下命令，生成项目的 `app/` 包含[应用](../apps/logviewer_app/logviewer.mbt)和[回放](../apps/logviewer_app/logviewer_wbtest.mbt)。macOS、Windows 和 Web 入口共用这份应用逻辑，各会话独立持有状态。

```sh
python3 scripts/nativebit.py new "../Log viewer" --template logviewer
python3 scripts/nativebit.py check "../Log viewer"
python3 scripts/nativebit.py run "../Log viewer"
python3 scripts/nativebit.py run "../Log viewer" --target web
```

**最小复现**。输入“超时”，完成组字后按 Enter，初始样本应有 1,000 个命中，定位到第 100 行。按 Next 后选择第 200 行，Clear 恢复完整列表并保留选择。搜索 `#37` 加一个空格，按 Copy line，确认复制的原文以 `end-of-record` 结尾。按 Append 100 验证新增数据。浏览器自动回放使用受控的剪贴板替身，真实授权需另测。

**入口接线**。桌面调用 `run_with_commands` 并传入 `@app.commands()`。Web 使用 `driver.runtime_with_commands`，四个模板共用[入口的导出函数](../templates/counter/web/main.mbt.in)，把命令编号、结果和会话代次交回驱动。

[命令驱动](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/command.mbt)按编号消费批次内的命令。桌面以系统剪贴板实际写入为成功条件。Web 将复制结果和初始化代次一起回传，旧会话的回执不能确认新请求。滚动等待布局，目标键必须唯一且对应滚动容器。查询切换后丢弃旧代追加，清除查询时按源行号恢复。示例的每次追加从确定性样本生成 100 行，只把批次标记送入流。文件选择、磁盘读取和编码处理未接入。

## 7. 性能、预算与停止条件

| 项目 | 基准和门槛 |
|---|---|
| 旧预览器 | 96,602 B 基线，最多 98,200 B、484 个定义函数、零导入 |
| Web 工作台 | 528,944 B 原始、188,264 B gzip 基线。原始 ≤600,000 B、gzip ≤240,000 B，含生产 JS、HTML 和优化后的 Wasm，按[工作台构建脚本](../scripts/build_web_workbench.py)执行 |
| macOS 工作台 | Release 构建按[打包流程](package-app.md)去掉本地符号并签名后 ≤3,300,000 B，13 条脚本全通过。新应用分开记录，不套用旧样本 |
| 引擎 | 128 行同键、平移一行与编码的历史中位数分别为 14.88、17.85、6.79 µs。只比较同机同工具链交替五轮的各轮均值中位数 |
| 外部 counter | 首次记录 macOS Release strip 后字节、Web 完整生产包 raw 与 gzip，增长超过 10% 必须复核 |
| macOS | [现有基准](../bench/run_bench.py) 的 W0/W1/W2/W5 记录 CPU、GPU、RSS 和 phys_footprint。给外部应用增加独立入口，工作台数据单列 |
| Windows | 现有 W0/W2/W5，另补 W1 空闲 CPU 与 Working Set。未接通的 GPU 指标标 N/A |
| Web | [滚动基准](../bench/web/scroll.mjs) 记录 JS 与 rAF，另补首帧、空闲回调和可读取的 JS Heap，缺测标 N/A |

同屏幕、电源和刷新率对照，60 Hz 和 120 Hz 分列。先为 Scene 增加存活节点计数，为原生宿主增加图集页、在途提交等只读计数。不得为采样开启 Inspector 快照。建立空闲、滚动和连续开关窗口的基线。连续运行 30 分钟，每分钟记录存活节点、文本缓存、图集页、在途提交和 RSS。预热后出现持续增长时，先定位资源所有权。相同操作 100 次后未释放的窗口、监听或在途资源须解释并修复。墙钟数据只在固定设备比较，不让共享 runner 的抖动阻塞 PR。

先测量再选择优化项。固定负载五轮中位数回退超过 10% 触发复核，复测仍超线则暂停该改动。候选依次为临时分配、子树复用、文本缓存与 GPU 缓冲。只有证明整帧编码或上传占预算瓶颈后才另议增量指令协议。届时须提供代数、基帧丢失、完整帧回退与像素差分测试。保留整帧路径作对照。

## 8. 移动端独立准入

**iOS** 先完成[签名设备探针](probes/p40c-ios-probe-report.md#74-真机复测入口)。系统 UITextView 的滚动组字和 120 Hz 回调只作基线。[离线判定](../scripts/check_ios_admission.py)要求 120 Hz 设备在同一会话中连续三次滚动，每次位移大于零、全程保留组字、至少 60 个有效间隔且 ≤1/110 秒占比达 80%。记录屏幕上限、低电量模式和热状态，回调率不代表呈现率。升级工具链必须复核 [env.c 补丁锁](../platform/ios_probe/env_c_patch.json) 和模拟器回归。提取 Apple 共享端口后实现自绘 UIView、UITextInput、CADisplayLink、安全区与键盘遮挡，复用 Apple GPU 后台闸门。背景切换 100 轮无违规提交，验证内存压力、VoiceOver、触摸取消与滚动期间候选窗。Simulator 与设备结果分开记录。

**Android** 集成基线为 API 28，独立文本探针的 API 26 不下调该基线。窗口探针已用时间戳查询关联设备、代次、帧号和耗时，记录 currentTransform、缩放与 SUBOPTIMAL 次数。正式宿主必须处理预旋转和设备密度，明确不满足传输目标能力时的失败路径。再按[窗口验证](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证)在 Adreno 和 Mali 各跑 10 轮，验证旋转、退后台、重建、旧代丢弃、PixelCopy 及 GPU 计时。先在同一行验证可着色 R8 和 COLRv1 彩色字形分段，再把[系统文本](probes/p45-android-text-route-report.md)的 StaticLayout、批量 JNI 与 R8/BGRA8 图集接入 DrawShape。覆盖混排、墨迹越界、命中、软键盘 InputConnection、TalkBack 和 Surface 丢失。当前仅有软件 Vulkan 和独立文本 APK，正式宿主需要非阻塞帧调度。

任一设备证据缺失时记录机型、缺失项与复测入口，保留探针，禁止以构建成功代替体验验收。

## 9. 交付与回退

每批先通过对应包的检查和定向测试，再推进依赖项。5.0A 起在三系统四后端 CI 物化外部模板。[共享包清单](../scripts/check_core_semantic_purity.py)统一驱动核心检查、测试与语义纯度验证。共享包禁止导入平台包、指定原生桩或硬编码编辑修饰键。macOS CI 对 SDK 自身执行 `moon info` 和接口差异检查。默认后端 native 会跳过纯 Web 包，Linux CI 另执行 `moon info --target wasm-gc platform/web apps/web_workbench`，比对 `_build/wasm-gc/debug/check/` 下的两份实际产物与仓库接口。无头验证状态更新与包结构，真实宿主验证加载与输入。发布时保存提交号、编译器、设备、命令、原始结果、跳过项和人工说明。

- 核心验证沿用[测试命令](development.md#commands)，仅在 SDK 自身开发工作区执行 `moon info && moon fmt` 并审查 `.mbti`。基线 native 有三项 panic 测试不支持，不得增加无说明跳过。
- 平台验证保留 [check](https://github.com/z23cc/nativebit/blob/main/.github/workflows/stable_check.yml) 的全部原有任务，移动探针按需单独运行。不因新增测试放宽旧预算。
- 每批独立落地。新入口可单独撤回，旧示例和现有工作台可继续启动。失败时停止下游晋级，保留诊断，不改写调用者项目。预览发布须附命令、支持矩阵和限制清单，未完成的验收不得标记通过。

## 10. 实施清单与评审决议

每个编号单独验收。允许并行准备不依赖前项的工作，进入下一批以 §1 的退出条件为准。评审通过表示设计可实施，运行结果另记。

| 工作项 | 主要落点 | 交付证据 |
|---|---|---|
| 5.0A1 | `templates/counter`、`scripts/nativebit.py` | new、check、物化后的点击测试和错误依赖反例 |
| 5.0A2 | `scripts/build_macos_host.sh`、macOS 入口 | probe 真实链接、只读 SDK 和已有工作区保持不变、错误握手与旧程序反例 |
| 5.0B1 | `platform/macos` | 单窗驱动与接口差异、初始化失败和帧状态回放 |
| 5.0B2 | 模板、CLI、Quick Start | run 打开独立窗口，记录首帧、点击、缩放、空闲与关闭 |
| 5.0C1 / C2 | `platform/windows`、`platform/web` | 每端单独提供构建命令、实际输入和退出记录 |
| 5.0D | SDK 包和分发清单 | 包文件校验与离线复建日志。安装、热重启若未通过则不列入功能清单 |
| 5.1A / B | `base`、`element`、Gallery 与宿主桥 | 按 §5 验证每个组件的状态、操作及跨端语义。协议扩展独立评审 |
| 5.2 | 命令驱动与外部应用 | 无头回放、同一批多条命令和重试测试、宿主端日志查看器任务记录 |
| 5.3 | `bench`、引擎与宿主计数 | 记录构建模式、采样口径、原始样本、资源曲线和回退判断 |
| 5.4 | Apple 端口、Android 探针及各自正式宿主 | 分开提交探针结果、准入决定和正式宿主测试。任一平台可单独暂停 |

- 构建与分发评审采纳了独立临时工作区、按包构建、精确版本和产物校验。相对链接目录错误和缓存误启动已在本地重现。
- 跨平台评审采纳了额外命令入口、NBAX 版本演进、Web 清理、按平台计量和移动设备准入。首批范围收窄到当前协议能表达的控件。
- 单窗运行时评审采纳了显式关闭检测、返回调用方、受控嵌套轮询、连续失败预算和完整协议握手。宿主库只在全新 W 的输出目录重建。这里保留已实测的相对链接路径，不依赖项目已有的构建产物。

## 11. 本地验收记录

以下各小节按实施顺序保留当时的包大小、用例数和待验项。当前四模板体积见 [7.4 本地验证记录](phase7.md#74-本地验证记录)，桌面文件功能见 [Explorer](phase6.md#66-桌面文件选择与偏好)，共享包测试数见[构建与测试](development.md#pure-moonbit-packages)。

2026-12-12，基于 `bb7c656` 的开发工作区，macOS arm64，moon 0.1.20261207。三路独立架构评审均同意启动 5.0A。§10 已记录据此修改的设计与下游门槛。

- **5.0A 已通过本地验收**。从 `moon package --frozen` 生成的 0.1.0 包解压至只读的含中文与空格路径，从另一个目录执行 §3.3 的 new、check、probe。四个后端各执行一次真实指针按下与抬起，计数从 0 增至 1。macOS 从源码重建 ARC 库并成功运行，返回 `NATIVEBIT_PROBE_OK count=1`。项目已有的 moon.work 未变，SDK 内未产生工作区或构建目录。
- 5.0A 的 `python3 scripts/test_nativebit.py -v` 六个场景通过，包括已有目录、悬空符号链接、版本不匹配、零测试、外部接入和源码修改后重建。加二时 probe 输出 2，故意破坏语法后未启动旧程序。`element/host_protocol_test.mbt` 在四个后端各通过两项，覆盖全零和六个字段的单独错配。`scripts/check_wire_abi_parity.py` 对齐 54 项常量。
- 已向 CI 加入三系统外部消费步骤。5.0 合入 `8c0822b` 后，[远端 check](https://github.com/z23cc/nativebit/actions/runs/49055216335) 7 项通过，包括三系统核心包、macOS、Web、Windows 宿主和 WARP。注册表安装、物理断网复建和移动真机仍待验收。
- 将临时只读 SDK 的原生 `NB_WIRE_ABI_VERSION` 从 1 改为 2 后重建，probe 输出 `ProtocolMismatch("wire ABI", 1, 2)` 并非零退出。给应用新增公开函数并故意令点击断言失败后，既有的 `app/pkg.generated.mbti` 逐字节不变。

### 5.0B 单窗本地验收

- [共享策略](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/single_window.mbt)将事件消费与渲染分开。新增 `WindowSession`、`WindowRunError`、`validate_window_size`、`max_unaccepted_rounds`。5.0A 已新增 `check_host_protocol` 和 `HostProtocolError`。macOS 宿主只新增泛型 `run`。这些接口按开发者预览管理，多窗口工作台保持原有调度。
- 仓库外执行 §3.3 的 `run`，独立程序打开了 480×320 pt 的 AppKit 窗口。系统退出请求使入口打印 `NATIVEBIT_WINDOW_CLOSED`，进程返回 0。传入宽度 0 返回 `InvalidWindowSize(0, 320)` 并非零退出。
- 在一次性 SDK 副本记录实际 Metal 提交。AppKit 进程内投递两次左键按下与抬起，第一帧 960×640 px 接受，计数从 0 增至 1。窗口内容调整至 832×544 px 后再点按，计数增至 2。无输入 10 秒新增提交 0 次。分别由 `performClose` 与应用内 Cmd+Q 触发，先销毁窗口再清理上下文，入口正常返回。外部指针移动会触发重绘，受干扰轮次不计入空闲样本。
- 通过程序进入 AppKit 的 `NSEventTrackingRunLoopMode`，缩放期间由原生观察者回调 MoonBit。新尺寸的帧在跟踪结束前已接受，呈现记录从 1 增至 2。在跟踪中请求关闭，回调内消费，跟踪结束后才销毁窗口。此项未覆盖物理鼠标手势。
- 故障注入使用隐藏测试窗口，把时钟序号固定为 1 并令每次提交返回 Retry。修复前 11 秒超时。修复后第 120 次报告 `SubmitStalled(Retry, 120)`，依次释放 Runtime、窗口、上下文并返回 1。真正被遮挡的窗口暂停绘制，不计失败轮次。四后端各通过 9 个单窗策略测试和 2 个协议测试。
- macOS arm64 独立 counter 首次 `moon build --release --strip --target native` 产物 1,378,968 B，包含探针分支。后续在相同环境对照。未验证物理拖拽、真实读屏和中文输入法、多显示器切换、系统注销或其他平台的单窗驱动。
- 新增非法尺寸与旧模板拦截测试后，外部项目 8 项回归全部通过。核心包 Debug 与 Release 在 Wasm、Wasm-GC、JS 上各通过 167 项，native 各通过 164 项、3 项既有不支持。macOS demo 与工作台共通过 34 项。
- 在临时 60 Hz 宿主中，原先 8 ms 的 tracking 回调可提前耗尽 120 次预算。共享重试截止时间后，同样 1 秒的连续故障可以恢复。另在真实 AppKit 跟踪循环中注入四次 Retry，按模拟的 60 Hz 预算核对相邻尝试间隔均不低于 16.66 ms，后续成功呈现新尺寸并正常退出。
- 已知边界为独立模拟宿主可持续返回无效的零尺寸快照。当前 AppKit 原生端把尺寸限制在至少 1 px，若其他宿主允许 0 px，则必须在进入共享提交逻辑前暂停绘制并等待有效尺寸。

### 5.0C 共享应用与平台适配

同一份 [counter](../templates/counter/app/counter.mbt.in) 由三个独立入口消费。外部路径包含空格和中文。三份入口均通过对应后端的 `moon check --frozen --no-mbti --deny-warn` 和按包格式检查。开启 `NATIVEBIT_TEST_WEB=1` 后，外部项目套件在 macOS 通过 9 项，跳过 Windows WARP 一项。

**Windows 已实现，待目标机验证**。[Windows 驱动](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/windows/run.mbt)只新增与 macOS 同签名的公开 `run`。第一版不支持拖动窗口边框期间连续重绘，松手后按新尺寸绘制。普通窗口在创建 HWND 前选择标准标题栏，工作台继续使用自绘模式。修改后的建窗单元通过 Zig 0.17.1 的 x86_64-windows-gnu 交叉编译，产物为 AMD64 COFF，入口对象引用了新建窗符号。外部构建脚本模拟测试 7 项、既有验收脚本测试 8 项通过，包括中文路径和 cp1252 重定向输出。

- x64 开发者终端下运行 §3.3 的 `probe` 和 `probe --warp`。分别要求实际链接和六项握手通过，以及 WARP 逻辑窗口两次 Accepted 并输出 `NATIVEBIT_SMOKE_OK warp=true count=1`。还须在交互桌面运行 `run`，确认 480×320 逻辑内容区、系统标题栏、跨 DPI、缩放后命中、空闲、关闭和 Alt+F4。`8c0822b` 的 Windows CI 已通过计数器原生探针、非法尺寸和 WARP 点击测试，尚无 Windows 交互桌面记录。
- 最小化事件可暂停绘制。若锁屏或显示器切换时 DXGI 返回非 S_OK 而没有发出遮挡事件，当前实现会计入重试预算。需在 Windows 上验证该情形及恢复，列为预览发布前的检查项。

**Web 本地验收通过**。[WebDriver](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/platform/web/driver.mbt) 负责通用输入、帧调度和销毁，工作台保留表面与专属统计。当前工具链要求 `#export_name` 位于 foreign_library，两个入口保留薄转发函数。公开接口增加 WebDriver 及其方法和工作台的 `nb_wb_dispose`，已有 Wasm 调用签名保持不变。JS 使用 [startApp](../platform/web/WEB_ABI.md) 接入。

- 按 README 的 Web 测试步骤安装固定版本的 Playwright，运行 `NATIVEBIT_TEST_WEB=1 python3 scripts/test_nativebit.py NativeBitTests.test_web_counter -v`。Chromium、WebKit 实测画布有内容，按钮读数 0→1，视口从 800×600 调整到 640×480 后点击增至 2，稳定后 10 秒无新增 rAF 请求。两次销毁清除镜像、输入和调试属性，同页重挂从 0 开始，点击一次只增至 1。服务只提供站点文件，SIGINT 后退出 0，原工作区和已有构建文件保持不变。
- Chrome 工作台实测异步粘贴未完成时失焦、销毁两次和重建，再完成旧粘贴，新会话两个字段均未改变。双引擎渲染、输入回退和触摸回归通过。同步聚焦中卸载现延迟到 Wasm 退出当前帧后释放，调试全局属性冲突在创建会话前拒绝。Node 桩和真实 Wasm 配合模拟 DOM 的复现均已验证修复。
- 首次外部计数器整站 456,341 B，逐文件 gzip 合计 164,469 B。生命周期修复后为 456,790 B 和 164,580 B。工作台为 533,740 B 和 189,665 B，未超出 §7 预算。Safari、系统中文输入法、辅助技术未验收。
- Web 仍沿用工作台的提交重试策略。持续丢失绘图上下文时可能持续调度 rAF，尚无桌面入口的 120 轮中止保证。仅 DOM 失焦且没有会话切换时，异步粘贴仍可能写入原字段。与已验证的销毁重建场景分开跟踪。

### 5.0D 本地源码包

在 SDK 根目录运行以下命令。核对构建命令实际输出的路径。

```sh
python3 -B scripts/package_sdk.py
python3 -B scripts/package_sdk.py --verify _build/dist/nativebit-sdk-0.2.0-rc.1.zip
python3 -B scripts/test_package_sdk.py -v
```

[打包工具](../scripts/package_sdk.py)基于全新目录中的 `moon package --frozen` 输出，检查许可证、宿主和模板，附加 `nativebit-sdk.json` 后复验。清单记录模块名、版本、目标入口及其余文件相对路径和 SHA-256。摘要用于发现内容变化，不提供发布者身份验证。目标列表只表示包含相应入口。

[源码包测试](../scripts/test_package_sdk.py)在 macOS 通过。可检出文件篡改、资源缺失及更新摘要后仍然错误的模板依赖。在独立目录将 SDK 解压并设为只读，通过 `sandbox-exec` 禁止消费命令及其子进程联网，使用已安装工具链从解包脚本运行 new、四后端 check 和 macOS probe。消费后 SDK 文件树和摘要未变。未上传、签名或发布到注册表。Windows 交互桌面验收完成前，跨平台预览仍未放行。

### 5.1A 受控组件与 Gallery

基于 `8c0822b` 的本地工作区，macOS arm64，moon 0.1.20261207。[布局和按钮](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/controls.mbt)新增 `row`、`column`、`spacer`、`divider` 和 `button`，元素增加 `padding_xy`。分隔线默认横向，纵向依靠行的 Stretch 对齐撑满高度。按钮按下颜色优先于悬停颜色，键盘聚焦时显示焦点环。Enter 绑定在按钮自身的 keymap 上，重新调用 `.keymap(...)` 会替换该绑定。NBAX 版本与宿主协议保持不变。

[Gallery](../apps/gallery_app/gallery.mbt) 共用 [SDK 入口](../scripts/nativebit.py)。按[示例说明](examples.md#component-gallery)新建 `outside/gallery`，在外部编辑应用和测试。Gallery 使用 `check` 和 `run`，仅计数器支持 `probe`。列表显示 24 个色样，方向键移动活动行，Enter 确认颜色。排序保留选色，菜单可禁用并重新启用列表。宽度低于 760 个逻辑点时上下排列面板，列表按剩余高度显示完整行。

- [组件回放](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51a_controls_test.mbt)、[输入与菜单](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51a_existing_controls_test.mbt)、[布局和颜色](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51a_layout_test.mbt)与 [Gallery 回放](../apps/gallery_app/gallery_wbtest.mbt)合计新增 10 项，四后端均通过。覆盖点击、Tab、Space、Enter、祖先默认操作、组字保护、禁用态、焦点环及 NBAX 动作。原有三项 native 不支持的 panic 测试仍单列。
- macOS 在临时 SDK 副本上使用进程内 AppKit 合成事件。960×720 逻辑点初帧、Tab 和 Space 切换主题、再 Tab 和 Return 计数至 1、缩放至 600×700 后均收到 Metal Accepted，随后正常关窗、清理并返回 0。
- [Web 回放](../bench/web/verify_gallery.mjs)使用锁定版本的 Playwright。WebKit 和 Chromium 均通过输入提交、菜单、焦点、禁用、镜像动作及缩放。评审发现原始布局在短窗口下会使 Tab 跳过列表，现已按视口调整行数。在 390×600 和 390×844 上，不用滚轮即可通过 Tab 聚焦列表，逐行下移至第 24 项，每一步都验证整行可见，最后 Enter 选中 Slate。
- 运行 Web 回放前按 [CI](https://github.com/z23cc/nativebit/blob/main/.github/workflows/stable_check.yml) 安装 `bench/web` 的锁定依赖和两个浏览器，执行 `NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_nativebit.py NativeBitTests.test_web_gallery -v`。设置 `GALLERY_SCREENSHOTS` 可留存明暗主题及窄屏截图。

| 独立模板 | macOS Release strip | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,379,080 B | 456,790 B | 164,580 B |
| Gallery | 1,441,192 B | 485,341 B | 175,427 B |

Web 使用 Release strip 的 Wasm-GC、入口 HTML 和 JS、6 个宿主模块，逐文件 gzip 级别 9 后求和。旧工作台 533,740 B、gzip 189,665 B，旧预览器 96,602 B、484 个定义函数。

5.1A 合入 `62d84c1` 后，[远端 check](https://github.com/z23cc/nativebit/actions/runs/49064137030) 7 项通过。Windows x64 MSVC 已验证两个外部入口的链接和非法尺寸退出，WARP 验证了 Counter。交互桌面、系统中文输入法和真实读屏仍待验证。非模态菜单沿用已有焦点行为，Tab 移到背景控件时菜单可能保持打开。NBAX v1 的列表角色和行位置已验证，专用选中状态与扩展控件按 5.1B 独立准入。

### 5.1B1 协议与宿主验证

本轮基于 `62d84c1` 在 macOS arm64 上验证，使用 moon 0.1.20261207。Counter 和 Gallery 继续使用 v1。独立的[测试应用](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/bench/web/nbax.mbt.in)演示 v2 角色和受控状态。新增的 `AxRole` 变体需要调用方检查已有的穷尽匹配。

- 七个共享包的 Debug、Release 结果相同。Wasm、Wasm-GC、JS 各通过 189 项，native 通过 186 项，原有 3 项 panic 测试不支持。[ABI 校验](../scripts/check_wire_abi_parity.py)比对了 72 个常量、9 个结构体大小和 15 个字段偏移。回归覆盖错误版本、非法标志、空树、文本叶子名称、只可点击和只可聚焦的控件。
- macOS 使用 `./scripts/build_macos_host.sh --run-tests` 通过 19 项 AX 桥接测试。独立项目的 Metal 真窗通过进程内 NSAccessibility 操作，7 次 Accepted 与发布的快照逐帧对应，覆盖复选、单选互斥与重复选择、开关、禁用与恢复，关窗后正常返回。新旧宿主库与 v1 入口交叉链接均通过探针，v2 入口配旧库在开窗前报协议错并返回 1。
- Web 在安装锁定的浏览器依赖后运行 `NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_nativebit.py NativeBitTests.test_web_nbax -v`。Chromium 和 WebKit 均通过[版本拒绝、角色、状态和反向动作回放](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/bench/web/verify_nbax.mjs)。两个 v1 模板、只读源码包断网复建、Chrome 工作台和 13 项桌面工作台脚本通过。Web 工作台合计 535,338 B，gzip 191,141 B，预算分别为 600,000 B 和 225,000 B。
- 合入 `7a91ed4` 后，[远端 check](https://github.com/z23cc/nativebit/actions/runs/49067359546) 7 项通过。Windows x64 MSVC 运行了 [UIA 测试](../platform/windows/native/tests/test_win_shell_tsf_uia.cpp)，输出 `WIN_SHELL_TSF_UIA_TEST_PASS`。覆盖连续选择、禁用、焦点能力、角色变化及清空树后访问已缓存的接口。真实 VoiceOver、Narrator 和浏览器读屏体验尚未验收。
- 既有 Windows 动作队列未校验已发布快照的修订号。若在发布节流期间用同一节点标识替换角色，旧的 Press 可能落入新回调。无头回放已复现此行为，Windows 真机路径待核对。应用在不同角色间应使用不同的稳定键。

### 5.1B2 选择组件与 Gallery 验收

基于 `7a91ed4` 的本地工作区，macOS arm64，moon 0.1.20261207。通过 [Gallery 模板](examples.md#component-gallery)生成独立项目，打开 **Choices** 查看通知开关、复选框和单选组。关闭总开关时保留选择并禁用从属控件，重新开启后恢复。

- [14 项组件测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51b2_checkable_test.mbt)覆盖整行点击、焦点环、组字保护、键盘、禁用、消息映射与 NBAX v2。七个共享包的 Debug 和 Release 均在 Wasm、Wasm-GC、JS 各通过 207 项，native 通过 204 项，3 项既有 panic 测试不支持。纯度和 ABI 检查通过。
- [Gallery 回放](../apps/gallery_app/gallery_wbtest.mbt)复现并验证了三项修复。切页返回后按 Enter 操作首个可见色样，同批 Enter → Tab → Space 与分帧输入得到相同的开关状态，刚禁用的复选框不会因上一帧的命中结果取得焦点。
- macOS 独立项目在真实 Metal 窗口中通过进程内 AppKit 事件与 NSAccessibility Press 驱动。逐次核对 11 次 Accepted 与对应的 v2 快照，验证了切换主题、切页、Email 勾选变化、从 Daily 跳过禁用的 Hourly 到 Instant，以及关窗、清理和正常返回。
- WebKit 和 Chromium 均通过 [Gallery 回放](../bench/web/verify_gallery.mjs)的明暗主题、390×600 窄屏、960×720 宽屏、辅助动作与键盘选择。Counter、v2 接入及缺少显式启用时的拒绝路径也通过。复现命令见 [Web 工作台](development.md#web-workbench)。源码包四项测试通过，含只读目录断网复建。
- 原生示例测试 34 项、工作台 13 条脚本、Chrome 端到端及双引擎工作台回放通过。预览器 96,978 B、484 个定义函数、零导入。Web 工作台 538,438 B、gzip 191,664 B。体积和函数数预算保持不变。

| 独立模板 | macOS Release strip | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,380,680 B | 462,176 B | 166,659 B |
| Gallery | 1,461,736 B | 493,741 B | 178,908 B |

沿用 5.1A 的九文件计量方式。5.1B2 只在 macOS 对 Windows 模板入口完成 MoonBit 检查，仍需在 Windows x64 上验证构建、交互和 UIA。VoiceOver、Narrator、浏览器读屏与真实中文输入法仍待人工验收。

5.1B2 合入 `32e19f3` 后，[远端 check](https://github.com/z23cc/nativebit/actions/runs/49069978944) 七项通过。交互式桌面和人工读屏仍需单独验收。

### 5.1B3 选择与标签页验收

基于 `32e19f3` 的本地工作区，macOS arm64，moon 0.1.20261207。先独立评审事件顺序和协议关系，再按控件、宿主和应用分组复核。

- 七个共享包 Debug 和 Release 结果一致。Wasm、Wasm-GC、JS 各 263 项通过，native 通过 258 项，另有 5 项 panic 测试不受支持，含 2 项旧编码器拒绝 v3 角色的测试。[ABI 校验](../scripts/check_wire_abi_parity.py)核对 87 个常量、9 个结构体大小和 15 个字段偏移。
- [标签页](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51b3_tabs_test.mbt) 4 项、[下拉选择](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51b3_select_test.mbt) 17 项、[辅助动作](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51b3_ax_test.mbt) 10 项。包含 24 项每页 8 项的分页、禁用页、键盘和组合输入。[Gallery 回放](../apps/gallery_app/gallery_wbtest.mbt) 12 项覆盖同批 Esc → Enter → 外点、按住触发器后 Tab 移焦、Ctrl+Tab 取消、短窗活动行和窄屏弹层。
- macOS 共享层 82 项、原生宿主 27 项、[AX 桥](../platform/macos/native/tests/test_ax_bridge.m) 29 项通过。生成独立项目后，在 AppKit / Metal 真窗中从 Basics 切换至 Choices 和 Schedule。通过 AXPress 展开 Time zone，跳过 Paris 移至 Tokyo，确认前回读 London，确认后回读 Tokyo。各步核对已接受帧、AX 修订和焦点，关窗后入口正常返回。
- 交叉链接 `32e19f3` 的 macOS 宿主和本版 Gallery，启动在建窗前以 `ProtocolMismatch("NBAX", 3, 2)` 退出。旧版 Counter 与新宿主链接，`--probe` 返回 `NATIVEBIT_PROBE_OK count=1`。
- WebKit、Chromium 均通过 [Web 验收](../bench/web/verify_gallery.mjs)。覆盖 v1 Counter、v2 独立应用、v3 Gallery、旧协议拒绝、同一快照的重复展开与收起、DOM 聚焦后的键盘选择和缺能力位时原会话保留。390×480、390×600、390×844 均可用键盘走完 24 行，320×480 可操作 Schedule 和时区浮层。独立 CLI 14 项通过，跳过 Windows WARP 1 项。源码包校验、只读解包和离线复建 4 项通过。

| 项目 | macOS Release strip | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,400,184 B | 472,491 B | 170,320 B |
| Gallery | 1,500,312 B | 512,011 B | 186,418 B |
| 工作台 | 2,869,088 B | 548,433 B | 195,491 B |

外部项目沿用 5.1A 的九文件口径。工作台 13 条桌面脚本和 Web 回归均通过。预览器 96,978 B、484 个定义函数、零导入，定义函数已达上限。Windows 模板在 macOS 上通过 MoonBit 检查，[UIA 桥测试](../platform/windows/native/tests/test_win_shell_tsf_uia.cpp)通过 Zig x64 交叉编译和链接。仍需 Windows MSVC 构建与执行、真实读屏器和中文输入法验收。

5.1B3 合入 `71e0c62` 后，Windows 的 MSVC 测试编译报告协议版本号窄化。补丁 `b6ade5e` 让测试数组使用与包头一致的 `uint16_t`，保留严格告警和全部断言。[远端 check](https://github.com/z23cc/nativebit/actions/runs/49075543283) 七项通过，包括 Windows MSVC 和 WARP。

### 5.1B4 浮层与辅助技术验收

基于 `b6ade5e` 的本地工作区，macOS arm64，moon 0.1.20261207。

- 七个共享包的 Debug 和 Release 结果一致。Wasm、Wasm-GC、JS 各 304 项通过，native 通过 287 项，运行器不支持 17 项 panic 用例。其中 12 项在 [v4 编码测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/p51b4_nbax_v4_packet_test.mbt)中。[ABI 校验](../scripts/check_wire_abi_parity.py)核对 94 个常量、9 个结构体大小和 15 个字段偏移。
- [浮层测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/base/p51b4_overlays_test.mbt) 12 项、[运行时测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/p51b4_runtime_test.mbt) 4 项、[Gallery 回放](../apps/gallery_app/gallery_wbtest.mbt) 16 项。覆盖同批打开再关闭、组字期间切换焦点和丢弃旧会话输入、双触发器分别按 Esc、按住按钮再移焦后释放，以及辅助操作打开弹窗时恢复到实际触发器。
- macOS 共享层 82 项、原生宿主 27 项、[AX 桥](../platform/macos/native/tests/test_ax_bridge.m) 36 项通过。独立生成 Gallery，在 960×720 和 320×480 的 AppKit / Metal 真窗核对已接受帧、AXHelp、弹窗焦点循环、取消与保存、重复通知和关窗清理。两次运行均收到 3 次播报请求。缩放时替换或撤回通知由桥接测试覆盖。
- 交叉链接 `71e0c62` 的 macOS 宿主和 v4 Gallery，建窗前返回 `ProtocolMismatch("NBAX", 4, 3)`。旧 Counter 链接新宿主，探针返回 `NATIVEBIT_PROBE_OK count=1`。
- WebKit 和 Chromium 均通过[独立项目回放](../bench/web/verify_gallery.mjs)，包含 v1 Counter、v2 选择控件、v2 下启动 Gallery 的拒绝、v3 下进入 Layers 的拒绝、v4 正常交互和缺少 v4 能力时保留原会话。DOM 聚焦 Cancel 后，用 Tab、Shift+Tab、Esc 和 Enter 检查按钮切换、弹窗关闭和焦点恢复。独立 CLI 通过 14 项，本机跳过 Windows WARP 1 项。源码包校验、只读解包和离线复建通过 4 项。

| 项目 | macOS Release strip | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,419,320 B | 478,718 B | 172,814 B |
| Gallery | 1,537,672 B | 521,659 B | 190,108 B |
| 工作台 | 2,906,304 B | 555,964 B | 197,902 B |

外部项目沿用 5.1A 的九文件口径。工作台 13 条桌面脚本和 Web 回归均通过。预览器 96,978 B、484 个定义函数、零导入，定义函数已达上限。Windows 两个模板通过 MoonBit 检查，[UIA 桥测试](../platform/windows/native/tests/test_win_shell_tsf_uia.cpp)通过 Zig x64 交叉编译和链接。5.1B4 修正 Windows 未知协议版本用例后，[97ba1b4 的七项 CI](https://github.com/z23cc/nativebit/actions/runs/49078844625) 全部通过。VoiceOver、Narrator、浏览器读屏和真实中文输入法仍需人工核对。

### 5.2 外部日志查看器验收

本轮本地验收基于 `97ba1b4`，使用 moon 0.1.20261207 和 moonc v1.0.0-rc2+ca74ebe6d。第 6 节给出了生成与运行命令。

- 八个共享包的 Debug 和 Release 各通过 Wasm、Wasm-GC、JS 329 项，native 312 项。native 运行器仍不支持原有 17 个 panic 用例。[命令测试](https://github.com/z23cc/nativebit/blob/d2297127ca3bbf5f66b61d65356d0486c870d169/element/p52_command_test.mbt)覆盖重试、取消、乱序回执及复制回调内销毁运行时。[应用回放](../apps/logviewer_app/logviewer_wbtest.mbt)还检查同批 End、PageUp 后选中行仍可见。
- 独立 macOS 项目通过 23 个 Metal 提交与 NBAX v1 检查点。1060×720 与 640×540 下验证组字、搜索、定位、复制、缩放、追加、空结果、清除后恢复和退出。输入走 NSTextInputClient 回调，复制接入进程内替身。
- Chromium 和 WebKit 在 1060×720、390×600 都通过[独立工程回放](../bench/web/verify_logviewer.mjs)。搜索“超时”命中 1,000 行，前两项为 100、200。第 37 行复制完整原文。剪贴板替身分别延迟返回成功和拒绝，同一 Wasm 重建会话后，上次成功回执不会覆盖新请求的拒绝。Counter、Gallery 无 `command_copy` 导入，Logviewer 有 1 个。
- [CLI 测试](../scripts/test_nativebit.py)通过 16 项，跳过 Windows WARP 1 项。源码包、校验、只读解包和离线复建通过 4 项。三个 Windows 入口完成类型检查，渲染与输入两套测试经 Zig 交叉编译链接为 x64 PE。本机未跑 MSVC 和 Windows 桌面，MSVC 和 WARP 结果见[对应提交的 check 工作流](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain)。真实剪贴板授权、中文输入法候选窗与读屏仍需实测。

| Release strip 产物 | macOS | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,438,456 B | 484,551 B | 174,361 B |
| Gallery | 1,556,984 B | 527,228 B | 191,783 B |
| Logviewer | 1,498,920 B | 509,511 B | 184,546 B |
| 工作台 | 2,891,792 B | 560,340 B | 199,479 B |

外部项目按九个生产文件计 Web 大小。Counter 相对 5.1B4 三项增幅均低于 2%。预览器 97,005 B、484 个定义函数、零导入。13 个桌面脚本、Web 工作台及三组 macOS 宿主测试（82、27、36）通过。

### 5.3 资源与性能验收

早期基线使用 Apple M5 Max，128 GiB，macOS 27.0.1，接交流电，60 Hz。后续 W7 另测了 120 Hz。下列结果用于本机复现，墙钟耗时不作为共享 CI 的门槛。

**外部 Logviewer** 使用 [macOS 采样器](../bench/mac_logviewer.py)生成临时项目，沿用 CLI 的 native Debug 构建。滚动由原生滚轮事件驱动，进程内遥测只读计数，不开启 Inspector。

```sh
python3 -B bench/mac_logviewer.py --sdk . --modes scroll --minutes 30 --interval-s 60 --out scroll.json
python3 -B bench/mac_logviewer.py --recompute scroll.json --out checked.json
python3 -B bench/mac_logviewer.py --sdk . --modes idle,scroll,windows --minutes 0.5 --interval-s 2 --windows 100 --out cycles.json
```

复算请保留完整 JSON。应用原始日志不含宿主采集的进程内存，无法单独证明内存稳定。采样器按指标剔除预热后缺失、非正数或非有限的内存读数，在 `missing_memory_samples` 中报告各项缺测数量。预热后有至少 3 条记录时，每项内存指标也须有至少 3 个有效读数才能判定趋势。静置和滚动沿用 8 MiB 门槛，开关窗沿用 16 MiB 门槛。仅构建、未运行的报告不能用于复算。

滚动时保持窗口可见。需要尽早发现停帧时，在 `--modes scroll` 的命令后加 `--stop-on-stall`。当前 SDK 会在首个没有新增滚动事件或接受帧的采样区间结束时请求正常关窗，保存已采集的数据并返回失败。默认采满全程。静置、开关窗和离线复算不受影响。

采样点的 `occluded` 记录当时驱动收到的窗口遮挡状态，`occluded_samples` 列出状态为真的样本序号。旧记录缺少该字段时无法推断是否被遮挡。遮挡期间宿主可以暂停绘制，验收仍要求每个采样区间都有新增滚动事件和接受帧。

- 30 分钟滚动用本轮中间构建，期间还运行了其他验证。第 30 分钟累计接收 98,111 个滚轮事件，接受 98,065 帧。前 5 分钟预热，后 25 次采样均为 203 个存活节点、113 项文本形状、118 项字形缓存、单色与彩色图集各 1 页，淘汰为零。RSS 88.02–104.25 MiB，phys_footprint 229.28–229.58 MiB。每分钟都有滚动和提交进展。
- 旧采样器每分钟读取最近一条记录，末次读到第 29 分钟的 1 个在途提交，判为增长。按原始 30 条应用记录与相应分钟的进程读数复算，在途数为 0–1，第 26、30 分钟和停止时均为 0。新采样器按应用记录取进程读数，检查区间完整、滚动进度及末段在途数是否持续不回落。旧构建退出时不具备跨上下文的在途计数，另用下列复测验证。
- 后续构建分别静置和滚动 30 秒，每 2 秒取样。空闲首末采样接受帧数均为 3，存活节点 163。滚动首末采样由 191 帧增至 3,075 帧。单进程 100 次开关窗，每次退出时 app、窗口上下文、渲染域、NSWindow 和在途提交均为零。退出时弱表中仍有 0–1 个视图，最后一次为 1。下次启动最多 2 个，每次停止时只有当前视图，未见跨轮累积。
- [Web 基准](../bench/web/README.md)使用生成项目的 Release Wasm-GC 和 `--cycles 100`。1060×720、DPR 1，Chromium 151 与 WebKit 26.5 的首次 Accepted 分别为 72.8、57.0 ms。静置 10 秒均无 rAF 或提交增量。滚动预热 30 次、采样 120 次，宿主 JS p95 分别为 2.4、5.0 ms，帧间隔 p95 分别为 17.4、19.0 ms。两端滚动后均为 203 个节点、21 次布局、151 次 Accepted。Chromium 当时可读 JS 堆为 3,041,099 B，WebKit 缺测。各 100 次同画布重挂后，追踪的监听、观察器、文本形状、图标、节点和待执行帧均为零。未测 GPU 或 Wasm 堆回收。
- 2026-12-21，macOS 27.3 上使用同一采样器复测 Signal Logviewer。每窗 1,500 ms，单进程开关 100 次。丢弃前 10 次预热后，修复前（`34313a9`）第 11 至 100 次退出的 RSS 从 94.39 增至 126.80 MiB。修复后（`c3fa544`）从 93.02 增至 95.14 MiB，通过原有 16 MiB 增长检查。每次退出时应用、窗口、渲染域、NSWindow 和在途提交均为零，弱表仍有 0–1 个视图。第 100 次退出的 phys_footprint 读数为 0，视为缺测。仅取第 11 至 99 次也通过增长检查，首末值为 35.95 和 40.58 MiB。
- 修复版另测静置、滚动各 30 秒，每 2 秒采样。静置首末采样均为 165 个存活节点、2 个已接受帧，滚动首末采样均为 205 个存活节点，已接受帧从 92 增至 1,492。两项短测与开关窗测试有时间重叠。上面的 30 分钟通过记录来自历史 Elm 构建。
- 2026-12-21，macOS 27.3、60 Hz，两个独立进程各运行 30 分钟，时间有重叠。前两轮 Signal 连续滚动均未通过。`e962a98` 有 28 个区间未新增接受帧，第 30 分钟累计 87,381 个滚动事件、4,064 个接受帧。该版没有窗口遮挡读数，无法确认首轮停帧原因。
- `a05bc7e` 复测第 4–30 分钟采样点均为遮挡状态，第 6–30 分钟未新增接受帧。第 30 分钟累计 87,526 个滚动事件、9,767 个接受帧。约 30 秒后的停止记录显示窗口已恢复可见，接受帧增至 11,226。两轮预热后的 RSS 分别为 90.30–90.98 和 90.55–90.78 MiB，退出时存活窗口和在途提交均为零。这些读数不能证明持续绘制下的内存稳定性。
- 2026-12-21，`6bf6572` 在 macOS 27.3、60 Hz 下启用 `--stop-on-stall` 复测，**Signal 连续滚动 30 分钟及离线复算均通过**。30 个采样点均未报告遮挡，每分钟至少新增 516 个滚动事件和 516 个接受帧。第 30 分钟累计 23,433 个滚动事件、23,435 个接受帧。前 5 分钟预热，后 25 个样本 RSS 为 91.92–92.31 MiB，phys_footprint 为 229.28–236.88 MiB。字形缓存保持 118 项，单色和彩色图集各 1 页，未发生淘汰。退出时存活窗口、原生视图和在途提交均为零。同期有其他构建任务，这轮只验证持续进展和资源稳定性，不能据此推算独占设备帧率。
- 反向验证使用没有可滚动内容的 Counter，目标 30 秒，每 2 秒采样。第二个区间收到滚动事件但接受帧没有增加，应用约 4.1 秒后正常关闭，采样器按预期判为失败。
- 无窗口对照使用确定性文本布局和模拟提交。按每次 40 点、每 120 次换向回放 108,000 次，逐次检查滚动与帧生成。另按可见、遮挡、恢复可见各输入 240 次滚动，生成帧数依次为 240、0、240。[应用回归](../apps/logviewer_app/logviewer_wbtest.mbt)检查恢复可见后在没有新输入的情况下显示正确行并回到空闲状态。
- 2026-12-21，Signal Logviewer 在 Chromium 151 和 WebKit 26.5 上复测。以 `3b9d67e` 为基线，保持生成项目的 Wasm 相同，单独检查首次卸载，两端的残留监听器均从 2 个降至 0 个。基线 WebKit 首次完整运行在静置阶段出现额外帧，未进入重挂载测试。修复版在 1060 × 720、DPR 1 下各完成 10 秒静置、150 次滚动和 100 次同画布重挂载。静置期间没有新帧，每次卸载后所有跟踪计数均为零。该检查不衡量 GPU 或 Wasm 堆回收。

**引擎与工作台** 另行计量。同机交替执行五轮 `moon bench --target native --release packages/nativebit/engine/frame_bench_test.mbt`。相对 `97ba1b4`，128 行同键、平移一行、编码的各轮均值中位数从 15.95、18.45、6.91 µs 变为 15.55、18.35、7.01 µs。均未触发 10% 复核线，保留整帧编码。

[工作台基准](../bench/run_bench.py)用 `--mode live --w0-runs 5 --idle-ms 10000`。同轮也有长时滚动任务，不能据此推算独占设备的性能比。NativeBit W0 进程启动到首次呈现 p50 为 262.651 ms，Electron 35 首次绘制 p50 为 388.691 ms。W1 的 NativeBit tick 和提交增量均为零，进程树空闲 CPU 0.0689%、RSS 110.61 MiB、phys_footprint 358.50 MiB。Electron 相应为 0.1903%、446.31 MiB、478.82 MiB。

| 工作台负载 | CPU p95 | GPU p95 | RSS | phys_footprint |
|---|---:|---:|---:|---:|
| NativeBit W2 | 4.066 ms | 0.957 ms | 53.03 MiB | 356.70 MiB |
| NativeBit W5 | 2.706 ms | 1.213 ms | 53.55 MiB | 418.27 MiB |

**macOS W7 多窗口**。2026-12-21，Apple M5 Max，macOS 27.3，`eac2135`，Release，Metal 校验层关闭。运行 `workbench.exe --bench-live W7`，每个屏幕测三轮，每轮 72 步。Peer A 滚动十万行列表，Peer B 同时输入，Inspector 单独绘制。两块屏幕均有三个有效样本。每轮两个 Peer 各呈现 72 帧，Inspector 呈现 11 帧，Peer B 增加 72 个字符，IME 丢弃计数为零。

| 屏幕上限 | 两个 Peer 的呈现间隔 p95（每轮） | Peer B 输入到呈现 p95（三轮，ms） |
|---|---:|---:|
| 60 Hz | 16.667 ms | 47.910、31.397、31.434 |
| 120 Hz | 8.333 ms | 30.429、30.964、22.942 |

60 Hz 使用默认窗口放置。120 Hz 使用隔离构建，仅在创建窗口时将两个 Peer 放在同一块 120 Hz 屏幕的左上和右上，Inspector 放在右下，检查每个窗口所在屏幕及可见范围。呈现间隔取自 Metal 实际呈现时间戳。两组的窗口布局不同，结果只覆盖这次短测，不能推算长时帧率或跨屏迁移表现。

**TSX 与 Signal**。同日用 `python3 -B bench/run_bench.py --mode compare --rounds 12` 测试 `eac2135`。两种实现合计接受 25,920 帧，归一化绘制包、可见文本和编辑器叠加层均一致，W6 组字保持。按各轮分位数的中位数比较，W6 通过，W2 的 CPU 和墙钟 p95、W3 的墙钟 p95、W5 的 CPU p95 和 W8 的墙钟 p99 高于 Signal。计时判定为 `fail`。请单独核对 JSON 的 `verdict`，进程成功退出只说明样本有效。

[Windows W1](windows-acceptance.md)增加成对的空闲 CPU 与 Working Set 采样。要求同一视口、相同缩放和硬件合成，拒绝 WARP。本机验证了脚本与交叉链接。Windows 设备数据及 GPU 指标缺测。

### 5.4 移动端准入决定

- [iOS](probes/p40c-ios-probe-report.md#74-真机复测入口)已验证两种构建切片及原始 JSONL 的离线判定。Catalyst 合成数据验证了采样阈值和设备拒绝。无签名的 120 Hz 设备记录，本轮未启动 iOS 模拟器。
- [Android 窗口](probes/p45-android-vulkan-spike-report.md#前台绘制与后台销毁)保留单次 64 × 64 PixelCopy 和首个失败代次。两次全透明样本出现在暂停后，探针改在 `onPause` 结束当前绘制，仍以 `surfaceDestroyed` 确认后台销毁。Android 14、16 的 arm64 模拟器各通过 100 轮旋转和后台恢复，每端 301 个可见检查点、100 次实际销毁。在每端 300 个暂停区间内均未上报画面。
- [同行文本探针](probes/p45-android-text-route-report.md)在两端通过混排、分段、命中和墨迹检查。按实际字形 ID 核对，每端有 3 个 COLRv1 根绘制记录和 1 个来自 CBDT 字体的国旗字形。尚未接入生产 DrawShape。
- 两端都保留探针。iOS 须补签名设备滚动组字记录，Android 须补实体 Adreno、Mali 生命周期与 GPU 计时，生产宿主仍未准入。

### 5.5 开发者预览准备

当前交付是 `0.2.0-rc.1` 本地候选版。发布 `0.2.0` Developer Preview 前仍需验证 Windows 交互桌面、Safari、真实中文候选窗和读屏操作。移动端按各自证据独立决定准入。仓库未提供注册表安装、签名安装包或正式移动宿主。

**安装与升级**

1. 准备 [README 中的工具链](../README.mbt.md#quick-start)，记录 MoonBit、Python、Node.js 和宿主编译器版本。新检出先运行 `moon update`。若已有 ZIP，先核对可信渠道提供的文件摘要。清单无法证明发布者身份。
2. 按[离线安装与恢复](phase7.md#离线安装与恢复)安装到新目录。用该包随附的 `python3 -B scripts/package_sdk.py --verify ../nativebit-sdk-0.2.0-rc.1.zip` 核对同级归档。不同版本的打包器对必备文件的要求可能不同。比较旧包时使用新版 [`doctor --sdk`](phase7.md#比较旧版与升级)。
3. 新项目可从 SDK 根目录执行 `python3 -B scripts/nativebit.py new ../Project --template explorer`。已有项目先保留旧 SDK 和应用，再按[升级与回退](preview.md#升级与回退)更新项目依赖。升级时在新目录生成同类模板，比较 `app/` 和自定义入口。Explorer 的 `desktop/`、Web 入口、Wasm 与脚本成套更新。直接构造 `ActionEntry` 的代码须补 `drag: None`，也可从 `ActionEntry::empty()` 开始。
4. 用 `doctor` 检查目标入口，用 `check` 验证共享逻辑，再完成目标启动和[应用打包](package-app.md)。通过后从解压包执行 `python3 -B scripts/nativebit.py pin ../Project`，把 `nativebit.lock` 与应用一起提交。保存匹配的 ZIP。后续使用 `--locked` 复建。
5. 回退时同时恢复应用源码、锁文件和对应 SDK，使用原工具链重新构建。更换 SDK 后需重新启动[保存重启工具](dev-restart.md)。

**验证记录**

- [7.4 的验证记录](phase7.md#74-本地验证记录)覆盖同版本快照比较、四个模板、独立应用和 Web 预览检查。`release-check` 检查预览模块的构建与交互，开发者预览仍须满足本节的设备和人工验收条件。
- 6.6 的 [`5ae3f52`](https://github.com/z23cc/nativebit/actions/runs/49122090445) 已通过七项常规 CI。macOS 本地从只读源码 SDK 断网复建了四套模板，并验证 Explorer 站点包含 Worker。另保留 `688346f` 的 6.5 生成项目源码，用 6.6 SDK 通过 `check`、macOS 与 Web 打包及桌面 `--open` 启动。旧项目仍使用其原有入口。
- 预览器在相同编译器下由 `77e924c` 的 97,005 B、484 个函数降到 94,227 B、463 个函数，仍为零导入。上限保持 98,200 B 和 484 个函数。引擎减少空映射构造和数组扩容代码，裁剪栈首次使用时分配 64 槽。独立回放对照了 357 帧的 NBFP 字节及调度结果。
- [Windows 工作流](https://github.com/z23cc/nativebit/blob/main/.github/workflows/stable_check.yml)保留 Counter 的 CLI WARP 测试，另对注册表中的所有模板执行独立 x64 MSVC Release 链接，并对 Release Counter 执行离屏冒烟。[5.5–6.2 的 Windows CI](https://github.com/z23cc/nativebit/actions/runs/49101978558/job/151041961369) 在 `8d5d369` 上通过了上述步骤。WARP 无法覆盖实体桌面的焦点、混合 DPI、输入法和 Narrator。
- [设备手册](device-evidence.md)列出 Windows 和 Safari 的逐项检查，以及实体 Adreno、Mali 和签名 iOS 会话的采集命令。`python3 scripts/check_device_evidence.py` 对缺失记录返回 1。模拟器数据、重复的窗口代次和缺失的 GPU 计时均无法作为通过证据。即使三个移动输入都通过，也须单独完成人工检查。
