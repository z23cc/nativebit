# P4.0c iOS-P1 探针报告：MoonBit Runtime 双 Slice 封装 + 最小 UIKit App

> 对应 `docs/phase4-spec.md` §2.3 第 3 条（iOS-P1）、§4.2 准入门禁 (1)(2)、§6.1 第 4 条、§6.2 P-IOS-1。
> 分支 `feat/p40c-ios-probe`。本机：Apple M5 Max，Xcode 27.2 (27B52)，Apple clang 21.0.0，
> `iPhoneOS27.2.sdk` / `iPhoneSimulator27.2.sdk`。**本机无 iOS Simulator runtime，无真机**。

## 结论

**准入证据 (1) Go：双 slice 真实链接已在本机跑通。** (2) Simulator 启动与 Metal 可用性**仍待 CI 实跑**，脚本已就绪。(3) 真机 `UITextInput` / 120Hz 本探针不覆盖。

| 项 | 结果 | 证据级别 |
|---|---|---|
| MoonBit 真实核心（`@engine`+`@element`+`@base`+`@wb_app`）→ iOS device / simulator 静态库 | 通过：11/11 对象分别标 `IOS` / `IOSSIMULATOR`，0 个 `MACOS` | 本机实测 |
| `.xcframework`（`ios-arm64` + `ios-arm64-simulator`） | 通过，内含归档与已验证 slice 逐字节一致 | 本机实测 |
| 最小 UIKit + `CAMetalLayer` `.app`（device + simulator） | 链接通过；`minos 17.0 / sdk 27.2`；`otool -L` 仅含 iOS 系统框架，0 AppKit | 本机实测 |
| 端到端链路（WorkbenchApp → CoreText → 共享 Metal 离屏 → `Accepted` → 像素） | 通过 | **Mac Catalyst 宿主冒烟**（真实 UIKit，跑在 macOS 上，不等于 iOS） |
| iOS Simulator 启动 + `--selftest` + `MTLCreateSystemDefaultDevice()` | 未验证（本机无 runtime） | 待 `macos-latest` 跑 `--run-sim --require-sim` |
| 真机安装 / 运行 | 未验证（无签名身份与设备，device `.app` 只做了 ad-hoc 签名） | — |

## 1. 构建方式（`scripts/build_ios_probe.py`）

1. **取 MoonBit 生成 C**：`examples/ios_probe` 声明 `pkgtype(kind: "foreign_library")`，导出函数用 `#export_name` 标注。`moon build --target native --release --deny-warn --output-json` 返回 artifact 路径，同目录下恰好一个整程序 C 文件 `ios_probe.c`（9,779,679 B / 210,044 行），脚本断言只有这一个，并检查 4 个导出符号都在。**moon 自带的 `ios_probe.a` 不使用**：其中有预编译的 macOS `libmoonbitrun.o`（mimalloc）、`moonbit_simdutf.o`、`simdutf.o`，这正是 §6.1 第 4 条所述链接被拒的根源。
2. **编译参数**：沿用 moon 自身的 `-fwrapv -fno-strict-aliasing -ffp-contract=off -Wno-unused-value -O2`，去掉 `-DMOONBIT_USE_SIMDUTF`，分配器从 `MOONBIT_ALLOCATOR_MIMALLOC` 改为 `MOONBIT_ALLOCATOR_SYSTEM`（mimalloc 只有 macOS 预编译对象，没有源码）。生成 C 与 runtime C 必须用同一个分配器宏，否则 `moonbit_malloc` 实现会不一致。
3. **运行时 C**：只需要 `runtime.c`、`utf.c`（纯 C 标量路径）、`backtrace.c`，外加补丁后的 `env.c`。链接器没有要求其他 runtime 文件（`fs.c`、`thread_pool.c` 等都不需要）。
4. **共享层与宿主**：`platform/apple/native/*.m` 与 `platform/ios_probe/*.m` / `.c` 都用 `-fobjc-arc -Wall -Wextra -Werror -O2` 编译；生成 C 与 runtime C 不加 `-Werror`，但实测 **0 条警告**。
5. **目标三元组**：`arm64-apple-ios17.0`、`arm64-apple-ios17.0-simulator`，SDK clang 通过 `xcrun -sdk iphoneos|iphonesimulator clang` 调用。

### 运行时初始化与 C ABI

