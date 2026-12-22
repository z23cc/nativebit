# P4.5 Android Spike（Lane A）报告：NDK 双 ABI JNI `.so` + Vulkan 1.1 离屏与窗口呈现

> 对应 `docs/phase4-spec.md` §4.3（P4.5）、§1.1、§2.2、§6.2 P-AND-1。
> 本线覆盖 MoonBit 核心交叉编译、Vulkan 1.1 离屏渲染、交换链呈现与 Surface 重建。系统排版和 JNI 另见[文本路线报告](p45-android-text-route-report.md)。
> P4.5 离屏基线实测环境：Apple M5 Max 本机；`moon 0.1.20261207 (454d7df)` / `moonc v1.0.0-rc2+ca74ebe6d`；Android NDK `27.2.12479018`（r27c，clang 18.0.3）；NDK `glslc`（shaderc v2022.3）；SDK `build-tools 35.0.0`、`platforms/android-35`；OpenJDK `21.0.13`；运行期已在本地无头 **`aosp-sandbox-34`**（`Android/sdk_phone64_arm64/emu64a:14/UE1A.230829.036.A1/11228894:userdebug/test-keys`，API 34 `arm64-v8a`，SwiftShader Vulkan 1.3）上实跑 `--run-emu` 通过。**尚未在实体 Adreno/Mali GPU 真机上验证**。

