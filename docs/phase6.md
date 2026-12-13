# NativeBit Phase 6 · 组件、工具与本地文件查看器

[Explorer](../examples/explorer_app/) 是第四个独立应用模板。它用一份 MoonBit 应用代码处理文件导航、跨文件搜索、排序和复制。桌面从启动参数读取文件，浏览器提供选择器和拖放。当前交付供本地开发使用，版本与发布条件见 [5.5 开发者预览准备](phase5-spec.md#55-开发者预览准备)。

## 运行 Explorer

在 SDK 根目录执行以下命令。新项目目录必须尚不存在。Windows 用户在 x64 Visual Studio 开发者终端中用 `python` 代替 `python3`。

```sh
python3 -B scripts/nativebit.py new "../Explorer" --template explorer
python3 -B scripts/nativebit.py check "../Explorer"
python3 -B scripts/nativebit.py run "../Explorer" --open README.mbt.md --open LICENSE
python3 -B scripts/nativebit.py run "../Explorer" --target web
```

桌面窗口关闭后可继续运行 Web 命令。省略 `--open` 可查看 10 万行的 `session.log` 和另外两个示例文件。浏览器中点击 **Open files** 或把文件拖入页面。网页只在本地读取内容。

- 用 **File** 查看当前文件。按左右键折叠或展开 Workspace，按上下键移动，按 Enter 选文件。宽度小于 800 pt 或高度小于 470 pt 时，底栏的 **Next file** 替代侧栏。
- 在 **Search files** 输入查询，完成组字后按 Enter。**Matches** 对所有文件执行区分大小写的子串搜索。按行号、文件名或正文列标题排序，再按一次反向。选中项跟随原文件和原行号。
- 表格获得焦点后，方向键和翻页键移动选择，Home 和 End 定位首尾行。右键行内任意位置打开菜单。**Copy line** 复制完整行内容，不带换行符。只有宿主确认写入后才会显示 **Copied**。浏览器可拒绝剪贴板访问。
- F2、F3、F4 分别切换 File、Matches、Settings。侧栏宽度可调至 164–360 pt，正文字号范围为 12–18 pt。Web 的 `nativebit.explorer.preferences` 只存主题和侧栏宽度。存储不可用时仍可使用，恢复偏好前首帧可能短暂显示默认主题。

## 6.0 组件

| 接口 | 使用方式和边界 |
|---|---|
| [grid](../base/grid.mbt) | 按行排列等宽列，末行保留空列位置。子内容裁剪到列宽 |
| [tree_view](../base/tree_view.mbt) | 应用提供完整先序数组、深度、非零唯一键和展开状态，处理 `tree_update` 返回的意图。适用于小树，未虚拟化 |
| [data_grid_view](../base/data_grid.mbt) | 表头与虚拟行共享列宽。稳定主键保存光标和单选项，应用负责排序与反查。按下后若该行已换键，松开不会选中另一项。支持整行右键回调 |
| [split_pane_view](../base/split_pane.mbt) | 水平分栏。可拖动分隔条，也可用方向、翻页、Home 和 End 键调整 |
| [slider_view](../base/slider.mbt) | 受控水平滑块。正步长时取范围内网格点，连续模式的方向键每次移动范围的 1% |
| [progress](../base/progress.mbt) | 输入 0–1，越界时限幅。通过 NBAX v4 的 Status 提供名称和整数百分比 |
| [image](../base/image.mbt) | 调用方管理 SurfaceRef、解码与上传。指定点尺寸，支持拉伸与左上角 1:1，加载和失败时保留占位。可提供替代文本或隐藏装饰图 |

[拖动](../element/drag.mbt)按主指针序列匹配。Down 依据最近一次已接受帧的命中矩形，同时核对当前绑定是否仍可交互。离开原矩形后仍能移动。Esc、捕获失效或控件被禁用时结束拖动并回滚。Web 触摸手势仍可能被识别为滚动，触屏拖动待实机验证。

辅助技术复用现有协议。树使用 ListBox 和 ListOption，展开状态通过按钮名称表达。表格使用 List 与 Row，应用可在行名中标明选择。分隔条和滑块用可聚焦 Group 的名称报告值。树深度、专用滑块调整动作和表格单元格导航还需扩展协议。

## 6.1 工具和宿主消息

[保存后重启](dev-restart.md)以独立进程运行项目。编译失败后修正并保存即可再试。每次启动重建应用状态。用[打包命令](package-app.md)生成本机的 Release 应用或静态网站，目标目录必须是新的。

```sh
python3 -B scripts/dev_nativebit.py "../Explorer" --target web
# 按 Ctrl+C 停止，再执行打包
python3 -B scripts/package_app.py "../Explorer" --target web --out-dir "../Explorer-site"
```

[WebDriver::post_message](../platform/web/driver.mbt) 接收异步回调。投递成功后由宿主唤醒。每一步先处理已显示内容收到的输入，再按顺序提交应用消息，最后渲染。即使文件在一次点击与下一帧之间读完，复制仍使用点击时的行。卸载会话时丢弃待处理消息。该接口用于 UI 线程投递，当前没有跨平台后台任务调度器。

## 6.2 文件合同

- 一批最多 8 个普通文件，原始字节总计最多 8 MiB，每个文件至多 120,000 行。只接受无 NUL 的有效 UTF-8，去掉开头的 BOM。行数按 LF 数加一计算，末尾换行保留空行。显示可截短长行，搜索和复制使用原文。
- [桌面入口](../templates/explorer/desktop/)启动时同步读入，按参数次序交给应用。打开后核对文件类型和初始长度。读取时文件增长或截短均会拒绝该批。没有目录遍历、持续跟踪文件更新或写回功能。
- [Web 导入器](../templates/explorer/web/files.mjs.in)异步逐个读取文件，按文件数报告进度。选择新批次会中止旧批次，**Cancel import** 取消本批。读取、解码或校验失败保留旧文档。所有文件就绪后一次性换入，同时重建工作区视图。按住旧行或复制按钮时若文档被替换，随后松开不会作用到新文件。视图只挂载可见行和少量预读行，原文仍在内存，搜索和排序在应用线程执行。

## 本地构建记录

2026-12-13，MoonBit `0.1.20261207`，macOS arm64。用 `package_app.py` 生成四套 Release 产物。Web 按实际部署文件求和，gzip 逐文件使用级别 9。前三个站点各 9 个文件，Explorer 另有 `files.mjs`。原生列为应用包内的可执行文件大小。此工具链生成的 Explorer 最低系统版本是 macOS 27.0。

| 模板 | macOS 可执行文件 | Web 原始 | Web gzip |
|---|---:|---:|---:|
| Counter | 1,438,824 B | 485,102 B | 174,553 B |
| Gallery | 1,557,416 B | 527,360 B | 191,955 B |
| Logviewer | 1,499,384 B | 510,533 B | 184,883 B |
| Explorer | 1,625,656 B | 566,025 B | 205,759 B |

macOS 的 Explorer 应用包分别用示例和两份本地文件启动。首帧接受时分别有 200、86 个存活节点，关闭时在途提交均为零。[浏览器回放](../bench/web/verify_explorer.mjs)在 Chromium 和 WebKit 完成 DPR 2 下的 1060×720 → 390×600 → 1060×720、文件选择、拖放、排序、设置、复制及同帧替换。剪贴板使用可延迟确认的替身，取消测试控制读取时机。真实 Windows、Safari、读屏器和系统输入法仍按[设备手册](device-evidence.md)分别验收。
