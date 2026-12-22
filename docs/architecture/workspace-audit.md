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

弹簧引擎按求解、通道、求值、编码、提交和交互拆分，保留在同一 `engine` 包内。四后端的引擎测试各通过 154 项。W2 在本机交错运行 24 轮，Signal 和 TSX 各接收 5,760 帧，原有两项 P95 门槛均通过。

## 后续检查

- macOS 和 Windows 宿主的公开接口里分别有 5 个和 10 个带测试命名的函数。迁移前先核对跨包和外部调用方，本轮保持接口不变。
- 后续整理大文件时优先检查两个平台的 `host.mbt` 和 `engine/packet_ext.mbt`，分别按宿主职责和协议边界拆分。
- Windows 真机输入、Safari 输入法和屏幕阅读器仍需交互验收。Playwright WebKit 的结果只覆盖自动化用例。