实体 GPU 复测见[生命周期验证](#8-phase-5-准入验证)。按[设备证据手册](../device-evidence.md#android-adreno-和-mali)分别归档 Adreno 与 Mali 的窗口 APK 摘要和运行记录。应用的 `nativebit.lock` 只标识源码 SDK，无法标识设备上的 APK。

## 结论

新增的 [Phase 5 准入验证](#8-phase-5-准入验证) 覆盖交换链、旋转及前后台切换。下表、§3 及 §7 保留 P4.5 的离屏基线，[5.4 窗口复测](#前台绘制与后台销毁)使用 Android 14 和 16 的 arm64 模拟器，各完成 100 轮。

**交叉编译与模拟器验证已通过。** 正式宿主仍需 Adreno 和 Mali 实测。

| 项 | 结果 | 证据级别 |
|---|---|---|
| MoonBit 真实核心（`engine`+`element`+`base`+`workbench_app`）→ NDK 生成 C 编译 | 通过：arm64-v8a 与 x86_64 均 **0 警告** | 本机构建实测 |
| MoonBit runtime（`runtime.c`/`utf.c`/`backtrace.c`/`env.c`）@ API 28 | 通过：**0 处补丁**，4 个源文件 SHA-256 锁定 | 本机构建实测 |
| 同一 runtime @ API 26 | 失败：`env.c:260/291` 调用的 `getentropy` 在 API 26 未声明（2 个 error） | 本机构建实测 |
| 双 ABI `libnb_android_spike.so`（JNI） | 通过：`llvm-readelf` 校验架构为 `AArch64` / `Advanced Micro Devices X86-64`、类型 `DYN`、LOAD 段 16 KB 对齐、无 TEXTREL；`DT_NEEDED` 只有 `liblog.so libdl.so libm.so libc.so`；动态导出只有 7 个符号 | 本机构建实测 |
| 双 ABI CLI `nb_android_spike_cli`（PIE） | 通过：`DT_NEEDED` 只有 `libdl.so libm.so libc.so` | 本机构建实测 |
| GLSL 450 → SPIR-V（构建期 `glslc --target-env=vulkan1.1 -Werror`） | 通过：vert 2,512 B / frag 7,776 B，嵌入二进制；push constant 偏移与 C++ `QuadConstants`（80 B）逐项一致 | 本机构建实测 |
| 签名 Debug APK `NativeBitAndroidSpike.apk` | 通过：893,293 B；`zipalign -c -p 4` 与 `apksigner verify` 通过（v3 签名）；`aapt2 dump badging` 校验 minSdk 28 / targetSdk 35 / debuggable / launcher / `native-code: 'arm64-v8a' 'x86_64'` | 本机构建实测 |
| 构建可复现 | 两次构建得到的 `.so` 与 APK SHA-256 逐字节一致（APK 一致的前提是同一把 `_build` debug keystore） | 本机构建实测 |
| Vulkan 1.1 离屏 9 点像素、FNV-1a64、WorkbenchApp 两帧（100k 行） | **通过**：`SwiftShader Device (LLVM 10.0.0)` `vk_api=1.3.0` `R8G8B8A8_SRGB`，**9 点全部 0 LSB 偏差**（`fnv1a64=64ad9c79742a5217`），`moonbit_init` `0.007–0.010 ms`，`WorkbenchApp` `2160×1440` 两帧（52 quad / 5 层 clip）CLI 与 APK 读回哈希逐字节一致 | Android 14 `arm64-v8a` 模拟器实跑 |
| APK 安装、`SpikeActivity` 启动、`Choreographer` / `SurfaceView` / `InputConnection` | **通过**：`ANDROID_APK_SELFTEST_OK`、`choreographer_frames=30`、`surface=1240x1453`、`ime_editor=true`、自测后进程存活 | Android 14 `arm64-v8a` 模拟器实跑 |
| 实体 GPU（Adreno/Mali）性能与 `VkSwapchainKHR` 在屏呈现 | **未验证**（模拟器为软件 SwiftShader） | 留待 Phase 5 真机 |

## 1. 最低 API 级别：API 28

| 能力 | API 26 | API 28 | 本 spike 的取舍 |
|---|---|---|---|
| MoonBit runtime `env.c` 的 `getentropy` | **编译失败**（Bionic 从 API 28 起才声明 `getentropy`，实测 2 个 `-Wimplicit-function-declaration` error） | 原样编译通过，0 补丁 | 选 API 28，不在 `_build` 副本里打 `getrandom` / `/dev/urandom` 补丁 |
| Vulkan 1.1 | 平台 loader 只有 1.0（`vkEnumerateInstanceVersion` 不存在） | Android 9 平台起支持 Vulkan 1.1 | 渲染器运行时检查实例版本 ≥ 1.1 和物理设备 `apiVersion` ≥ 1.1，不满足时明确报错 |
| Choreographer | Java `android.view.Choreographer`（API 16）可用；NDK `AChoreographer_postFrameCallback` 从 API 24 起 | 同左；`postFrameCallback64` 要 API 29 | 帧回调用 Java Choreographer，对 API 无额外要求 |
| Bionic `backtrace()`（`<execinfo.h>`） | API 33 才有 | API 33 才有 | 不涉及：runtime 的 `backtrace.c` 只用 `<unwind.h>` 的 `_Unwind_Backtrace`，`llvm-nm -u` 中没有 `backtrace` |
| 16 KB 页 | — | — | 链接时加 `-z max-page-size=16384`，readelf 确认每个 LOAD 段对齐 `0x4000`，满足 Android 15+ 16 KB 页设备的要求 |

结论：**API 28 是 MoonBit runtime 零补丁与 Vulkan 1.1 同时成立的最低版本**。降到 API 26 要同时付出两项代价：给 `env.c` 打随机数补丁，以及为只有 Vulkan 1.0 loader 的设备保留降级路径。Phase 5 如果要覆盖 Android 8.x，需要单独立项评估。

## 2. 构建方式（`scripts/build_android_spike.py`）

[`94f6598` 的手动 CI](https://github.com/z23cc/nativebit/actions/runs/48994697150) 在 Ubuntu 使用 JDK 21、SDK 35 和 Build Tools 35.0.0，窗口及文本 APK 均构建通过。[工作流](https://github.com/z23cc/nativebit/blob/main/.github/workflows/android_spike.yml) 从 [runtime_patch.json](../../platform/android_spike/runtime_patch.json) 读取 `ndk_version`，安装对应版本后为两个脚本设置 `ANDROID_NDK_HOME`，避免选中 runner 预设的其他 NDK。该运行只构建 APK。

在 macOS 或 Linux 上安装上述工具链和 `jq`。将 `JAVA_HOME` 指向 JDK 21、`ANDROID_HOME` 指向 SDK，从仓库根目录复跑。

```sh
ndk_version=$(jq -er '.ndk_version' platform/android_spike/runtime_patch.json)
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$ndk_version"
python3 scripts/build_android_spike.py --build-only
python3 scripts/build_android_text_spike.py --build-only
```

CI 的窗口调试 APK 为 **901,485 B**，剥离后的 arm64-v8a 与 x86_64 动态库分别为 1,108,136 B 和 1,110,504 B。§8 的哈希和设备采样属于当时的本地构建。

1. **工具链检查**：`moon version` 必须与 `runtime_patch.json` 锁定的版本一致；NDK 的 `source.properties` 必须是 `Pkg.Revision = 27.2.12479018`；还要求 `build-tools 35.0.0`（`aapt2`/`d8`/`zipalign`/`apksigner`）、`android-35/android.jar`、JDK 的 `javac`/`keytool` 都在。SDK 路径依次取 `ANDROID_HOME`、`ANDROID_SDK_ROOT`、常见默认目录；NDK 可用 `ANDROID_NDK_HOME` 覆盖。
2. **取 MoonBit 生成 C**：`experiments/android_spike` 是 `foreign_library`。从 `moon build --target native --release --deny-warn --output-json` 的输出中取整程序 C 文件 `android_spike.c`，断言 5 个导出都存在。moon 自带的 `.a`（macOS mimalloc + simdutf）不使用。
3. **runtime 锁定**（`platform/android_spike/runtime_patch.json`）：先校验 4 个源文件的 SHA-256，再复制到 `_build/android_spike/runtime/`，然后按 `replacements` 打补丁（当前为空）。`~/.moon` 不动。

   | 源 | SHA-256 |
   |---|---|
   | `lib/runtime/runtime.c` | `c6ec36ffce8c22bfa990d065207db291c1fc1675c89b792d7032b4471ed9189c` |
   | `lib/runtime/utf.c`（纯 C 标量，不开 `MOONBIT_USE_SIMDUTF`） | `b5a564f1439c2d242188b4a84bbb1f97f47cb201b7dc2022fa5f067d2c1e3b50` |
   | `lib/runtime/backtrace.c` | `8d2fa5b7a2f968fa17a121546f93d9688ddc481adcb6437eee8a6b06159e6d0d` |
   | `lib/runtime/env.c` | `eaabe51dac5ce47e78c8f2196f172560f1ae701e13037ba87ff94e0ca5ff342e` |

4. **编译参数**：生成 C 与 runtime C 沿用 moon 自身的 `-fwrapv -fno-strict-aliasing -ffp-contract=off -Wno-unused-value -O2`，加 `-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM -fPIC -ffunction-sections -fdata-sections`；目标三元组为 `aarch64-linux-android28` / `x86_64-linux-android28`。C++17 宿主代码用 `-Wall -Wextra -Werror -Wshadow -Wconversion -fno-exceptions -fno-rtti -fvisibility=hidden`。
5. **链接**：`-Wl,--no-undefined`（API 28 sysroot 下缺符号会在构建期失败，不会拖到设备上 `dlopen` 才暴露）、`-z max-page-size=16384`、`--gc-sections`、`--build-id=sha1`、`-static-libstdc++`（避免引入 `libc++_shared.so`）。`.so` 另用 `exports.map` 版本脚本，只导出 `JNI_OnLoad`、`Java_dev_nativebit_androidspike_SpikeActivity_*` 和 MoonBit 的 `nb_android_spike_*`。
6. **ELF 校验**（`llvm-readelf -h -d -lW --dyn-syms`）：校验 Machine 与 Type；`DT_NEEDED ⊆ {libvulkan, libandroid, liblog, libc, libm, libdl}.so`；无 TEXTREL；LOAD 段对齐 ≥ `0x4000`；JNI 与 MoonBit 导出齐全；动态符号表里不得出现 `_M0*`（MoonBit 内部符号）或 `_Z*`（C++ 符号）。
7. **APK**：`javac -source 8 -target 8 -bootclasspath android.jar -Xlint:all -Werror` → `d8 --min-api 28` → `aapt2 link --debug-mode`（minSdk 28、targetSdk 35）→ Python `zipfile` 写入 `classes.dex` 与 `lib/<abi>/libnb_android_spike.so`（deflate 压缩，Manifest 声明 `extractNativeLibs="true"`，条目时间固定）→ `zipalign -f -p 4`，再 `zipalign -c` 复核 → `apksigner sign`，使用 `_build/android_spike/debug.keystore`（缺失时用 `keytool` 生成，不提交）→ `apksigner verify --print-certs` → `aapt2 dump badging` 断言。全程不用 Gradle、不联网。
   - 注：`--min-sdk-version 28` 时 apksigner 只产生 **v3** 签名（API 28 起能识别 v3），因此 `verify` 报告 v2=false、v3=true。脚本的要求是 v2 或 v3 至少一个为 true。

## 3. 双 ABI 体积

| | arm64-v8a | x86_64 |
|---|---|---|
| `libnb_android_spike.so`（未 strip） | 1,359,168 B | 1,292,616 B |
| `libnb_android_spike.so`（`llvm-strip --strip-unneeded`，进 APK） | **1,103,160 B** | **1,104,608 B** |
| APK 内 deflate 后 | 430,951 B | 449,733 B |
| `nb_android_spike_cli`（未 strip / `--strip-all`） | 1,358,216 / **1,101,912 B** | 1,291,616 / **1,103,264 B** |
| 对象：MoonBit 生成 C | 1,559,688 B | 1,488,472 B |
| 对象：runtime C（4 个） | 85,088 B | 81,736 B |
| 对象：Vulkan 渲染器 + 宿主 | 71,064 B | 76,976 B |
| 对象：JNI | 2,488 B | 2,280 B |
| `DT_NEEDED`（`.so`） | `liblog.so libdl.so libm.so libc.so` | 同左 |
| 编译耗时（并行） | 5.4 s | 5.4 s |

- arm64 `.so` 的段构成：`.text` 912,444 B、`.eh_frame` 67,372 B、`.rodata` 51,556 B。体积主要来自 MoonBit 整程序代码，Vulkan 渲染器与宿主合计约 70 KB 对象。
- APK 总计 **893,293 B**：两个 ABI 的 `.so` 压缩后约 880 KB，`classes.dex` 7,772 B（压缩后 4,039 B），Manifest 905 B，`resources.arsc` 40 B。只打包单个 ABI 时约为 440 KB。
- SPIR-V：vert 2,512 B、frag 7,776 B，以 `uint32_t[]` 嵌入二进制，运行期不依赖 shaderc。

## 4. MoonBit 核心（`experiments/android_spike`）

- `pkgtype(kind: "foreign_library")`，只支持 native；C ABI 只用标量，在 `platform/android_spike/native/nb_android_spike.h` 中镜像。宿主每个进程调用一次 `moonbit_init()`，由 `std::call_once` 保证。
- **样张**：`fixture.mbt` 与 `experiments/win_warp_probe/main.mbt` 的 160×120 夹具逐行同构，包括圆角 + 4pt 软阴影、半透明线性混合 + 硬阴影、裁剪栈 push/pop、clear `(34,54,78)`。9 个采样点和期望值也与 WARP 完全一致：clear / body / corner / blend / soft / sharp / clip_in / clip_out / pop。`nb_android_spike_run_fixture()` 的执行顺序：
  1. `nb_android_spike_protocol_versions` 六项版本握手，再做高位 `UInt64` `0xfedcba9876543210` 往返；
  2. 编码 NBFP v1，经 `extern "C" nb_android_vk_render_nbfp` 交给 Vulkan 离屏渲染并读回 RGBA8；
  3. 在 MoonBit 内按 2 LSB 容差断言 9 点，计算 FNV-1a64，把打包后的像素和哈希的高低 32 位写入 stat。
- **真实 WorkbenchApp**：`nb_android_spike_run_workbench(1080, 720, 2.0, now)` 先出首帧，再 `ToggleTheme`，再出第二帧（2160×1440 px）。每帧先在 MoonBit 内用 `@engine.decode_packet` 统计包字节、cmd 数、quad 数和 sidecar 字节，然后交给 `nb_android_spike_host_submit`。
  - 能力协商：`set_host_caps(host_cap_none)`。薄渲染器只消费 NBFP v1，不声明任何 NBEX 渲染能力。
  - 外壳能力：Android 的 `nb_host_shell_caps = TOUCH_DIRECT | SOFT_KEYBOARD | SAFE_AREA_INSETS | SYNC_CLIPBOARD | RELIABLE_AX_DETECTION`（`0x6E0`），`nb_host_primary_mod = NB_MOD_CTRL`。
  - 文本：使用 `DeterministicMetricsShaper` / `DeterministicIconPort`，文本方案留给 Lane B。

## 5. 薄 Vulkan 1.1 离屏渲染器（`platform/android_spike/native/nb_android_vk.cpp`）

- **加载**：运行时 `dlopen("libvulkan.so")` + `dlsym("vkGetInstanceProcAddr")`，其余入口全部经 `vkGetInstanceProcAddr` / `vkGetDeviceProcAddr` 解析（`VK_NO_PROTOTYPES`），因此 `.so` 不对 `libvulkan.so` 产生 `DT_NEEDED`。实例版本须 ≥ 1.1；`VkApplicationInfo.apiVersion = 1.1`。CLI 关闭窗口扩展。APK 启用 `VK_KHR_surface`、`VK_KHR_android_surface` 与 `VK_KHR_swapchain`。
- **设备选择**：在 `apiVersion ≥ 1.1`、有 graphics 队列、且 `R8G8B8A8_SRGB`（优先，读回不需要交换通道）或 `B8G8R8A8_SRGB` 的 optimal tiling 同时支持 `COLOR_ATTACHMENT | COLOR_ATTACHMENT_BLEND | TRANSFER_SRC` 的设备中，按 discrete > integrated > virtual > cpu 选取。
- **着色器**：`shaders/nb_quad.glsl` 是 WARP HLSL 的逐行移植，同一文件由 `glslc` 分别以 `-fshader-stage=vert -DNB_VERTEX` 和 `-fshader-stage=frag` 编译两次。内容包括圆角 SDF（`radii` 顺序 tl/tr/br/bl）、软阴影（erf 近似）与硬阴影（`smoothstep`）、sRGB→linear 预乘。
  - NDC：Vulkan 的 +Y 向下，与 NBFP 像素行方向一致，`ndc.y = 2*y/h - 1`，不翻转。
  - `gl_FragCoord` 原点在左上、像素中心为 `.5`，与 D3D 的 `SV_Position` 同义。
- **状态**：push constant 80 B（`NbQuad` 64 B + viewport 8 B + padding 8 B），`glslc -S` 输出的成员偏移 0/16/32/…/60/64 与 `nb_wire.h` 一致。混合 `ONE / ONE_MINUS_SRC_ALPHA`（color 与 alpha 相同），附件为 sRGB 格式，因此混合在线性空间进行。clear 值按 linear 预乘写入（与 WARP 一致）。三角带 4 顶点，无顶点缓冲。viewport/scissor 为动态状态。
- **裁剪栈**：深度上限 64，每次 push 与父矩形求交，pop 时恢复父矩形。
- **读回**：渲染结束时 render pass 把附件转为 `TRANSFER_SRC_OPTIMAL`，`vkCmdCopyImageToBuffer` 拷到 host-visible 缓冲（优先 `HOST_CACHED`，非 coherent 时做 invalidate），再加 `TRANSFER→HOST` buffer barrier，等待 fence（超时 10 s）后 map，紧密拷出 RGBA8（BGRA 格式时交换通道）。
- **包校验**：与 WARP 的 `validate_packet` 逐条同构：magic/version/flags、viewport 不超过设备 `maxImageDimension2D`、偏移与总长精确、cmd padding 为 0、aux 为 0、clip 栈平衡、quad range 连续、所有 float 有限。严格模式下 `DrawShape` 返回 `UnsupportedFeature`。
  - 已对照编码器 `packages/nativebit/engine/packet.mbt` 逐字核对（本机代码审读，非运行期证据）：
    - 基础包里 `PushClip` 的编码路径 [`PacketEncoder::push_clip_edges`](../../packages/nativebit/engine/packet.mbt) 写 `clip_idx=0U`，圆角裁剪只走 NBEX，因此 w5–w7 恒为 0；
    - `PopClip` w1–w7、`DrawQuadRange` w3–w7、`quad.reserved`（`off+60`）都写 0；
    - header flags 只有 `flag_full_clear`；引擎的 `max_clip_depth = 64`。

    C++ 校验器的拒绝条件与引擎自带的 `decode_packet` 一致，所以 caps=0 的 WorkbenchApp 帧不会因保留字被误判为 `Retry`。
  - WorkbenchApp 帧走 `skip_shapes`：`DrawShape` 照常校验并计数后跳过，NBEX sidecar 忽略（因为 caps=0），其余 quad 照常渲染，用于测量离屏首帧耗时。自测还交叉比对 MoonBit `decode_packet` 与 C++ 校验器对同一帧的 cmd 数和 quad 数，两者必须相等。

## 6. APK 骨架（`platform/android_spike/apk/`）

- `SpikeActivity extends Activity`，不使用 `GameActivity`。
  - `SpikeView extends SurfaceView`，可获得焦点；`onCheckIsTextEditor()=true`，`onCreateInputConnection` 返回 `BaseInputConnection`（`TYPE_CLASS_TEXT`，`IME_FLAG_NO_FULLSCREEN`）。
  - Manifest 中 `android:exported="true"`（targetSdk 35 必需），并声明 `uses-feature android.hardware.vulkan.version=0x401000`。
- **自测时序**：后台线程依次执行 `System.loadLibrary` 与 `nativeSelfTest()` / `nativeSummary()`（JNI，结果缓存）。主线程上的 `Choreographer.FrameCallback` 持续计帧。满足以下全部条件后输出一行结果，超时 20 s 判 FAIL：
  - native 自测完成；
  - 当前 Surface 已呈现两帧，取样通过，累计窗口错误为零。
  - 已累计至少 30 次 Choreographer 回调。

  输出的结果行格式为 `ANDROID_APK_SELFTEST_OK|FAIL session=… choreographer_frames=… surface=WxH presented=… sample=… ime_editor=true native_code=… native_ms=… <native 摘要>`，同时写到三处：logcat（tag `NativeBitSpike`）、`getExternalFilesDir(null)/selftest.txt`、`getFilesDir()/selftest.txt`。Surface 保留工作台画面。
- **native 摘要字段**：`abi`、`min_api`、`sdk`、`device`、`gpu`、`type`、`vk_api`、`vk_instance`、`driver`、`vendor`、`format`、`versions=1,1,1,1,1,1`、`u64=fedcba9876543210`、`fixture`、`size`、`packet_bytes`、9 点像素、`fnv1a64`、`fx_vk_ms`、`wb=0`、`wb_frames=2/2`、`wb_rows=100000`、`wb_dark_after=0`、`wb_caps`/`wb_shell`/`wb_mod`，以及每帧的 `wb_f<i>=WxH/bytes/cmds/quads/drawn/shapes_skipped/clip_depth/sidecar/vk_ms/rgba_fnv`。CLI 以 `ANDROID_VULKAN_CLI_OK` / `_FAIL` 为前缀输出同一份摘要。

## 7. `--run-emu` 在 Android 14 `arm64-v8a` 模拟器上的实跑证据

在合入 `main` 后，于本机无头启动 `aosp-sandbox-34`（`-no-window -no-audio -no-boot-anim -gpu swiftshader_indirect`）实跑 `python3 scripts/build_android_spike.py --run-emu`，CLI 与 APK 两条路径全部一次通过：

- **模拟器属性**：`Android/sdk_phone64_arm64/emu64a:14/UE1A.230829.036.A1/11228894:userdebug/test-keys`，`sdk=34`，`abi=arm64-v8a`，`ro.hardware.vulkan=ranchu`。
- **Vulkan 设备**：`SwiftShader Device (LLVM 10.0.0)`（`type=cpu`，`vk_api=1.3.0`，`vk_instance=1.3`，格式 `R8G8B8A8_SRGB`）。
- **160×120 NBFP v1 样张 9 点像素读回（与 Windows D3D11 WARP 与 macOS Metal 全部 0 LSB 偏差）**：
  - `clear=(34,54,78,255)`、`body=(220,88,40,255)`、`corner=(34,54,78,255)`、`blend=(162,120,178,255)`、`soft=(29,47,69,255)`、`sharp=(29,46,68,255)`、`clip_in=(40,180,100,255)`、`clip_out=(34,54,78,255)`、`pop=(200,170,30,255)`
  - `versions=1,1,1,1,1,1`，`u64=fedcba9876543210`，CLI 与 APK 的 `fnv1a64` 逐字节一致为 `64ad9c79742a5217`（与 WARP 的 `5d0653d7dec553f4` 仅在非采样边缘亚像素存在软件光栅化舍入差异）。
  - 样张软件 Vulkan 渲染耗时：CLI `fx_vk_ms=43.121 ms` / APK `fx_vk_ms=45.523 ms`（SwiftShader CPU 路径，不代表真机 GPU）。
- **真实 `WorkbenchApp`（100,000 行 `VirtualList` + `ToggleTheme`）**：
  - `moonbit_init_ms=0.007 ms`（APK）/ `0.010 ms`（CLI）；`wb_frames=2/2`，`wb_rows=100000`，`wb_dark_after=0`。
  - Frame 0 & Frame 1（`2160×1440`，`11,008 B`，238 cmds / 52 quads / 72 `DrawShape` 跳过 / 5 层 clip）在 CLI 与 APK 中均产出逐字节一致的读回哈希：`rgba_fnv=418cba166ce729d1` 与 `2e2673155cd717cd`；SwiftShader CPU 渲染耗时 `21.9–40.9 ms`（不代表真机 GPU）。
- **APK 宿主骨架**：`ANDROID_APK_SELFTEST_OK choreographer_frames=30 surface=1240x1453 ime_editor=true native_code=0 native_ms=171`，`APK process alive after self-test: 1`，`ANDROID_SPIKE_EMU_OK`。

## 8. Phase 5 准入验证

先按[设备手册](../device-evidence.md#android-adreno-和-mali)分别准备 Adreno 和 Mali 两份归档。每次运行后保存当次 `_build/android_spike/emu_summary.json` 和 `summary.json`，再切换设备。汇总器按序检查窗口代次，包括后台销毁记录，重复使用同一轮检查点会失败。可先在主机执行 `python3 scripts/test_android_lifecycle.py` 与 `python3 scripts/test_device_evidence.py` 检查判定逻辑。

在解锁的专用测试设备或模拟器运行以下命令。连接多台设备时用 `--serial` 指定 adb 序列号。脚本需要调试包的 `run-as` 权限，发现已安装同包名应用会停止。脚本只卸载自己安装的 APK，保留设备日志和系统旋转设置。

```sh
python3 scripts/test_android_lifecycle.py
python3 scripts/build_android_spike.py --run-emu --serial emulator-5554 --lifecycle 10
```

[APK](../../platform/android_spike/apk/java/dev/nativebit/androidspike/SpikeActivity.java) 先跑原有离屏测试。新窗口按 Surface 像素尺寸和固定 2× 比例生成两帧真实工作台，第二帧切换到浅色主题。[渲染器](../../platform/android_spike/native/nb_android_vk.cpp) 校验 NBFP，将 sRGB 附件通过 `vkCmdCopyImage` 复制到同通道顺序的交换链图像，使用 FIFO 呈现。此路径不分配 CPU 读回缓冲。探针要求图形队列可呈现、交换链允许传输写入、支持恒等变换和兼容的 sRGB 色彩空间。它仍跳过 `DrawShape`，屏幕上只有工作台布局、矩形与裁剪，没有字形和编辑交互。

首轮测试中，提交后立即销毁交换链导致 `PixelCopy` 找不到图像。后来旋转到第八轮时，`onResume` 在竖屏尺寸到达前重绘了旧横屏窗口，取样为纯色。现在仅在 Activity 已恢复、Surface 存活且尺寸符合请求方向时调度绘制。工作线程串行提交，保留交换链至尺寸变化、暂停或销毁。旧代任务与取样回调无法发布新结果。无系统标题栏的容器为系统栏留出空间，避免遮住工作台顶部。

[运行脚本](../../scripts/build_android_spike.py) 记录首次呈现和每轮的四个检查点。先转到另一方向再转回，回到桌面等待 Surface 销毁，再打开原 Activity。检查进程号、Activity 会话、单调递增的窗口代数和呈现计数。每个可见检查点都要求两帧呈现成功，再由 Android 的 [PixelCopy](https://developer.android.com/reference/android/view/PixelCopy) 单次读回 64 × 64 图像。RGB 三通道之和的极差须至少为 64，旋转前后样本哈希须变化，同次运行相同尺寸的样本须一致。每次失败都计入累计错误数。后台检查要求已释放窗口，尺寸和呈现计数归零。原始事件写入 `_build/android_spike/emu_summary.json` 的 `window_events`。

### GPU 计时与呈现诊断（5.4 准入）

渲染器在图形队列的 `timestampValidBits` 大于 0 且 `timestampPeriod` 大于 0 时，创建两项时间戳查询池。每个命令缓冲先重置查询，因为 Vulkan 1.1 没有主机端重置。随后在 `TOP_OF_PIPE` 写入起点，在最后一条命令后以 `BOTTOM_OF_PIPE` 写入终点：窗口帧的最后一条命令是复制到交换链，离屏帧的是读回。队列空闲或 fence 完成后，按有效位掩码与周期换算成微秒。

不满足上述条件时，查询池不创建，`ts` 记为 `NA:valid_bits0` 或 `NA:period0`，各帧 GPU 耗时记为 `NA`。原有的 `vk_ms` 仍是 CPU 墙钟，与 GPU 时间戳分列。

- 自测摘要新增 `device_id`、`ts`、`fx_gpu_us`，每个 `wb_f<i>` 增加 `gpu_us` 段。
- 每个可见的 `ANDROID_WINDOW_OK` 行在同一行记录以下证据，值内不含空格：

  | 字段 | 内容 |
  |---|---|
  | `density`、`dpi`、`scale=2` | 设备密度。探针仍用固定 2×，正式宿主须改用设备密度 |
  | `view`、`frame`、`ime`、`alpha` | 视图与 Surface 帧的像素尺寸、软键盘底部 inset、样本 alpha 最小值和最大值 |
  | `vk_generation` | 原生端收到的窗口代数，必须等于 Java 的 `generation` |
  | `vk_vendor`、`vk_device`、`vk_type` | Vulkan 设备 |
  | `ts`、`f0/f1_gpu_us`、`f0/f1_cpu_us` | 时间戳能力和两帧耗时 |
  | `transform`、`supported_transforms` | `currentTransform` 和支持的变换 |
  | `transfer_dst`、`usage`、`requested_usage`、`swap_format` | 交换链能否作为传输目标、支持及实际请求的用途位、图像格式 |
  | `suboptimal=<acquire>/<present>` | 两次调用各自的 SUBOPTIMAL 次数 |

- 探针固定使用 `preTransform=IDENTITY`，不做预旋转，SUBOPTIMAL 只计数、不判失败。
- 失败路径各有明确原因：
  - 表面不支持传输写入：`transfer_dst_unsupported`
  - 表面不支持恒等变换：`identity_transform_unsupported`
  - 呈现队列不可用：`present_queue_unsupported`
  - 没有匹配的 sRGB 格式：`surface_format_unsupported`

  原因随原生证据以 `error=` 写入 `ANDROID_WINDOW_FAIL` 行，探针不降级到其他路径。正式宿主仍须实现预旋转，以及不支持传输写入时的替代呈现路径。

生命周期脚本校验每个可见事件的上述字段。时间戳为 NA 时，所有帧都必须是 `NA`；不得混用 NA 与数值，同一次运行中的 Vulkan 设备也不得变化。`emu_summary.json` 新增 `gpu` 汇总，内容包括：

- 设备、Adreno/Mali 归属、时间戳能力
- GPU 耗时的最小值、中位数与最大值
- 出现过的变换，以及 SUBOPTIMAL 合计

加 `--require-physical-gpu` 后，脚本拒绝以下情况：

- `ro.kernel.qemu=1`
- CLI、APK 自测或任一窗口事件的 Vulkan 类型不是 integrated/discrete
- 时间戳为 NA

实体 Adreno 与 Mali 设备各跑 10 轮的复测入口：

```sh
python3 scripts/build_android_spike.py --run-emu --serial <adb-serial> --lifecycle 10 --require-physical-gpu
```

#### 采样与窗口几何对齐

旧路径让 PixelCopy 直接缩放到 64 × 64。API 34 的第 88 代恢复时首次取样失败，RGB 极差为零，哈希为 `67de0001`。加入透明度记录后，API 34 和 36 都出现过视图、Surface 帧和提交尺寸相同，PixelCopy 报成功而样本全透明的情况。

为区分生产和读回，诊断构建在首次失败记账后才额外观测同一代，不允许观测结果改写判定。API 34 第 41 代在 Vulkan 呈现前读到两帧交换链首像素 `ff554133` 和 `ffe1d5cb`。首次 PixelCopy 的首像素和中心均为零，未重绘再观察时首像素为 `ffffffff`。API 36 第 316 代保留原 Vulkan 路径，也观察到首像素从零变为 `ffffffff`。另在 API 36 给第一帧、末帧分别挂 Surface 事务完成回调，两个构建仍各出现过全透明样本，因此未保留这两套回调。现有数据无法区分模拟器、驱动与系统读回的影响，未证实屏幕上实际显示了透明帧。

再用一次原尺寸 PixelCopy 后由软件单独缩放到 64 × 64，对照组两端先各通过 40 轮。加压到 100 轮时，API 34 通过，API 36 在第 83 轮恢复时第 1809 代仍全透明，下一代正常。这个方案额外占用一张全尺寸位图，最大约 15.4 MiB，未保留。

最终探针仍对每一代最多发起一次 64 × 64 PixelCopy。[Android 14 的 HWUI 读回代码](https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-14.0.0_r1/libs/hwui/Readback.cpp)会从窗口缓冲创建图像并绘制取样。交换链始终请求传输目标用途，支持采样时额外声明 `VK_IMAGE_USAGE_SAMPLED_BIT`。脚本比对支持的用途与实际请求值，只有传输写入能力的设备仍可走原路径。此处只记录实验结果，不据此推定驱动根因。

`surfaceChanged` 和视图重排的先后顺序可变。两个回调都会更新代次，合并到下一帧后只给最新代次提交。异步重绘在 Vulkan 提交后完成。API 29 及以上的硬件加速窗口还会等待 HWUI 提交包含 SurfaceView 的布局。几何在采样前后必须一致。失效代次不能发布结果，RGB 极差至少为 64，alpha 范围须合法且最大值大于零，累计错误必须为零。

首个失败会保留在设备的 `files/window.txt`，后续成功或窗口销毁只更新日志。主机脚本的 `emu_summary.json` 记录本次设备运行的 `status`。失败时写入请求的轮数、APK 哈希、指定的序列号及原因，返回非零。已在独立 APK 中注入失败并紧接真实成功，验证主机仍收到首次失败。另用模拟器实测真机模式在安装前拒绝，结果为 `failed`。

2026-12-13 的显式采样用途对照在两个 arm64 模拟器各通过 60 轮，每端共 181 个可见检查点、60 次后台销毁和 362 帧时间戳。API 34 与 API 36 的 GPU 时间戳区间中位数为 9,477 µs 和 10,531 µs。两端均为 llvmpipe CPU，时间戳能力为 `64b/1.000ns`，都观察到 identity 和 rotate90。acquire 的 SUBOPTIMAL 均为 0 次，present 分别为 120 和 118 次。

#### 前台绘制与后台销毁

将上述对照延长到 100 轮后，API 34 在第 64 轮、API 36 在第 26 轮回到桌面时读到全透明样本。按进程对齐系统生命周期事件和窗口日志，第 1723 代和第 548 代分别在 `onPause` 后 437 ms 和 119 ms 报告失败。旧探针到 `onStop` 才停止绘制，期间输入法收起引起的尺寸变化仍可发起新提交。

探针改在 `onPause` 立即使当前代次失效，直到 `onResume` 才允许再次提交。后台检查仍须收到 `surfaceDestroyed` 及尺寸和呈现计数归零的记录。旋转时若 `onResume` 先到，探针等待符合请求方向的 Surface 才绘制。此检查按窗口宽高判断方向，限于本探针的全屏测试，未覆盖分屏或键盘遮挡后宽大于高的竖屏窗口。

2026-12-13 用最终代码分别在两个 arm64 模拟器执行 `--lifecycle 100`。每端的进程和 Activity 会话都保持不变，301 个可见检查点均通过首次取样，100 次后台销毁均得到确认。每端有 602 帧时间戳，acquire 的 SUBOPTIMAL 为零，present 为 200 次。下表计时来自软件 Vulkan。每个尺寸的采样哈希在本次运行中保持一致。

| 模拟器 | 完整轮数 | 时间戳区间中位数 | 全部窗口采样 | 暂停期间上报的采样 |
|---|---:|---:|---:|---:|
| Android 14 / API 34 | 100/100 | 10,088 µs | 324 | 0 |
| Android 16 / API 36 | 100/100 | 11,359.5 µs | 364 | 0 |

窗口采样数包含旋转和输入法改变布局时出现的额外尺寸。按进程号独立比对系统日志，每端均记录到 300 次暂停、301 次恢复和 100 次 Surface 销毁，所有检查点的代次都能在日志中找到。结论限于这两次运行，未排除其他环境下的读回异常。

`--require-physical-gpu` 还要求 CLI 和 APK 自测的夹具及两帧工作台都有有效时间，整个生命周期的设备与时间戳能力一致。软件设备计时不能代替实体 Adreno/Mali 的验收，正式宿主仍未准入。

### 本地模拟器实测结果

以下样本对应窗口改动 `7890a3a`，采集于引擎优化之前。两次独立构建复用同一调试签名，双 ABI APK 均为 **901,485 B**，SHA-256 均为 `013d1ae83ee8dc5ab8c776edd1f6398a128c88098fe7bcaafc6ccd9434d6fd5e`。APK 内的 arm64-v8a 和 x86_64 动态库分别为 1,108,944 B 和 1,112,128 B，均有 9 个动态导出，新增依赖 `libandroid.so`。两个架构都通过编译和 16 KB ELF 对齐检查，实际运行只覆盖 arm64-v8a。

| 模拟器 | 竖屏像素与取样哈希 | 横屏像素与取样哈希 | 旋转与后台恢复 |
|---|---|---|---|
| Android 14 / API 34 | 1240 × 2493 / `1041343d` | 2493 × 1161 / `98351f0c` | 10/10 |
| Android 16 / API 36 | 1240 × 2506 / `d3ce68de` | 2616 × 974 / `b9171094` | 10/10 |

两个模拟器使用 llvmpipe（LLVM 21.1.4）软件 Vulkan。各自的 41 个检查点包括 31 个前台画面与 10 次后台销毁。同一轮测试内的进程号及 Activity 会话保持一致，重新呈现后的采样与相同尺寸的初次采样一致。离屏 9 个参考像素检查通过，CLI 与 APK 的样张哈希均为 `96196c3895c78222`。采样比较不覆盖每个像素，也不能确认物理屏幕显示时刻。

## 9. 剩余未验证项与风险

- **实体 GPU 与在屏呈现**：探针每帧同步等待队列空闲，尚未验证持续渲染、意外表面丢失时的自动恢复或生产帧调度。实体 Adreno/Mali 上的 GPU 帧耗时、旋转与后台恢复，文字图集、真实中文 IME 及 TalkBack 仍需验证。
- 本线没有 MoonBit 单元测试：`foreign_library` 的 extern 只能在 Android 上解析，任何主机上的 native `moon test` 都会链接失败（`experiments/ios_probe` 同样如此，CI 不对这类包跑 `moon test`）。夹具与已由 `win_warp_probe_wbtest.mbt` 覆盖的 WARP 夹具逐行一致，并已通过 Android 14 `--run-emu` 端到端断言。
- `.so` 体积由 MoonBit 整程序代码主导（`.text` 约 0.9 MB）。若 Phase 5 要压缩体积，需要评估 MoonBit 侧的 DCE / `-Os` / LTO，这属于 Phase 5 的工作。
- APK 只做 debug 签名（v3）。生产签名、Play 上架所需的 AAB、`extractNativeLibs=false` + 16 KB 对齐的未压缩存储方案都未评估。