- 生成 C 定义了 `void moonbit_init(void)`（内部调用 `moonbit_runtime_init(0, 0)` 并初始化全局量），没有构造函数，也没有 `main`。宿主在第一次调用导出函数前，通过 `dispatch_once` 调用它一次。
- 导出函数只用标量（`Int64`/`Float`/`UInt64`/`Int32`）：`nb_ios_probe_abi_version`、`nb_ios_probe_run_workbench`、`nb_ios_probe_stat`。帧字节反向走 `#borrow` extern `nb_ios_probe_host_submit(frame_index, base, len, sidecar, len)`，ObjC 侧复制后调用 `nb_host_offscreen_submit_ext`，把真实的 `NB_SUBMIT_*` 返回给 `Runtime`。
- `examples/ios_probe` 内含 iOS 用的 `TextLayoutPort` / `IconPort`（直接调用 `nb_host_shape_*` / `nb_host_register_sf_symbol`，与 macOS shaper 同一合同）。因此包内的 `shape_id` / `icon_id` 能在同一个 app handle 的 Metal 图集中解析，提交结果是 `Accepted`，不会退化成 `NeedReshape`。
- 启动期能力协商：`rt.set_host_caps(nb_host_app_caps)`、`set_shell_caps(nb_host_shell_caps)`、`set_primary_mod(nb_host_primary_mod)`。iOS 外壳能力位 `0x7E0` = TOUCH_DIRECT | SOFT_KEYBOARD | SAFE_AREA_INSETS | SF_SYMBOLS | SYNC_CLIPBOARD | RELIABLE_AX_DETECTION；`primary_mod = NB_MOD_META`。不协商 render caps 时，SF Symbol 会退化成实心方块（实测确认过），所以这一步是必需的。

## 2. `env.c` 补丁锁定（`platform/ios_probe/env_c_patch.json`）

| 字段 | 值 |
|---|---|
| moon | `moon 0.1.20261207 (454d7df 2026-12-07)`；moonc `v1.0.0-rc2+ca74ebe6d` |
| 源 `~/.moon/lib/runtime/env.c` SHA-256 | `eaabe51dac5ce47e78c8f2196f172560f1ae701e13037ba87ff94e0ca5ff342e` |
| 补丁后 SHA-256 | `6b64d3fa7ae6505a0af23a6a84eaa4800cb977599bf879bc7cba794acace2cad` |
| 编辑 | 共 4 处字面替换：删除 `#include <sys/random.h>`（iOS SDK 没有该头文件，spec 未提到，实测发现）；在 `__APPLE__` 段加 `#include <Security/SecRandom.h>`；两处 `getentropy(buf + i, chunk) != 0` 改为 `SecRandomCopyBytes(kSecRandomDefault, chunk, buf + i) != errSecSuccess` |

- 只修改 `_build/ios_probe/runtime/env.c` 副本，`~/.moon` 不动。顺序：先校验源文件哈希，再按锚点计数替换，然后断言补丁后不再出现 `getentropy` 和 `<sys/random.h>`，最后校验补丁后的哈希。`moon version` 与锁文件不一致时直接失败。
- `runtime.c` / `utf.c` / `backtrace.c` 的哈希也记录在锁文件中，漂移时打 `WARN`。
- **淘汰路径**：moon 发布官方 iOS runtime slice，或上游 `env.c` 为 `TARGET_OS_IPHONE` 加上 getentropy / `<sys/random.h>` 守卫后，删除 `env_c_patch.json` 和脚本中的 `patch_env_c` 步骤。责任人：iOS 线（P4.4）维护者。每次升级 moon 都会触发锁失败，届时必须重新验证。

## 3. 双 slice 实测数据

| | iphoneos (`IOS`) | iphonesimulator (`IOSSIMULATOR`) |
|---|---|---|
| `libnb_ios_probe.a` 成员 | 11（vtool 11/11 `IOS`，0 `MACOS`；`otool -l` 均含 `LC_BUILD_VERSION`、无 `LC_VERSION_MIN_MACOSX`） | 11（11/11 `IOSSIMULATOR`，0 `MACOS`） |
| 静态库大小 | 1,425,744 B | 1,419,992 B |
| 对象体积：MoonBit 生成 C | 1,064,288 B | 1,060,464 B |
| 对象体积：runtime C（4 个） | 47,912 B | 48,536 B |
| 对象体积：`platform/apple/native`（3 个） | 276,392 B | 274,000 B |
| 对象体积：iOS 宿主（3 个） | 19,552 B | 19,544 B |
| App 可执行文件（`-dead_strip`） | 1,018,688 B（`__TEXT` 819,200 B） | 1,009,680 B（`__TEXT` 802,816 B） |
| `strip -x` 后 | 890,728 B | 881,320 B |
| `.app` 目录 | 1,012 KiB | 996 KiB |
| `vtool` | `platform IOS, minos 17.0, sdk 27.2` | `platform IOSSIMULATOR, minos 17.0, sdk 27.2` |
| 并行编译耗时 | 5.2 s | 5.3 s |

