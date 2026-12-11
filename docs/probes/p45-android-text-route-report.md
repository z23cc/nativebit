# P4.5 Android 文本路线报告

**Phase 5 Go 候选为系统排版和栅格化加批量 JNI。纯 HarfBuzz/FreeType 路线暂缓。** Android 14 arm64 SDK 镜像提供了一个明确的阻断条件。主 Emoji 字体使用 COLRv1，FreeType 单独无法完整绘制。批量 JNI 保留 Android 的字体回退和颜色渲染，能在同一 APK 内测量逐行过界的实际成本。发布决定仍依赖 Android 14 实跑、真机帧耗时和编辑命中合同。

## 构建与 API 边界

在 macOS arm64 使用 NDK 27.2.12479018、Android SDK 35、Build Tools 35.0.0 和 JDK 21。构建全程离线。APK 的 `minSdk` 为 26，`targetSdk` 为 34。双 ABI ELF 的 `DT_NEEDED` 都是 `libandroid.so`、`libc.so`、`libdl.so`、`libjnigraphics.so`、`liblog.so`、`libm.so`。无 `libc++_shared.so` 依赖或硬链接的字体入口。APK 已通过 zipalign 和 apksigner v2/v3 验证。

| 构建物 | 原始大小 | APK 内压缩大小 |
| --- | ---: | ---: |
| Debug APK，双 ABI、DEX 和签名 | 193,070 B | — |
| arm64-v8a `libnb_text_spike.so` | 248,616 B | 86,663 B |
| x86_64 `libnb_text_spike.so` | 237,528 B | 85,265 B |
| DEX，Activity 和全部基准代码 | — | 12,294 B |
| 仅路线 A 的 JNI 桥，独立链接 arm64-v8a | 5,624 B | 2,420 B |
| 仅路线 A 的 JNI 桥，独立链接 x86_64 | 5,776 B | 2,475 B |

独立 JNI 桥以同样的 API 26、`-Oz`、strip 和链接参数编译，仅链接 `bridge.cpp`，压缩列采用 DEFLATE level 9。完整 APK 还包含字体工具、JSON 序列化和静态 C++ 运行时开销。生产 APK 的实际增量要与 Android 宿主壳用同一组链接选项测量。

| API | 路线 A | 路线 B 字体访问 |
| --- | --- | --- |
| 26 | `StaticLayout.Builder` 自 API 23 可用。APK 可构建为 API 26，使用基本行距 | NDK 两个 ABI 的 API 26 桩导出 **0/12** |
| 28 | 可启用系统回退字体参与行高 | API 28 桩导出 **0/12** |
| 29 | 路线 A 继续使用系统能力 | API 29 桩导出 **12/12**。C++ 签名针对 NDK 头在 API 29 编译校验 |
| 31+ | 可额外用 `TextRunShaper` 观察 glyph ID、字形数量、实际字体及 TTC face | 仍需自行实现段落、BiDi、换行和栅格化 |

