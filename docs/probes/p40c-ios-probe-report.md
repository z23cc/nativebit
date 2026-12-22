# P4.0c iOS-P1 探针报告：MoonBit Runtime 双 Slice 封装 + 最小 UIKit App

> 对应 `docs/phase4-spec.md` §2.3 第 3 条（iOS-P1）、§4.2 准入门禁 (1)(2)、§6.1、§6.2。
> 以下环境与 §1–5 记录最初的离屏验证。直接渲染与真机要求见 [§6](#6-直接渲染探针与未验证项)。
> - **本机**：Apple M5 Max，Xcode 27.2 (27B52)，Apple clang 21.0.0，`iPhoneOS27.2.sdk` / `iPhoneSimulator27.2.sdk`（本机无 Simulator runtime）。
> - **GitHub Actions `macos-latest`**（Run `48821558544` / Job `150111487942`，`.github/workflows/phase4_probes.yml`）：Xcode 26.6 (17F113)，Apple clang 21.0.0，`iPhoneOS26.5.sdk` / `iPhoneSimulator26.5.sdk`，`iPhone 17 Pro / iOS 26.5` Simulator。**尚无签名真机实测**。

当前真机复测请从[签名设备步骤](#74-真机复测入口)开始，按[设备证据手册](../device-evidence.md#ios)归档同一会话的 JSONL。桌面和 Web 的 SDK 快照验证不能替代 iOS 组字与显示回调记录。

## 结论

[`94f6598` 的 Simulator CI](https://github.com/z23cc/nativebit/actions/runs/48994700840/job/150697061757) 通过 `python3 scripts/build_ios_probe.py --run-sim --require-sim`。设备和模拟器各 11 个对象平台正确。UIKit 应用在模拟器启动 8 秒后仍在运行，并输出 `IOS_PROBE_SIM_DRAWABLE_OK`。真机包只验证了构建。签名、滚动组字与 120 Hz 回调的验证步骤见 [Phase 4 §6.3](../phase4-spec.md#63-下一轮验证顺序)。

**准入证据 (1) 与 (2) 均已 Go**：双 slice 真实链接已在本机与 `macos-latest` 跑通；固定 CI runner 上的真实 iOS Simulator 启动、`--selftest`、`MTLCreateSystemDefaultDevice()`（`Apple_iOS_simulator_GPU`）与 UIKit App 8s 保活已获实跑证据。(3) 真机 `UITextInput` / 120Hz 已有采样页，尚无设备实测。

| 项 | 结果 | 证据级别 |
|---|---|---|
| MoonBit 真实核心（`engine`+`element`+`base`+`workbench_app`）→ iOS device / simulator 静态库 | 通过：11/11 对象分别标 `IOS` / `IOSSIMULATOR`，0 个 `MACOS` | 本机实测 + `macos-latest` CI 实测 |
| `.xcframework`（`ios-arm64` + `ios-arm64-simulator`） | 通过，内含归档与已验证 slice 逐字节一致 | 本机实测 + `macos-latest` CI 实测 |
| 最小 UIKit + `CAMetalLayer` `.app`（device + simulator） | 链接通过；`minos 17.0`；`otool -L` 仅含 iOS 系统框架，0 AppKit | 本机实测 + `macos-latest` CI 实测 |
| 端到端链路（Mac Catalyst 正常 + 强制 `METAL_DEVICE=nil` 降级） | 通过 | Mac Catalyst 宿主冒烟（本机 M5 Max + `macos-latest`） |
| iOS Simulator 启动 + `--selftest` + `MTLCreateSystemDefaultDevice()` + UIKit 保活 | **通过**：`iPhone 17 Pro / iOS 26.5`，`METAL_DEVICE=Apple_iOS_simulator_GPU`，2 帧 `Accepted`（`2388x1668`，`ink=454243`），后台 GPU 闸门 `RETRY → ACCEPTED`（`in_flight=0`），`simctl launch` 8s 存活 | **GitHub `macos-latest` CI 实跑**（Run `48821558544` / Job `150111487942`） |
| 真机安装 / 运行 | 未验证（无签名身份与设备，device `.app` 只做了 ad-hoc 签名） | — |

## 1. 构建方式（`scripts/build_ios_probe.py`）

1. **取 MoonBit 生成 C**：`experiments/ios_probe` 声明 `pkgtype(kind: "foreign_library")`，导出函数用 `#export_name` 标注。`moon build --target native --release --deny-warn --output-json` 返回 artifact 路径，同目录下恰好一个整程序 C 文件 `ios_probe.c`（9,779,679 B / 210,044 行），脚本断言只有这一个，并检查 4 个导出符号都在。**moon 自带的 `ios_probe.a` 不使用**：其中有预编译的 macOS `libmoonbitrun.o`（mimalloc）、`moonbit_simdutf.o`、`simdutf.o`，这正是 §6.1 第 4 条所述链接被拒的根源。
2. **编译参数**：沿用 moon 自身的 `-fwrapv -fno-strict-aliasing -ffp-contract=off -Wno-unused-value -O2`，去掉 `-DMOONBIT_USE_SIMDUTF`，分配器从 `MOONBIT_ALLOCATOR_MIMALLOC` 改为 `MOONBIT_ALLOCATOR_SYSTEM`（mimalloc 只有 macOS 预编译对象，没有源码）。生成 C 与 runtime C 必须用同一个分配器宏，否则 `moonbit_malloc` 实现会不一致。
3. **运行时 C**：只需要 `runtime.c`、`utf.c`（纯 C 标量路径）、`backtrace.c`，外加补丁后的 `env.c`。链接器没有要求其他 runtime 文件（`fs.c`、`thread_pool.c` 等都不需要）。
4. **共享层与宿主**：`platform/apple/native/*.m` 与 `platform/ios_probe/*.m` / `.c` 都用 `-fobjc-arc -Wall -Wextra -Werror -O2` 编译；生成 C 与 runtime C 不加 `-Werror`，但实测 **0 条警告**。
5. **目标三元组**：`arm64-apple-ios17.0`、`arm64-apple-ios17.0-simulator`，SDK clang 通过 `xcrun -sdk iphoneos|iphonesimulator clang` 调用。

### 运行时初始化与 C ABI

- 生成 C 定义了 `void moonbit_init(void)`（内部调用 `moonbit_runtime_init(0, 0)` 并初始化全局量），没有构造函数，也没有 `main`。宿主在第一次调用导出函数前，通过 `dispatch_once` 调用它一次。
- 导出函数只用标量（`Int64`/`Float`/`UInt64`/`Int32`）：`nb_ios_probe_abi_version`、`nb_ios_probe_run_workbench`、`nb_ios_probe_stat`。帧字节反向走 `#borrow` extern `nb_ios_probe_host_submit(frame_index, base, len, sidecar, len)`，ObjC 在回调内同步提交，返回真实的 `NB_SUBMIT_*`。离屏自测调用 `nb_host_offscreen_submit_ext` 并留存包副本，界面直接提交到 drawable。
- `experiments/ios_probe` 内含 iOS 用的 `TextLayoutPort` / `IconPort`（直接调用 `nb_host_shape_*` / `nb_host_register_sf_symbol`，与 macOS shaper 同一合同）。因此包内的 `shape_id` / `icon_id` 能在同一个 app handle 的 Metal 图集中解析，提交结果是 `Accepted`，不会退化成 `NeedReshape`。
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

## 5. `--run-sim` 与 GitHub Actions `macos-latest` 实跑证据

- **本机无 runtime 回退**：`python3 scripts/build_ios_probe.py --run-sim` 输出 `IOS_PROBE_SIM_SKIPPED reason="no available iOS simulator runtime/iPhone device ..."`，退出码 0；加 `--require-sim` 退出码 1（均已实测）。
- **CI 独立接入**：已在 `.github/workflows/phase4_probes.yml` 的 `ios-probe` 任务接入 `python3 scripts/build_ios_probe.py --run-sim --require-sim`（独立于主线 `stable_check.yml`，避免上游 `moon` 升级触发 `env.c` 哈希锁时误伤 Wave 1 PR）。
- **GitHub Actions `macos-latest` 实跑输出**（Run `48821558544` / Job `150111487942`，commit `801c14d`，耗时 8m33s）：
  - 工具链：`moon 0.1.20261207 (454d7df 2026-12-07)`、`Xcode 26.6 (17F113)`、`iPhoneOS26.5.sdk` / `iPhoneSimulator26.5.sdk`。
  - 双 slice 产物：`iphoneos` 11/11 `IOS`（0 `MACOS`，`lib 1,429,328 B`，`app exe 1,018,512 B`，`strip -x 890,560 B`）；`iphonesimulator` 11/11 `IOSSIMULATOR`（0 `MACOS`，`lib 1,423,928 B`，`app exe 1,009,504 B`，`strip -x 881,160 B`）。
  - 真实 iOS Simulator（`iPhone 17 Pro / iOS 26.5`）自测与 UIKit 启动输出：

```
Simulator: iPhone 17 Pro / iOS 26.5 (EDC6EEC2-B004-4673-96EA-C5EA1FF59B25)
IOS_PROBE_INFO platform=iossimulator METAL_DEVICE=Apple_iOS_simulator_GPU
IOS_PROBE_SELFTEST_OK platform=iossimulator METAL_DEVICE=Apple_iOS_simulator_GPU metal_available=1 abi=1
proto=1,1,1,1,1,1 render_caps=0x7 shell_caps=0x7E0 primary_mod=0x8 coretext_lines=3 frames=2 accepted=2
nbfp_bytes=12224 quads=57 cmds=266 nbex_bytes=224 shapes=68 sf_symbols=1
sf_raster=upright(widest_row=26/64,ink=682) rows=100000 dark_after=0 moonbit_ms=1623.99
offscreen=2388x1668 ink=454243 rgba_fnv=9af9d1354663d526 gate_blocked=RETRY gate_resumed=ACCEPTED in_flight=0
IOS_PROBE_SIM_UI launch="dev.nativebit.iosprobe: 8543" running_after_8s=1 screenshot=_build/ios_probe/iphonesimulator/ui_launch.png
```

  - `MTLCreateSystemDefaultDevice()` 在 GitHub 托管 `macos-latest` 虚拟化 runner 上返回 `Apple_iOS_simulator_GPU`（`metal_available=1`），完整跑通 CoreText、真实 `WorkbenchApp` 两帧 `Accepted` 离屏 Metal 渲染、`sparkles`/`arrow.up` SF Symbol 正立光栅化、后台 GPU 提交闸门与 UIKit App 8 秒存活校验。

## 6. 直接渲染探针与未验证项

[UIKit 探针](../../platform/ios_probe/nb_ios_probe_app.m) 在布局尺寸或比例变化、重新进入前台时运行两帧工作台。使用共享设备、主资源域和 `BGRA8Unorm_sRGB`，先校验 NBFP/NBEX，再获取 drawable，调用带 GPU 提交闸门的 `nb_metal_submit_ext_to_texture`。移除了界面路径中的离屏回读、CPU 红蓝通道交换、`replaceRegion` 和第二条命令队列。离屏像素自测保持独立。

- Xcode 27.2 构建通过。设备与模拟器各 11/11 对象平台正确，剥离后分别为 892,552 B 和 883,144 B。
- Mac Catalyst 上独立 `CAMetalLayer`（390 × 664 pt，2×）在关闸时拒绝运行，开闸后输出 `IOS_PROBE_DRAWABLE_OK accepted=2 in_flight=0`。开启 `MTL_DEBUG_LAYER=1` 也通过。该结果证明提交和在途计数归零，无法证明屏幕实际显示时刻或 120 Hz。
- [新版 Simulator CI](https://github.com/z23cc/nativebit/actions/runs/48951411555/job/150559295223) 在 `d166935` 上通过。iPhone 17 Pro / iOS 26.5 的 UIKit 进程启动 8 秒后仍在运行，输出 `IOS_PROBE_SIM_DRAWABLE_OK`。该检查要求有 Metal 时出现正尺寸、`status=0` 的直接提交记录。上节旧的离屏回读记录单独保留。

- **真实 `METAL_DEVICE=nil` 路径**：在 `macos-latest` 上模拟器 GPU 可用（`Apple_iOS_simulator_GPU`），未自然触发 `nil` 分支；该分支通过 `NB_IOS_PROBE_FORCE_NO_METAL=1` 在本机与 `macos-latest` 的 Mac Catalyst 冒烟中实跑通过（见 §4），真正 device 为 `nil` 时的 `NbAppContext`/`nb_host_app_caps` 行为经代码核对确认。
- 正式宿主仍需接入按需 `CADisplayLink` 调度，在真机验证前后台切换与呈现。
- **真机（准入证据 3）**：没有签名身份和描述文件，device `.app` 只做了 ad-hoc 签名，不可安装。`IME / Hz` 页面只采集系统 `UITextView` 滚动期间的组字与刷新回调，门禁见 [§7](#7-phase-5-8-签名真机准入门禁)。仍需真机确认候选窗和最终选词，后续自绘输入也须独立验证。
- **分配器偏差**：iOS 用系统 malloc（`MOONBIT_ALLOCATOR_SYSTEM`），没有用 mimalloc，且 Simulator 跑在虚拟化环境中（`moonbit_ms=1623.99` 含软件/虚拟化开销），性能与 macOS 不可直接比较。若 P4.4 要用 mimalloc，需要上游提供源码或 iOS 对象。
- **代码复用**：`experiments/ios_probe/ports.mbt` 中的 shaper / icon port 与 `packages/nativebit/platform/macos/host.mbt` 同构，有重复。P4.4 应把它们抽成 Apple 共享 MoonBit 包，而不是继续复制。
- `platform/apple/native/` **未改动**，零 AppKit 门禁仍为绿。

## 7. Phase 5 §8 签名真机准入门禁

**状态：门禁未通过，尚无设备证据。** 下列工具链已在本机实测，真机采样待有签名身份和 120 Hz 设备后执行。

### 7.1 设备端记录

`IME / Hz` 页面（`nb_ios_probe_app.m`）只记录原始数据，判定统一由离线脚本完成。一次拖动到减速结束为一次运行，每次运行向 `Documents/ios_admission/<session>.jsonl` 追加一行，并在 stdout 输出 `IOS_ADMISSION_RUN <json>`。记录器为 [`nb_ios_admission.m`](../../platform/ios_probe/nb_ios_admission.m)，仅依赖 Foundation。

| 字段 | 内容 |
|---|---|
| `captured_at` | 本轮结束的 UTC 时间，回调间隔仍用单调时钟 |
| `ticks.timestamp` / `ticks.target` | 每次 `CADisplayLink` 回调的原始 `timestamp` 与 `targetTimestamp`，请求 60–120 Hz、首选 120 Hz |
| `composition` | 运行开始与结束时是否有 marked text，`checks` 与 `present` 计数，首次丢失的来源 |
| `observers` | 各来源的组字检查次数：tick、scroll、text、selection、keyboard、end |
| `scroll.max_displacement_pt` | 相对拖动起点的最大位移 |
| `start` / `end.conditions` | `maximumFramesPerSecond`、低电量模式、热状态 |
| `device` / `build` | `utsname.machine`、系统版本、`TARGET_OS_SIMULATOR`、iOS app on Mac、构建提交号、`env.c` 补丁后哈希 |
| `status` / `end_reason` | `completed`（`decelerated`、`drag_end`）或 `aborted`（`new_drag`、`resign_active`、`dismissed`）。中断的运行同样导出 |

构建脚本把 `NBBuildCommit` 和 `NBEnvCPatchedSHA256` 写入 `Info.plist`。`UIFileSharingEnabled` 允许从 Finder 或 `devicectl` 取出日志。

### 7.2 离线判定（`scripts/check_ios_admission.py`）

单次运行通过的条件：状态为 completed，位移大于零，开始、结束与每次观察者检查时组字都存在，由原始时间戳重算出至少 60 个间隔，其中 ≤1/110 秒的占比至少 80%，开始与结束时屏幕上限都不低于 120 Hz。任一间隔 ≤0 时该运行判为失败。完成原因须为 `drag_end` 或 `decelerated`。每个回调都须有配对的、更晚的目标时间戳，回调间隔仍只按 `timestamp` 计算。六类观察次数须为非负整数，总和与 `composition.checks` 相等，且至少有一次滚动、恰好一次结束观察。

门禁通过的条件：同一会话、物理 iPhone 或 iPad、记录完整，且连续三次运行通过。中断或失败的运行使连续计数归零。`run_index` 须从 1 起连续，时间窗不重叠，各运行的设备与构建记录一致。低电量模式与热状态为必填项，只记录不判定。回调率不代表呈现率。

```
python3 scripts/check_ios_admission.py <session>.jsonl --json-out verdict.json
# 输出 IOS_ADMISSION_PASS ...（退出码 0）或 IOS_ADMISSION_FAIL ...（退出码 1）
```

### 7.3 本机验证（2026-12-12，Xcode 27.2）

- `python3 scripts/build_ios_probe.py` 构建通过，`env.c` 锁校验通过。设备与模拟器各 12/12 对象平台正确，新增成员 `probe-nb_ios_admission.o`。剥离后可执行文件分别为 926,640 B 和 917,528 B，比 §6 增加约 34 KB。其中记录器目标文件为 30,392 B（链接前），生成 C 目标文件比 §3 增加 18,760 B，来自上游代码。
- Mac Catalyst 冒烟用同一记录器写出两组合成会话并交给判定脚本：120 Hz 三次运行全部通过，但 `machine=synthetic` 使门禁失败；60 Hz 三次运行因屏幕上限和快速间隔占比全部失败。输出 `IOS_ADMISSION_EXPORT_OK`。
- 本次未签名、未安装真机，也未运行模拟器。

### 7.4 真机复测入口

1. 用开发签名身份构建并安装 device `.app`，设备须为 120 Hz 机型，关闭低电量模式。
2. 打开 `IME / Hz`，输入拼音并保持候选窗，在编辑区滑动，等滚动完全停止后再滑下一次，直到连续三次通过。
3. 取出日志：`xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier dev.nativebit.iosprobe --source Documents/ios_admission --destination <dir>`，或使用 Finder 的文件共享。
4. 运行 §7.2 的命令，把 `verdict.json`、原始 JSONL、机型、系统版本、采集 UTC 时间与构建提交号一并归档。失败时保留日志，并记录缺失项和复测入口。

向[设备证据汇总器](../device-evidence.md#ios)提供同一签名设备的单次会话原始 JSONL。`verdict.json` 供人复核，`--ios` 参数读取原始会话。Simulator 构建和合成记录只能验证工具链与判定逻辑。
