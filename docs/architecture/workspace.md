# NativeBit 的 MoonBit 工作区

从仓库根目录运行 Moon 命令。[moon.work](../../moon.work) 负责本地模块协作，每个模块用自己的 `moon.mod` 声明依赖，每个包用 `moon.pkg` 声明导入。SDK 的 [moon.mod](../../moon.mod) 保留在根目录，`source` 指向 `packages/nativebit`。这样现有应用仍能把 `../nativebit` 放入自己的工作区。

## 新代码放在哪里

| 源码位置 | 模块 | 可依赖的本地模块 |
| --- | --- | --- |
| [packages/nativebit](../../packages/nativebit/) | `z23cc/nativebit` | 无 |
| [packages/runtime](../../packages/runtime/) | `z23cc/nativebit_runtime` | SDK |
| [apps](../../apps/) | `z23cc/nativebit_apps` | SDK |
| [examples](../../examples/) | `z23cc/nativebit_examples` | SDK |
| [bench](../../bench/) | `z23cc/nativebit_benchmarks` | SDK、可选运行时 |
| [experiments](../../experiments/) | `z23cc/nativebit_experiments` | SDK、应用 |
| [tests](../../tests/) | `z23cc/nativebit_tests` | SDK、示例 |

- 引擎、Signal、控件和平台绑定共享 SDK 版本。细分功能时优先在 SDK 内建包，保留公开导入路径。包内测试与实现放在一起，涉及示例的回放测试放在 `tests/replay`，避免 SDK 反向依赖示例。
- [platform](../../platform/) 存放独立编译的原生宿主、浏览器 JavaScript 和共享协议头。MoonBit 绑定及由 `native-stub` 直接编译的 C 文件跟随 [SDK 平台包](../../packages/nativebit/platform/)。
- 桌面宿主通过 [内部绑定](../../packages/nativebit/platform/internal/bindings/) 共用原生协议的编解码和缓冲区管理。macOS 和 Windows 各自保留公开类型和资源生命周期，Linux 复用 Windows 核心绑定。
- 完整应用和模板引用的共享界面放在 `apps`。最小使用示例放在 `examples`。设备可行性验证放在 `experiments`，基准程序和测量脚本统一放在 `bench`。
- [templates](../../templates/) 存放项目生成模板，[scripts](../../scripts/) 是构建、验证和 SDK 命令入口，[tools](../../tools/) 存放独立工具。

## 从原目录迁移

普通 SDK 调用方继续使用 `z23cc/nativebit/engine`、`z23cc/nativebit/signal` 和 `z23cc/nativebit/widgets`。脚本中的源码路径要增加 `packages/nativebit/` 前缀。按包名筛选测试时使用完整导入名。

| 原位置 | 新位置 | 新导入名示例 |
| --- | --- | --- |
| `examples/workbench_app` | `apps/workbench_app` | `z23cc/nativebit_apps/workbench_app` |
| `examples/signal_min` | `examples/signal_min` | `z23cc/nativebit_examples/signal_min` |
| `examples/bench_gate` | `bench/bench_gate` | `z23cc/nativebit_benchmarks/bench_gate` |
| `examples/ios_probe` | `experiments/ios_probe` | `z23cc/nativebit_experiments/ios_probe` |
| `signal/regression` | `tests/regression` | `z23cc/nativebit_tests/regression` |
| `js_runtime/quickjs` | `packages/runtime/quickjs` | `z23cc/nativebit_runtime/quickjs` |

直接使用 QuickJS 的项目需要在自己的 `moon.work` 中同时加入 SDK 根目录和 `packages/runtime`，在 `moon.mod` 中声明 `z23cc/nativebit_runtime@0.1.0`，再更新 `moon.pkg`。生成的 Signal 应用只需要 SDK。分发源码 SDK 用 `python3 -B scripts/package_sdk.py`，归档会排除仓库的 `moon.work`。

## 验证边界

```sh
python3 -B scripts/check_package_boundaries.py
python3 -B scripts/check_js_runtime_isolation.py
python3 -B scripts/test_package_boundaries.py
moon check --target all --deny-warn
moon test --target all tests/replay tests/regression
moon test --target all -p z23cc/nativebit
```

本地依赖的版本须与对应模块的 `moon.mod` 一致。SDK 换版时同步更新六个工作区使用方和 `templates/counter/moon.mod.in` 的 SDK 依赖。模板中应用自身的版本独立维护。

新增模块时同步修改工作区、模块清单和 [模块映射](../../scripts/repo_layout.py)。新增 SDK 包时按以下规则选择位置和检查范围。

- 跨平台代码放在 `packages/nativebit` 下，并把包路径加入 [`PURE_PACKAGES`](../../scripts/check_core_semantic_purity.py)。这份清单同时决定 CI 测试范围和依赖检查范围。其中每个包的本地依赖也必须在清单内，且不能用 `supported_targets` 跳过某个后端。
- 平台专用绑定放在 `packages/nativebit/platform` 下。共享层需要宿主能力时，在共享层定义接口，由宿主提供实现。
- 模块边界检查包括黑盒和白盒测试导入。QuickJS 隔离检查只沿生产导入追踪依赖，另行检查 `libnb_qjs.a` 的链接声明。修改导入解析或依赖规则后，运行上面的三个 Python 命令。

生成物按完整包名放在工作区的 `_build` 下，构建工具优先读取 `moon build --output-json`，需要从源码目录换算包名时使用 `package_id`。平台链接、四后端测试和模板验收见 [构建命令](../../docs/development.md#commands)。本轮的检查结果和待办见 [工作区审计记录](workspace-audit.md)。
