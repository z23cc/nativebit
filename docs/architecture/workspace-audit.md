# 工作区审计记录

本轮以 `99e8c75` 为基线，覆盖 7 个 MoonBit 模块、66 个包。运行 `moon info` 后，SDK 的 34 份 `pkg.generated.mbti` 与基线一致。

## 资源释放

5 项新增回归测试在基线上失败，修复后在四个后端通过。

- 读取已销毁的 `Memo` 仍能取得缓存值，但不会重新订阅。见 [订阅测试](../../packages/nativebit/signal/graph_regression_test.mbt)。
- 最后一个作用域释放时，图会释放待执行队列的存储。延迟清理先取走当前批次，场景的最后一项绑定移除后也会释放相关引用。见 [销毁测试](../../packages/nativebit/signal/teardown_wbtest.mbt)。
- 同一队列中仍有其他任务时，取消的命令和回执也要释放对所有者的引用。见 [帧任务测试](../../packages/nativebit/signal_work/lifetime_wbtest.mbt)。

macOS 上用系统分配器和 `leaks --atExit` 对照同一段无窗口程序。程序创建 100 个独立的图，每次建立一个依赖、写入一次，交替执行刷新或直接销毁。两版的作用域和订阅计数都归零，但基线仍有 1,287 个泄漏块，共 76,032 字节。修复版测得 0 个泄漏块。此结果只覆盖该程序，窗口、GPU 和平台输入法资源需要单独验证。

## 模块和代码组织

检查器共用 [清单解析器](../../scripts/moon_manifest.py)。[边界回归测试](../../scripts/test_package_boundaries.py) 在临时目录修改工作区清单，覆盖共享包经辅助包引入宿主、遗漏四后端测试、白盒例外进入生产代码等情况。

弹簧引擎按求解、通道、求值、编码、提交和交互拆分，保留在同一 `engine` 包内。四后端的相关测试各通过 154 项。W2 在本机交错运行 24 轮，Signal 和 TSX 各接收 5,760 帧，原有两项 P95 门槛均通过。

## 桌面宿主与渲染协议

以 `c739080` 为基线，按职责拆分 [macOS](../../packages/nativebit/platform/macos/)、[Windows](../../packages/nativebit/platform/windows/core/) 和 [NBEX](../../packages/nativebit/engine/packet_ext.mbt)。三个包的导入路径和公开签名保持不变。

两端的 `host.mbt` 保留应用上下文、协议协商和提交结果转换。其余文件按功能放置原生声明和 MoonBit 封装，排查跨平台差异时可对照同名文件。

| 关注点 | 文件 |
| --- | --- |
| 窗口创建、帧请求与提交 | `host_window.mbt` |
| 事件队列、命令和焦点屏障 | `host_dispatch.mbt` |
| 输入法、剪贴板与文字排版 | `host_input.mbt`、`host_text.mbt` |
| 文件对话框、无障碍与平台交互 | `host_shell.mbt` |
| 图标、共享表面与离屏目标 | `host_icons.mbt`、`host_surfaces.mbt`、`host_offscreen.mbt` |
| macOS 呈现与 GPU 计时 | `host_stats.mbt` |
| 跨包测试和无窗口探针 | `host_test_hooks.mbt` |

NBEX 的常量、编解码和校验留在 `packet_ext.mbt`，供 [C 与 MoonBit 协议检查](../../scripts/check_wire_abi_parity.py) 读取。排查绘制与输入不一致时，先查 [帧编码](../../packages/nativebit/engine/packet_ext_encode.mbt) 生成的候选裁剪数据，再查 [场景状态](../../packages/nativebit/engine/packet_ext_scene.mbt) 在提交成功后保存的快照。最后核对 [命中测试](../../packages/nativebit/engine/packet_ext_hit.mbt) 和 [指针与滚动处理](../../packages/nativebit/engine/packet_ext_input.mbt)。

### 测试接口的调用方

- [macOS 的 5 个接口](../../packages/nativebit/platform/macos/host_test_hooks.mbt) 都由 [Metal 测试](../../packages/nativebit/platform/macos/metal_tests/host_gates_wbtest.mbt) 使用。工作台的多窗口测试也会注入示例事件。
- [Windows 的 10 个接口](../../packages/nativebit/platform/windows/core/host_test_hooks.mbt) 中，6 个有 MoonBit 调用方。除工作台、基准和最小示例外，还要检查 [Windows 专用白盒测试](../../packages/nativebit/platform/windows/signal/signal_host_wbtest.mbt) 和 [Counter 模板](../../templates/counter/windows/probe.mbt.in)。仅在 macOS 上查语言服务引用会漏掉条件编译和模板。
- 在 NativeBit、op_binding 和 Webbit 的本地源码中，未找到 `test_idle_pump_count`、`test_set_origin_px`、`test_set_next_submit_retry`、`test_push_files_dropped` 的 MoonBit 调用方。对应原生入口仍有 [C++ 测试](../../platform/windows/native/tests/test_win_shell_tsf_uia.cpp)。无法排除第三方调用，本次保留这 4 个封装。

Windows 真机输入、Safari 输入法和屏幕阅读器仍需交互验收。
