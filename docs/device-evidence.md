# 设备证据汇总与人工验收

[平台状态](platforms.md) · [移动端准入决定](phase5-spec.md#54-移动端准入决定) · [Windows 操作手册](windows-acceptance.md)

[常规 CI](architecture.md#5-构建与持续验证)覆盖桌面、Web 和共享包。[7.4 的本地验收](phase7.md#74-本地验证记录)覆盖工具链和应用复建，实体设备仍须单独验证。实体 Adreno、Mali 和签名 iOS 设备各有独立的采集要求。本页沿用 5.5 的[离线汇总脚本](../scripts/check_device_evidence.py)。可先运行 `python3 scripts/test_device_evidence.py` 核对判定逻辑，测试使用夹具。

使用 Python 3.10 或更新版本，从仓库根目录读取三份已保存的探针结果。脚本只读输入，将 JSON 写到标准输出。可复制报告供验收查阅。

```sh
python3 scripts/check_device_evidence.py \
  --expected-commit "$(git rev-parse HEAD)" \
  --android-adreno _build/evidence/adreno/emu_summary.json \
  --android-mali _build/evidence/mali/emu_summary.json \
  --ios _build/evidence/ios/session.jsonl > _build/device-evidence.json
```

核对同一版本时，在干净的候选提交上构建两端探针，把 `--expected-commit` 设为该提交完整的 40 位小写 SHA。脚本逐份检查构建记录。缺少提交号、带 `-dirty` 后缀或版本不匹配的记录均不能通过。复查历史采样时可省略该参数，报告仍保留各自的构建信息。

任何设备输入均可省略。报告逐项显示路径、状态和原因。未指定或不可读的文件标为 `blocked`，内容无效或探针未通过的文件标为 `failed`。三项移动探针证据全部通过时返回 0，其余返回 1。顶层 `passed` 仅表示这三项探针证据通过。Windows 和 Safari 始终显示 `manual_required`，发布验收按下方手册另行记录。

## Android 16

Android 专项独立判定窗口和文本两个探针。上方移动汇总保留历史窗口规则，不能替代本节验收。两者通过也只说明探针达到对应要求，正式宿主需要重新验收。

按[开发指南](development.md)准备工具链，在同一干净提交上只构建一次。选择新的归档目录，将两次采集指向同一份构建。两台真机都需解锁，保持前台可操作，且没有预装两个探针。运行时会切换方向、回到桌面、重新打开应用，最后卸载测试包。原始记录含序列号、系统指纹和本机路径，留在本地。

```sh
bundle=_build/android36
python3 scripts/android_admission.py --bundle "$bundle" build
python3 scripts/android_admission.py --bundle "$bundle" collect \
  --serial ADRENO_SERIAL --output "$bundle/adreno.json"
python3 scripts/android_admission.py --bundle "$bundle" collect \
  --serial MALI_SERIAL --output "$bundle/mali.json"
python3 scripts/android_admission.py --bundle "$bundle" check \
  --expected-commit "$(git rev-parse HEAD)" \
  --adreno "$bundle/adreno.json" --mali "$bundle/mali.json"
```

构建先验证双 ABI 最小链接、运行时源码和导出符号，再读回签名包的三项 SDK。逐个核对 APK 内的 SO 与刚检查的二进制，检查所有 PT_LOAD 段和 ZIP 对齐。两包使用压缩 SO，加载段的 16 KiB 对齐与安装时解压是两项独立条件。另用 API 35 检查拒装，用 API 36 的 16 KiB 页镜像检查加载。模拟器不计入实体 GPU 验收。

每台设备安装后从设备端读取两个 APK 的 SHA-256，分别比对窗口与文本产物。每类 GPU 至少完成 10 轮下文的窗口检查，文本需通过混排、字形和 28 个字素中心命中。离线复核需要可信的原始构建目录，含 `build.json`、两个 APK 和两个 CLI。保留该目录和两份报告，复核时指定原始构建的提交号。脚本会重算文件摘要，不能鉴别整份归档的来源。

缺少任一设备时可省略对应参数，返回 1 并保留另一项结论。两台不同的 API 36 及以上 arm64 真机均通过时返回 0。复跑时为报告指定新路径。

## 采集和归档

工作台与探针按源码提交号、构建工具版本和对应产物摘要归档。复测独立应用时，另附应用提交号、SDK ZIP 的 SHA-256 和项目的 [`nativebit.lock`](phase7.md#校验依据)。保留 `doctor --locked` 输出可追溯所用快照。它不记录设备输入、画面或读屏结果。

### Android Adreno 和 Mali

在每台实体设备上按[窗口探针手册](probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证)运行一次。各轮覆盖旋转、退后台销毁 Surface 和恢复。将下方示例序列号换成 `adb devices` 输出中的实际值。

```sh
python3 scripts/build_android_spike.py --run-emu --serial DEVICE_SERIAL --lifecycle 10 --require-physical-gpu
```

每次设备测试成功或失败时，脚本都会打印独立报告路径 `_build/android_spike/runs/<UTC 时间>-<随机串>.json`。文件内含本次构建的 `summary.json` 内容、测试命令参数和设备记录。把两台设备各自的报告复制到上方示例路径即可。报告含设备序列号与本地工具路径，分享前请核对。

`_build/android_spike/emu_summary.json` 仍指向最近一次测试的内容。下一次 `--run-emu` 在构建前清除该文件，历史报告不受影响。构建失败时没有本次设备报告。`--build-only` 仅更新构建结果。

两类 GPU 都须有实体设备结果。脚本核对 CLI、APK 和窗口记录的 Vulkan 厂商、设备、类型及时间戳能力，至少需要 10 轮完整记录。模拟器结果可另行归档作回归对照。

所有窗口检查点的 `generation` 必须是严格递增的正整数，包括后台检查点。允许跳号。采集和离线复核共用同一套检查。进程号和 APK 会话必须保持一致，旋转须先切换方向再转回，恢复后须回到原方向。每个前台检查点要呈现两帧，PixelCopy 的 RGB 极差至少为 64，同尺寸的采样必须一致，旋转后采样必须变化。后台销毁时窗口尺寸和呈现计数都要归零。这里使用窗口 APK 的汇总，另一个[文本 APK](probes/p45-android-text-route-report.md)的结果请单独归档。

报告记录设备序列号、型号、Android 版本、APK SHA-256、轮数和 GPU 摘要。汇总器核对内嵌构建记录中的 APK SHA-256 与设备报告是否一致。旧版报告没有内嵌构建信息，需手工保留同次的 `summary.json`。

### iOS

在支持 120 Hz 的 iPhone 或 iPad 上按真机手册安装签名探针。在 `IME / Hz` 页保留中文候选窗并滚动，导出 `Documents/ios_admission/` 内单一会话的 JSONL。每台设备与每次会话分别归档。 [iOS 真机复测入口](probes/p40c-ios-probe-report.md#74-真机复测入口)

汇总复用 iOS 离线判定，在 `checks.ios.verdict` 保留机型、系统版本、构建信息、轮数、连续通过轮次和逐轮原因。每个回调的 `timestamp` 与 `target` 必须成对，目标时间晚于回调记录的时间戳。六类观察计数之和须与组字检查总次数一致，至少要有一次滚动观察和恰好一次结束观察。保留原始 JSONL。CADisplayLink 时间戳用于衡量回调间隔，窗口探针的 Vulkan 时间戳用于衡量 GPU 区间。两者均不能作为墙钟时间。

`generated_at` 使用带时区的 UTC 时间，表示报告生成时刻。`captured_at` 是 Android 测试结束时的主机 UTC 时间，或 iOS 会话最后一轮结束时的设备 UTC 时间。旧版没有时间的记录保留为 `null`。输入应来自对应设备的原始归档，离线脚本无法验证文件来源。

## Windows 人工验收

在实体 Windows x64 主机上使用对应提交的验收包。按手册核对硬件呈现、双屏 DPI 和焦点、微软拼音候选窗、Narrator 与单屏 DXGI 进度。保留 OS、驱动、显示器配置、提交号、UTC 日期时间及实测记录。 [Windows x64 工作台验收](windows-acceptance.md)

## macOS VoiceOver 错误无障碍核验

在对应提交的 `check` 工作流中下载 `NativeBit-macos-ax-acceptance`。也可从源码根目录运行 `python3 -B scripts/package_macos_ax.py`，生成 `_build/dist/NativeBit-macos-ax-acceptance.zip`。包内包含同一架构的 `NativeBit-AX` 和 `NativeBit-Workbench`、构建记录、校验清单和[逐台操作记录表](macos-acceptance.md)。旧包若只含 AX 示例，请从对应提交构建工作台。

`--check` 走 Signal 输入框、NBAX v7 与 AppKit 的实际发布和按钮回调，检查单行和多行字段的值、选区、错误帮助及双向关联。无效状态翻转的 `AXInvalidStatusChanged` 通知由原生桥接测试覆盖。实际朗读仍需按表检查。滚动中的候选窗另在工作台验证。

## Safari

优先使用同一提交的 [Web 验收包](web-acceptance.md)，包内附校验清单与逐台记录表。仅做本机检查时，也可运行 `python3 scripts/build_web_workbench.py --serve`，用正式版 macOS Safari 打开输出的地址。在多行编辑器保留系统中文候选窗并滚动列表及编辑器，核对候选窗跟随光标、会话持续和选词只提交一次。用 VoiceOver 定位编辑器并激活主题控件，记录朗读和界面反馈。在 iPhone 或 iPad 上用可访问的同版站点复测。逐台记录机型、OS、Safari 版本、构建提交、UTC 日期时间和观察结果。 [Web 发布验收步骤](phase4-spec.md#63-下一轮验证顺序)
