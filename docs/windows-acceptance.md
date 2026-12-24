# Windows x64 工作台验收

6.6 基线的 [Windows CI](https://github.com/z23cc/nativebit/actions/runs/49122090445/job/151110115993) 已用 MSVC 链接四个外部模板，运行 Explorer 桌面测试、`FileInbox` 测试、C++ 套件、工作台回放和解压后的 WARP 冒烟。双屏、输入法、读屏、DXGI 与同机计时仍需实体机验收。

下方验收包提供工作台 `NativeBit.exe`。测试文件选择和拖放时，请从与工作台同一提交的源码 SDK 单独生成 [Explorer](#explorer-桌面交互)。两项检查均须记录实际提交号。RequestLab 尚无 Windows 入口和 HTTP 适配器，不在四个模板的验证范围内。

## 获取并运行工作台

从 [main 的 check 工作流](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain)选择包含本次改动的成功运行，记录提交号。在 Artifacts 中下载 `NativeBit-windows-x64-acceptance`，先解压外层归档，得到同名 ZIP。也可以在空目录用已登录的 GitHub CLI 下载最近一次成功构建。以下命令使用 PowerShell。

```powershell
$repo = "z23cc/nativebit"
$run = gh run list --repo $repo --workflow stable_check.yml --branch main --event push --status success --limit 1 --json databaseId,headSha | ConvertFrom-Json
if (-not $run) { throw "No successful main build found" }
$run.headSha
gh run download $run.databaseId --repo $repo --name NativeBit-windows-x64-acceptance
```

解压后先按包内 `SHA256SUMS` 校验文件内容，再运行工作台。

```powershell
Expand-Archive -LiteralPath .\NativeBit-windows-x64-acceptance.zip -DestinationPath .\nativebit-test
Set-Location .\nativebit-test
$ErrorActionPreference = "Stop"
foreach ($line in Get-Content .\SHA256SUMS) {
    $expected, $file = $line -split "  ", 2
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) {
        throw "Checksum mismatch for $file"
    }
}
.\NativeBit.exe --bench-smoke
if ($LASTEXITCODE -ne 0) { throw "Workbench smoke test failed" }
.\NativeBit.exe
```

冒烟成功打印 `WIN_BENCH_SMOKE_PASS`。直接运行工作台无需安装 MoonBit 或 Visual Studio。关闭工作台后，在含 `NativeBit.exe` 的目录继续。自动化脚本需要 Python 3.10+。仅 Electron 对照需要 Node.js 和 npm。

如果产物已过期或需要测试其他提交，在源码根目录的 x64 Visual Studio 开发者终端运行 `python scripts/build_windows_host.py --package`。脚本执行宿主测试、回放与解压冒烟，将 ZIP 写到 `_build/dist/`。自行构建的包使用包内 `SHA256SUMS` 核对文件，记录对应提交号。正式采样用 MSVC 构建，避免混入 `zig-preview` 交叉编译产物。

## 局部重绘对照

从源码根目录运行 `python scripts/build_windows_host.py --package`。检查 `WIN_DAMAGE_TEST_PASS` 和 `WIN_RENDER_DWRITE_TEST_PASS`。前者验证重绘范围，后者在同一个 WARP 设备上创建两个独立离屏目标，分别关闭和开启局部重绘，逐帧比较全部 RGBA 和计数差值。场景包括透明叠加、移动、裁剪、缺失字形资源被拒绝、相同画面、文字换色与阴影回退。

在解压后的工作台目录用同一显示器和相同缩放各运行一次。输入文本，滚动长列表，改变窗口大小，再关闭窗口。观察旧位置是否有残影、透明区域是否变深和滚动后文字是否完整。

```powershell
$prior = $env:NATIVEBIT_D3D11_DAMAGE
try {
    $env:NATIVEBIT_D3D11_DAMAGE = "0"
    .\NativeBit.exe
    $env:NATIVEBIT_D3D11_DAMAGE = "1"
    .\NativeBit.exe 2> damage.log
    Select-String -Path damage.log -Pattern "NB_D3D11_DAMAGE"
} finally {
    $env:NATIVEBIT_D3D11_DAMAGE = $prior
}
```

开启后目标释放时按已接受的帧输出 `full`、`partial`、`unchanged`、`paintedPixels` 和 `totalPixels`。检查三种帧数之和、重画面积不超过总面积。记录 GPU、驱动、DPI 和有无局部更新。按[单屏呈现](#单屏呈现)另验 DXGI。交叉编译、WARP 与实体显卡结果分开登记。

## Explorer 桌面交互

在 SDK 根目录打开 x64 Visual Studio 开发者终端。用尚不存在的目录生成项目，准备两份 UTF-8 文本文件，其中一份使用中文文件名。若需隔离显示设置，可在当前 PowerShell 会话中将 `$env:NATIVEBIT_EXPLORER_PREFS_DIR` 设为已存在的独立目录的绝对路径。

```powershell
python -B scripts/nativebit.py new ../Explorer --template explorer
python -B scripts/nativebit.py doctor ../Explorer --target windows
python -B scripts/nativebit.py check ../Explorer
python -B scripts/nativebit.py run ../Explorer
```

复建已有的固定项目时，跳过 `new`。从匹配的解压包执行其余三条命令并分别追加 `--locked`，保存 `nativebit.lock` 和 `doctor` 输出。工作台验收包中的 `SHA256SUMS` 用于核对工作台文件，SDK 快照另按[清单摘要](phase7.md#校验依据)核对。

1. 按 Ctrl+O，取消系统面板，确认原工作区保留。再用 **Open files** 多选两份文件，检查文件名、行数和跨文件搜索结果。
2. 在普通权限窗口中从文件资源管理器拖入一批文件。用足够大的批次在导入中按 Esc，确认旧表保留。重新拖入并等待完成，再尝试超过[文件限制](phase6.md#62-文件合同)的批次，检查错误和原选择。
3. 在 **Recent** 中重新打开条目。用 **Clear recent** 清空记录，确认当前文档仍可读。再次导入后更改主题、侧栏宽度和字号，正常关闭窗口，再执行上一条 `run`。确认显示设置恢复，最近列表为空。

单独记录系统版本、窗口权限、输入方式和每一步结果。下文的焦点、呈现与基准脚本均在解压后的**工作台**目录运行。

## 双屏、中文输入与读屏

```powershell
python scripts/windows_acceptance.py --focus-probe
```

1. 工作台保持单窗，第二个窗口来自独立的系统编辑框夹具 `focus_probe.exe`。在 100% 和 150% 缩放的两块显示器间拖动工作台。每次移动后点击工作台编辑器，等终端输出 `focus=workbench`。核对两次 `monitor` 不同，`workbench_dpi` 分别为 96 和 144。`edit_dpi` 应与独立窗口所在屏幕一致。0 表示没有取得 DPI。
2. 在工作台编辑器输入 K1，切到独立窗口输入 K2，再切回工作台。确认终端依次记录 `workbench`、`edit`、`workbench`，检查两处文字无串写。用微软拼音连续改词、翻页，保留候选窗滚动并切焦，检查候选位置与最终文本。
3. 用 Narrator 定位编辑器、朗读文本并激活主题按钮。记录实际朗读、焦点和颜色变化，关闭两个窗口。

探针每 100 毫秒采样一次前台键盘焦点、DPI 和显示器名，状态变化时写入当前目录的 `focus-*.log`，不采集输入文字。正常关闭两个程序后，脚本检查两块显示器上的工作台 DPI 和一次焦点往返。未采到完整过程时返回非零。若切换太快，请在每个窗口停留至输出更新。可在任意平台用 Python 3.10+ 复核单次运行的原始日志，将文件名替换为实际路径。

```sh
python scripts/windows_acceptance.py --check-focus-log focus-EXAMPLE.log
```

通过只表示日志中观察到了这两项。请另存 K1/K2 的实际结果、候选框与最终上屏情况、Narrator 朗读原文及主题切换结果。旧版仅记录激活事件的探针缺少焦点与显示器数据，复测时请使用同一验收包中的程序和脚本。

## 单屏呈现

```powershell
python scripts/windows_acceptance.py --present-probe
```

仅连接一台显示器，持续滚动和输入后关窗。保留当前目录的 `dxgi-*.log`。脚本要求同一设备代数和窗口指标代数内，成功查询的正呈现计数继续增加。不能由此推导单帧延迟。

在任一系统上可用同一脚本离线复核。将文件名换成原始日志的路径。

```powershell
python scripts/windows_acceptance.py --check-present-log dxgi-example.log
```

遇到失败的查询会重新开始计数。WARP、损坏的计数或缺少连续进展都会导致检查失败。保留实机配置与画面观察，日志本身无法证明设备来源或画面质量。

## Signal 最小示例

Signal 路径不在工作台验收包内，在源码目录的 x64 VS 开发者终端运行。

```powershell
python scripts/build_windows_host.py --build-only
$env:MOON_CC = "cl"
moon run --target native --release examples/signal_min_win
```

窗口含 **Click me** 按钮、必填的 **Name** 输入框和 1000 行固定行高列表。字段为空时显示 “Name is required”。CI 的 `--ci-smoke` 只在 WARP 逻辑窗口上验证首帧、注入按键与组字事件、NBAX v7 树和关闭。以下各项需在实体机人工确认：

1. **双屏与 DPI**。在 100% 和 150% 缩放的两块显示器间拖动窗口。在两块屏上分别检查文字清晰度，以及按钮和列表行的点击位置。状态行的 `Clicks` 和 `Picked syn-N` 应与实际点击一致。拖动后在字段中组字，候选窗应出现在插入点所在的屏幕。
2. **中文输入**。在空字段中用微软拼音连续组字、改词、翻页后上屏，检查候选位置、组字下划线和最终文本。快速连打几个字后按左方向键再组字，候选窗应跟在新的插入点。上屏后用输入法的重新转换改写其中一个字，只应替换那个字。组字时点击按钮切走焦点，记录组字是上屏还是取消，再在按钮上按键，不应出现候选窗或旧插入点。用 Ctrl+C / Ctrl+V 与记事本互相复制粘贴。
3. **AltGr**。切到德语键盘，在字段中按 AltGr+Q 和 AltGr+E，应分别输入 `@` 和 `€`。再按 Ctrl+Q，不应输入任何字符。
4. **读屏**。分别使用 Narrator 和 NVDA。字段为空时，Tab 到 **Name**，应报告无效并读出 “Name is required”。输入文字后再读一次，不应再报无效，提示文字也应从屏幕上消失。用读屏激活按钮，确认计数加一。在列表中移动，确认读出行文本。记录实际朗读原文。
5. **DXGI 呈现**。仅连接一台显示器，持续滚动列表和输入，检查有无撕裂、黑帧或残影。点窗口关闭按钮，进程应以 0 退出。

单独记录系统版本、显卡与驱动、读屏版本和每一步结果。

### 文本范围的人工验收

在单行输入框、多行输入框和代码编辑器中分别检查，记录实际朗读内容。Windows 客户端可通过 Text 和 Text2 获取选区、光标和可见文本。内容改变后须重新获取范围。

- **Narrator** 逐字、逐词、逐行读一段有自动换行的文字。移动光标并用 Shift 扩选，检查是否漏读或重复。
- **NVDA** 跨屏阅读代码，选中一段后滚动。编辑时检查阅读位置，确认密码框不读出内容。
- **VoiceOver** 在 macOS 上检查家庭表情、组合重音和换行。缩放后移动选区并滚动，确认读屏光标跟随且密码保密。

两个桌面平台首次收到辅助功能查询后才生成文本范围。每个字段最多 16 MiB，每个窗口共 64 MiB，以 UTF-16 字节数计算。超出预算的字段沿用原有的截断值，不提供完整文档的导航。富文本编辑器、可选择的静态文本和可折叠文档暂不提供这套范围。

## 同机基准

固定电源模式、显示器、缩放和刷新率，保持前台，运行中不要操作窗口。用实机配置替换示例中的显示信息。只需短测时加 `--pairs 1`。

```powershell
npm install --prefix bench/electron-baseline --include=dev --no-audit --no-fund
python scripts/windows_acceptance.py --bench W0 W1 W2 W5 --idle-ms 10000 --display "GPU model, monitor, 120 Hz"
```

默认每项 10 对，逐对交换 NativeBit 与 Electron 35.0.0 的启动顺序。每项完成后在当前目录写入或覆盖对应的 `windows-W0.json`、`windows-W1.json`、`windows-W2.json` 或 `windows-W5.json`。报告保留原始样本、系统和显示信息及程序 SHA-256。W0、W2、W5 汇总最近秩 p50、p95、p99，W1 汇总每项中位数。

- **W0** 使用 1080 × 700 DIP。从父进程创建子进程前计时，收到首个结果行时停止。NativeBit 在首帧提交成功后输出，Electron 在第二次 rAF 回调后输出。含进程启动与消息传递，排除退出耗时，不清理系统缓存。
- **W1** 使用 1080 × 700 DIP。两端首帧后静置，打印 `BENCH_IDLE_READY` 后每 0.5 秒采样进程树。报告空闲 CPU（100% 为一个核）、Working Set 峰值与末值，GPU 标 N/A。NativeBit 另记录 tick、提交、编码、图集页与淘汰次数、在途离屏表面槽及已接受的提交数。此处不统计交换链 Present 在途帧。可单独执行 `--bench W1 --idle-ms 10000`。
- **W2** 使用同尺寸的 10 万行列表，240 次滚动从 4000 开始，每步 420，最后到 104380。两端逐帧检查偏移。
- **W5** 使用 2560 × 1440 DIP，聚焦搜索框后按相同顺序插入 60 个 ASCII 字符。NativeBit 注入文本编辑事件，Electron 写入输入框值。两端均须验证编辑进度。仅实际 5120 × 2880 像素、缩放 200% 时标记 `w5_5k=true`。若桌面限制窗口尺寸，单独运行 `--bench W0 W2`，换合适的显示器再运行 W5。

W2 和 W5 的 NativeBit 样本从变更开始计至含 D3D11 Present 的帧调用返回，Electron 样本计至下一次 rAF。两端工作台布局和渲染路径有差异，分列报告，不能据此计算 GPU 加速倍数或输入到屏幕显示的延迟。WARP、Electron 未启用 GPU 合成、窗口尺寸不符、跨轮缩放变化、缺帧或操作未生效会中止对照。W1 也会校验 Electron 35.0.0、GPU 合成与物理像素，记录 `viewport_px_scale`。CI 仅用 WARP 验证空闲计数、滚动和编辑，不输出性能结论。

验收时一起保留提交号、显卡与驱动、显示器配置、上述输出文件以及手工观察记录。桌面验收仍需人工确认输入法、读屏和显示效果。