归档成员：`moon-ios_probe.o`、`rt-{runtime,utf,backtrace,env}.o`、`apple-nb_apple_{context,metal,text_atlas}.o`、`probe-nb_ios_probe_{selftest,hooks_ios,shell_caps}.o`。

两个 slice 的 `otool -L` 相同，全部在白名单内：UIKit、Foundation、CoreFoundation、Metal、QuartzCore、CoreText、CoreGraphics、ImageIO、Security、`libobjc.A.dylib`、`libSystem.B.dylib`，**0 AppKit**。白名单外的任何依赖都会让脚本失败。

## 4. 端到端自测（`--selftest`）与 Mac Catalyst 宿主冒烟

`nb_ios_probe_selftest_main()` 不依赖 UIKit。在 `main()` 进入 `UIApplicationMain` 之前，遇到 `--selftest`、`NB_IOS_PROBE_SELFTEST=1` 或 `SIMCTL_CHILD_NB_IOS_PROBE_SELFTEST=1` 时执行，依次检查：

1. `moonbit_init` → `abi == 1` → `nb_host_protocol_versions` 全部为 1。
2. `MTLCreateSystemDefaultDevice()`：结果如实打印 `METAL_DEVICE=<name|nil>`；为 nil 时跳过 GPU 阶段，不崩溃。
3. `nb_host_shape_paragraph`：用 CoreText 排版中英文加 emoji 并换行，要求至少 2 行。
4. `nb_ios_probe_run_workbench`：真实 `WorkbenchApp` 先出首帧，再经 `update` 执行 `ToggleTheme`，出第二帧。检查 NBFP v1 头（magic、version、`total_bytes`、viewport）、NBEX v1 头、能力协商往返结果。
5. 第二帧提交时检验后台 GPU 闸门：`allowed=0` 时必须返回 `RETRY`；恢复 `allowed=1` 后的真实提交必须 `ACCEPTED`；最后 in-flight 计数要排空到 0。
6. 回读 sRGB RGBA：要求墨迹像素不少于 1000，并给出 FNV 哈希。
7. iOS / Catalyst 上额外检查：`sparkles` 必须经 `UIImage systemImageNamed:` 解析成功；`arrow.up` 光栅化后最宽的墨迹行必须在上半部（用来校验 UIKit CTM 翻转是否正确）；NBEX sidecar 不能为空（图标 quad）。

自测视口为 iPad Pro 11" 横屏 1194×834 pt @2x。手机宽度下，工作台标题栏的 flex 留白区宽度会变成 0，SF Symbol 被裁掉，图标 quad 也就测不到。

**Mac Catalyst 宿主冒烟实测**：用相同的库源码（含真实 UIKit SF Symbol 钩子），目标 `arm64-apple-ios17.0-macabi`，`vtool platform MACCATALYST`。它是 UIKit-on-macOS 证据，**不是 iOS 证据**。

```
IOS_PROBE_SELFTEST_OK platform=maccatalyst-host-smoke METAL_DEVICE=Apple_M5_Max metal_available=1 abi=1
proto=1,1,1,1,1,1 render_caps=0x7 shell_caps=0x7E0 primary_mod=0x8 coretext_lines=3 frames=2 accepted=2
nbfp_bytes=12224 quads=57 cmds=266 nbex_bytes=224 shapes=68 sf_symbols=1
sf_raster=upright(widest_row=27/64,ink=700) rows=100000 dark_after=0 moonbit_ms=71.81
offscreen=2388x1668 ink=453850 rgba_fnv=90e270468cc2d24f gate_blocked=RETRY gate_resumed=ACCEPTED in_flight=0
```

**nil Metal 分支**（同一个 Catalyst 二进制，设置测试专用环境变量 `NB_IOS_PROBE_FORCE_NO_METAL=1`）：

