# Platform status

[Documentation](README.md) · [Device evidence](device-evidence.md) · [Windows checks](windows-acceptance.md) · [Web checks](web-acceptance.md)

**Before 0.2.0** · The [developer preview checklist](phase5-spec.md#55-开发者预览准备) still requires an [interactive Windows desktop](windows-acceptance.md), [Safari on real devices](web-acceptance.md), Chinese IME candidate windows and screen reader testing. Automated copy tests use clipboard substitutes.

[RequestLab](https://github.com/z23cc/RequestLab) is a standalone HTTP client. Its [pinned sources](https://github.com/z23cc/RequestLab/tree/82ee536c3e58e7e674aeae091d189686df7e2f98) use the Elm UI packages from 0.1.0. Follow the [rebuild instructions](../examples/README.md) to run it or migrate its UI and platform entries to Signal before upgrading. [Studio](studio.md) uses macOS file and PTY adapters. Its [editor and text search](editor.md#literal-search) are portable. See [text styles](text.md) for weights, runs, alignment and links.

[Phase 5.3](phase5-spec.md#53-资源与性能验收) records resource use and performance. [Phase 5.4](phase5-spec.md#54-移动端准入决定) adds mobile probes. Both mobile platforms still need physical device results. See [main CI](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml?query=branch%3Amain), [iOS and Web probes](https://github.com/z23cc/nativebit/actions/workflows/phase4_probes.yml) and [Android builds](https://github.com/z23cc/nativebit/actions/workflows/android_spike.yml) for results by commit.

| Platform | Verified scope | Remaining checks |
|---|---|---|
| [macOS](../apps/workbench/) | The SDK supports [peer windows](../apps/peers/) with AppKit, Metal and CoreText. The workbench also exercises native menus, IME and accessibility. CI runs 13 scripted scenarios. The 120 Hz probe presented 90/90 frames in one window. In [W7](phase5-spec.md#53-资源与性能验收), both peers presented 72/72 frames in each of three runs on a 120 Hz screen. | W7 used fixed window placement on the 120 Hz screen. Sustained performance and moving between screens remain unverified. |
| [Windows x64](windows-acceptance.md) | [Peer windows](../apps/peers_win/), Win32, D3D11, DirectWrite, TSF and UI Automation. MSVC tests, 14 replays and a WARP smoke test of the extracted kit passed. | Mixed DPI, Microsoft Pinyin, Narrator, single-display DXGI counters and paired hardware benchmarks. |
| [Web](../platform/web/WEB_ABI.md) | Wasm-GC and Canvas2D. Chrome tests cover EditContext and the accessibility tree. WebKit and Chromium cover fallback input, simulated composition, touch and pixels at DPR 1 and 2. | Safari on real devices, desktop and mobile Chinese IMEs, screen readers and visual checks. |
| [iOS / iPadOS](probes/p40c-ios-probe-report.md) | Device and Simulator builds. UIKit rendered to Metal drawables in Simulator. The [admission checker](../scripts/check_ios_admission.py) evaluates recorded composition and display callbacks. | Signed-device tests of composition while scrolling and 120 Hz callbacks, then a custom input host. |
| [Android](probes/p45-android-vulkan-spike-report.md#前台绘制与后台销毁) | Local Android 14 and 16 arm64 emulators each passed 100 rotation and background recovery cycles using software Vulkan. A [separate text probe](probes/p45-android-text-route-report.md) verified mixed text and color glyphs. Both APKs build for arm64-v8a and x86_64. | The window draws rectangles and clips only. Glyph upload, Adreno/Mali measurements, IME and TalkBack remain open. |

See the [Phase 4 evidence and next checks](phase4-spec.md#验证记录). The portable packages also run in Linux CI. There is no native Linux window host in this repository.