独立直接链接测试也覆盖两个 ABI。引用 iterator、字体路径和 matcher 入口时，NDK 在 API 26/28 拒绝编译，API 29 编译和链接通过。API 表来自本机 NDK `android/{system_fonts,font,font_matcher}.h` 与对应 API 的 `libandroid.so` 动态符号表。APK 使用 `dlopen` / `dlsym` 核实运行时导出，只在 API 29+ 且符号齐全时调用。API 26/28 的运行结果仍待设备验证。若产品须覆盖 26/28，路线 B 的直接系统字体路径需要额外的回退方案，例如 Java 查找或自带字体。 [StaticLayout.Builder](https://developer.android.com/reference/android/text/StaticLayout.Builder) · [TextRunShaper](https://developer.android.com/reference/android/graphics/text/TextRunShaper)

## Android 14 镜像的离线字体实证

从本机 `system-images/android-34/default/arm64-v8a` revision 2 的 `system.img` 解出 GPT `super` 中的只读 `system` 分区，读取 `system/etc/fonts.xml` 和 `system/fonts`。复用了探针的 SFNT/TTC 解析逻辑在主机读取实际文件。表目录与 COLR 版本如下。

| 文件 | 字节 | 相关 SFNT 表 | 镜像中的字体配置 |
| --- | ---: | --- | --- |
| `NotoColorEmoji.ttf` | 2,767,876 | `COLR` v1、`CPAL`、`GSUB`、`glyf` | `und-Zsye`，主 Emoji 家族 |
| `NotoColorEmojiFlags.ttf` | 849,060 | `CBDT`、`CBLC`、`GSUB` | `und-Zsye`，独立旗帜家族 |
| `NotoColorEmojiLegacy.ttf` | 9,475,060 | `CBDT`、`CBLC`、`GSUB` | `und-Zsye`，`ignore="true"` |
| `NotoSansCJK-Regular.ttc` | 19,474,972 | `CFF `、`GPOS`、`GSUB` | 简中 face 2，日语 face 0 |
| `NotoSerifCJK-Regular.ttc` | 24,774,996 | `CFF `、`GPOS`、`GSUB` | serif 回退，简中 face 2，日语 face 0 |

主 Emoji 字体 SHA-256 为 `83914c48dc1bb7ff27cd06a3728d2f997dbcdc15cdc81b7deb21079c6d36e108`。这些证据回答了该 SDK 镜像内字库的格式。设备正在使用哪个文件、应用沙盒能否读取以及系统更新是否替换字体，须以 APK 的运行报告为准。

FreeType 可在相应驱动和解码功能启用时加载 CBDT 或 sbix 彩色点阵，也可读取 COLRv1 paint graph。COLRv1 的变换、渐变和合成需要能执行 paint graph 的渲染器，单靠 `FT_Load_Glyph` / `FT_Render_Glyph` 不足以绘制上述主 Emoji。优先匹配 legacy CBDT 会改变系统字体回退策略，且镜像已把该文件标记为忽略。 [FreeType 彩色字形检索](https://freetype.org/freetype2/docs/reference/ft2-glyph_retrieval.html#ft_load_color) · [FreeType COLR paint graph](https://freetype.org/freetype2/docs/reference/ft2-layer_management.html) · [FreeType sbix](https://freetype.org/freetype2/docs/reference/ft2-font_testing_macros.html#ft_has_sbix)

## 依据 TextLayoutPort 做选型

当前合同见 [engine/text_port.mbt](../../engine/text_port.mbt) 和 [Apple 文本图集实现](../../platform/apple/native/nb_apple_text_atlas.m)。宿主按段落同步产出 `shape_id`、`font_epoch` 和逻辑点几何。每行含 UTF-16 起止、advance、ascent、descent、leading、baseline 和相对行原点的保守墨迹范围。最近 caret 与点击位置实际覆盖的视觉 glyph/cluster 是不同的查询。旧 Accepted 几何在候选形状获得 Accepted 前仍须可查，且组字期的字体 epoch 更新延迟生效。

| 对比 | A · StaticLayout + Canvas，逐行 JNI | A + 批量 JNI | B · HarfBuzz、FreeType、BiDi、NDK 字库 |
| --- | --- | --- | --- |
| 最低 API | 本探针 26，回退行高 28+ | 同 A | 公共 NDK 系统字体入口 29+ |
| 行度量与 JNI 传输 | L 行分别过界。探针每行 32 B | 同一缓冲复用，L 行一次过界。生产记录需加保守墨迹范围 | 原生段落入口可一次处理。同一次匹配只能得到一个 UTF-16 字体 run |
| caret、命中和换行 | 借助系统 BiDi、软换行和 caret API。共享的软换行端点需要 line affinity。字形命中须单独实现 | 同 A，可把已验证的查询表与行度量一并传递 | 需实现 BiDi、Unicode 换行、重塑换行边界、cluster/ligature caret 以及视觉命中 |
| CJK / Emoji 回退 | 由平台的排版和 Canvas 共同决定。系统版本、语言和字库更新仍可改变结果 | 同 A，量测独立 shaping 控件与实际 raster | `AFontMatcher` 提供候选及 run 长度，仍须核对 zh-Hans/ja 的 TTC face、变体、缺字、ZWJ、字体更新与 Java 一致性 |
| Alpha 和图集 | R8 与 premultiplied BGRA8，可按行搬运。每行都锁定整张 Bitmap，再处理其行带 | 段落锁定一次。与逐行搬运相同的字节数。批量结果可作为上传源 | FreeType 灰度覆盖率及彩色位图要分别输入；COLRv1 需要额外合成。两条路线都应避免 RGB 子像素覆盖率进入 R8 |
| 分配与维护 | 一次编辑产生新 `String`、`StaticLayout` 及平台内部对象。每行 JNI 放大边界调用 | 保留排版阶段的分配。阶段缓冲、Bitmap 和记录均可复用；避免把逐行 Java 操作变成跨语言调用 | 可显式控制缓冲及生命周期，GC 压力可能较低。须维护脚本切分、BiDi、换行、回退、颜色渲染和三方更新 |
| 第三方包体 | 0 B | 0 B；见独立 JNI 桥和完整 APK 上界 | 需要跨 Android ABI 链接后实测，见下方规模核算 |

HarfBuzz 能提供 glyph advances、clusters 与安全断点信息。段落的脚本/语言 run、BiDi 视觉重排和换行仍由宿主掌握。要支持精确的字形命中，须把视觉 cluster 的边界与 UTF-16 映射一起存进 shape 快照。API 31 的 `TextRunShaper` 可用来评估字形观测，仍需证明它与实际换行后的 `StaticLayout` 几何一致。 [HarfBuzz 的段落职责边界](https://harfbuzz.github.io/what-harfbuzz-doesnt-do.html) · [Layout API](https://developer.android.com/reference/android/text/Layout)

路线 B 体积用现有主机库给出量级参照。Homebrew arm64 的 HarfBuzz 15.1.0、FreeType 2.15.0、FriBidi 1.0.18 全静态归档分别为 **2,992,728 B / 829,432 B / 130,760 B**，合计 **3,952,920 B**，分别 DEFLATE 后合计约 **1.28 MB**。用未裁剪 ICU 78.3 替代 FriBidi 并承接换行时，`icuuc` + `icui18n` + `icudata` 归档原始大小约 **41.57 MB**，压缩代理约 **15.41 MB**。这些是主机归档尺度。Android LTO、符号裁剪、ICU 数据筛选和实际调用会改变使用量，PNG 解码依赖、COLRv1 渲染器与自带字体也会改变最终体积。FriBidi 只承担 BiDi，不能抵消换行和分词的维护与包体成本。

## 基准测量与解读

- **首次段落排版**。对 100 个不重复的 UTF-16 字符串分别构造布局。语料覆盖等宽代码、serif 连字对照、中英日混排、阿拉伯语/希伯来语夹数字、ZWJ/肤色 Emoji 和混合 Emoji 段。输出总行数、首样本和每语料组 p50/p95/max。进程的字体和 ART 缓存随测量逐步变暖，“首次”指每个段落首次构建。
- **编辑重排**。每个语料预热后做 200 次插入或删除并同步重新构建，计时包含字符串生成和行数读取。报告 Java heap 快照差值及 ART 进程级 GC 次数、耗时、阻塞次数和已分配字节差值。回收可能使 heap 差值为负。这些是后台线程微基准，须在工作台的真实帧循环复测输入、布局、上传和渲染。
- **UTF-16 几何**。核对每条视觉行的相邻范围、代理对边界、硬换行和软换行。以 ICU grapheme 边界采样 `getPrimaryHorizontal`，调用 `getOffsetForHorizontal` 回查，区分原偏移、同一 x 的另一 BiDi caret、不同 x、超出行范围和簇内命中。共享行尾单列记录归属行和视觉两端命中。API 31+ 的独立字形样本对照 serif 开关连字、等宽、ZWJ、肤色、国旗及日/简中字形。行宽与行左坐标来自平台布局，leading 槽位为布局额外行距。本探针记录逻辑几何和包围盒所需的若干量，保守墨迹几何、实际覆盖字形命中、`shape_id` 和 Accepted 生命周期留给生产端实现。
- **像素过界**。透明清屏后向复用的 `ALPHA_8` 或 `ARGB_8888` 软件 Bitmap 绘制。对同一张图交替计时一次整段 JNI 与每个视觉行带一次 JNI，各取 64 次，另记清屏与绘制时间。C++ 用 `AndroidBitmap_lockPixels` 借用像素，按 stride 写入复用的直接缓冲。R8 行拷贝，Android 的 RGBA 彩色像素重排为 premultiplied BGRA。像素通道未经过 JNI ByteArray；CPU staging 仍有一次复制或重排。末轮比较整段/逐行校验和，并验非零墨迹、彩色像素、零 alpha 无 RGB 残留与预乘范围。混合段整体画到 BGRA；同时保留前景可着色的 R8 文本和独立彩色 glyph 需要额外设计。此 APK 的终点是 CPU staging，Vulkan 上传、纹理采样及图集复用由 Phase 5 联调实测。 [AndroidBitmap 像素接口](https://developer.android.com/ndk/reference/group/bitmap)
- **行度量过界**。用复用的 DirectByteBuffer 打包相同的 32 B 行记录，单列打包耗时。两种 JNI 方式读取完全相同的记录并比较校验值。计时包括 JNI、地址/容量检查和读取，单行组是两种调用数量相同的对照组。
- **原生字体**。枚举全部 AFont face 并计数，根据 locale 或文件名记录 CJK/Emoji 候选。ASCII、日中、BiDi、Emoji 和混排样本各完整遍历字体 run，保留首轮路径、face、weight、locale 与每次匹配 p50/p95。候选文件按路径和 face 去重，记录首次和 31 次采样的 `open(O_RDONLY)` 与 `mmap(PROT_READ, MAP_PRIVATE)`，另列首次读取表目录的耗时、文件大小及 errno。首次是该探针首次映射，系统页缓存可能已有内容；`mmap` 建映射耗时和实际页面读入成本分别解读。原生测试覆盖系统字体发现、匹配和 SFNT 解析。它没有链接 HarfBuzz 或 FreeType，因此不会把字体匹配时间当作路线 B 的完整 shape/raster 时延。

## 模拟器实跑数据（待回填）

协调者在已就绪的 `aosp-sandbox-34` 上运行：

```sh
python3 scripts/build_android_text_spike.py --build-only
python3 scripts/build_android_text_spike.py --run-emu
```

默认选择唯一 ready 的 `emulator-*`。可用 `--serial <adb-serial>` 选择特定设备，也可在 API 26/28/29 验证边界。脚本不会启动或关闭模拟器。每次启动携带独立 token，优先从 external app files 读 JSON，必要时以 `run-as` 读内部同名文件。结果地址随 `ANDROID_TEXT_SPIKE_RUN_OK` 打印。成功标记表示数据采集完成；几何偏差和字体可读性由 JSON 字段呈现。

```sh
RESULT="_build/android_text_spike/result-<token>.json"
jq '{sdk, abi, fingerprint, shape: .static_layout.first_shape,
     edits: .static_layout.edit_reflow,
     geometry: [.static_layout.geometry[] | del(.source, .lines, .examples)],
     glyphs: .static_layout.glyph_probe}' "$RESULT"
jq '.static_layout | {raster, metrics_bridge}' "$RESULT"
jq '.system_fonts | {
  faces: .enumeration.total_faces, matches,
  files: [.files[] | {id, path, collection_index, access}]
}' "$RESULT"
```

| 采集项 | Android 14 / arm64 | 解读 |
| --- | --- | --- |
| 指纹、SDK、ABI | 待回填 | 和离线 SDK 镜像版本一并记录 |
| 100 次首次布局 p50/p95、总行数 | 待回填 | 对比分语料数据与首样本 |
| 200 次编辑 p50/p95、GC、heap | 待回填 | 检查混排/Emoji 的长尾和 GC |
| Caret exact/equivalent/different、簇内及越界命中 | 待回填 | 检查共享换行端点和 BiDi 偏差 |
| R8/BGRA8 绘制、lock/stage p50/p95 与调用数 | 待回填 | 同字节量对比，记录预乘及非零校验 |
| DirectByteBuffer 打包、批量及逐行 p50/p95 | 待回填 | 结合行数估算生产批量收益 |
| AFont 面数、CJK/Emoji path/index、match p50/p95 | 待回填 | 比对独立 Java shaping 样本，识别实际 fallback |
| `open`、`mmap`、表目录读取 p50/p95 或首样本 | 待回填 | 对比路径权限、字节以及 COLR/CBDT |

Phase 5 优先实现 A 的批量桥，并在同一个系统文本路径上验证行尾 affinity、实际覆盖 glyph 命中、保守墨迹范围、双图集拆分和 Accepted 切换。建议真机门槛为交互热路径文本 p95 不超过 1 ms，约占 120 Hz 帧预算的 12%，同时要求 UTF-16 行范围和定位不拆代理对，确认 BiDi/caret 约定及混合 Emoji 的无污染渲染。该数值是建议门槛，尚无设备数据。若真机超过门槛，先根据打包、JNI、绘制和 staging 的分段数据判断瓶颈。只有系统路径无法通过合同或性能验收，且路线 B 能给出 COLRv1 方案、同语料的完整段落与栅格基准和 Android 实际包体，才值得重新评估路线 B。