```
IOS_PROBE_SELFTEST_OK platform=maccatalyst-host-smoke METAL_DEVICE=nil(forced) metal_available=0 abi=1
proto=1,1,1,1,1,1 render_caps=0x7 shell_caps=0x7E0 primary_mod=0x8 coretext_lines=3 frames=2 accepted=0
nbfp_bytes=12224 quads=57 cmds=266 nbex_bytes=224 shapes=68 sf_symbols=1
sf_raster=upright(widest_row=27/64,ink=700) rows=100000 dark_after=0 moonbit_ms=31.94
offscreen=skipped(METAL_DEVICE=nil) last_submit=1
```

强制模式只去掉了离屏目标，因此每次提交都返回 `RETRY`，`Runtime` 走 Retry 路径，但仍然产出两帧有效的 NBFP v1 包。共享上下文本身仍持有真实 device，所以这里 `render_caps=0x7`。按代码阅读，真正 device 为 nil 时：`NbAppContext` 和 `NbResourceDomain` 照常创建（`nb_apple_context.m:148-152`），CoreText 排版与 SF Symbol 注册只依赖 domain、不依赖 device，因此照常工作；`nb_host_app_caps` 返回 `NB_CAP_NONE`。自测已把 render caps 往返、`sf_symbols ≥ 1`、NBEX 非空这三项断言限定为仅在 `metal == 1` 时检查。构建脚本每次都会把上面两个模式各跑一遍。

截图保存在 `_build/ios_probe/host_smoke/workbench_host_smoke.png`。已人工核对：浅色主题工作台、100k 行 VirtualList、中文多行编辑器、标题栏 `sparkles` 图标方向正确。

## 5. `--run-sim`（交给 CI）

- `python3 scripts/build_ios_probe.py --run-sim`：本机输出 `IOS_PROBE_SIM_SKIPPED reason="no available iOS simulator runtime/iPhone device ..."`，退出码 0。加上 `--require-sim` 后退出码 1（已实测）。
- 有 runtime 时的流程：选一台已启动或最新 runtime 上的 iPhone → `simctl boot` + `bootstatus -b` → `simctl install` → `get_app_container` → `simctl spawn <udid> <exe> --selftest`，要求输出 `IOS_PROBE_SELFTEST_OK` 并记录真实的 `METAL_DEVICE`。之后执行 `simctl launch` 启动 UIKit App，8 秒后检查进程仍存活并截图到 `_build/ios_probe/iphonesimulator/ui_launch.png`。
- CI 接入（本线未改 `stable_check.yml`）：`macos-latest` 上执行 `python3 scripts/build_ios_probe.py --run-sim --require-sim`。**前提**：CI 的 moon 必须锁定为 `0.1.20261207`，否则 `env.c` 哈希锁会失败。这是有意为之。

## 6. 未验证项与风险

- **Simulator 未实跑**：`--selftest` 与 UIKit 启动在 iOS Simulator 上的行为、`macos-latest` 虚拟化环境下 `MTLCreateSystemDefaultDevice()` 是否为 nil，都要等 CI。为 nil 时自测会走 `offscreen=skipped(METAL_DEVICE=nil)` 分支，仍输出 OK，但不会有像素证据。该分支已在本机用强制模式跑过（见 §4）；真正 device 为 nil 的情形只经过代码阅读核对。
- **UI 模式未运行**：`UIWindowScene` → `CAMetalLayer` 路径只验证了编译和链接。该路径是一次性离屏渲染 → RGBA 回读 → `replaceRegion` 写入 drawable，用于验证宿主拼装，不是 P4.4 的生产呈现路径；P4.4 需要直接渲染到 drawable，并接上 `CADisplayLink`。
- **真机**：没有签名身份和描述文件，device `.app` 只做了 ad-hoc 签名，不可安装。`UITextInput` 组字和 120Hz 属于准入证据 (3)，本探针不覆盖。
- **分配器偏差**：iOS 用系统 malloc，没有用 mimalloc，性能与 macOS 不可直接比较。若 P4.4 要用 mimalloc，需要上游提供源码或 iOS 对象。
- **代码复用**：`examples/ios_probe/ports.mbt` 中的 shaper / icon port 与 `platform/macos/host.mbt` 同构，有重复。P4.4 应把它们抽成 Apple 共享 MoonBit 包，而不是继续复制。
- `platform/apple/native/` **未改动**，零 AppKit 门禁仍为绿。
