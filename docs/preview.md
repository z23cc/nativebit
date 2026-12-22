# NativeBit 0.2.0-rc.1 试用说明

这份源码 SDK 用于本地试用和升级验证。正式的 0.2.0 Developer Preview 尚未发布。当前使用 Python 离线安装，无需克隆仓库。没有签名安装包或注册表发布。

## 首次运行

解压交付包，保留里面的 SDK ZIP。先从可信渠道核对安装器和 ZIP，再运行下列命令。安装需要 Python 3.9+。构建需要 [MoonBit 和本机工具链](../README.mbt.md#quick-start)。Windows 开发者终端可用 `python` 替换 `python3`。

```sh
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip NativeBitSDK
python3 -B NativeBitSDK/scripts/nativebit.py new Counter
python3 -B NativeBitSDK/scripts/nativebit.py doctor Counter
python3 -B NativeBitSDK/scripts/nativebit.py check Counter
python3 -B NativeBitSDK/scripts/nativebit.py run Counter --target web
```

在打印的地址打开页面。点击按钮，确认计数从 0 变为 1。按 Ctrl+C 停止服务。macOS 或 Windows x64 可以去掉 `--target web` 运行桌面应用。其他模板见 [Gallery、Logviewer 和 Explorer](README.md)。

## 升级与回退

1. 保存 0.1.0 的应用源码、`nativebit.lock`、SDK ZIP 与工具链版本。用原 SDK 运行 `check PROJECT --locked`，确认可复建。在独立目录试用候选版。
2. 在应用副本的 `moon.mod` 中将 `"z23cc/nativebit@0.1.0"` 改为 `"z23cc/nativebit@0.2.0-rc.1"`。保留应用自己的 `version`。如有自定义平台入口，生成同类模板进行比较。旧 Elm 项目先完成 [Signal 迁移](README.md#升级到-signal)。
3. 用候选版执行下列命令。旧锁与新 SDK 不符时普通检查会警告，`--locked` 会拒绝。确认共享测试和目标应用正常后才执行最后两行。只有 `pin` 会更新锁文件。

```sh
python3 -B NativeBitSDK/scripts/nativebit.py doctor MyApp --target web
python3 -B NativeBitSDK/scripts/nativebit.py check MyApp
python3 -B NativeBitSDK/scripts/nativebit.py package MyApp --target web --out-dir Trial
python3 -B NativeBitSDK/scripts/nativebit.py pin MyApp
python3 -B NativeBitSDK/scripts/nativebit.py check MyApp --locked
```

4. 回退时同时恢复旧源码、旧锁和原 SDK。使用旧 SDK 重新运行 `check MyApp --locked`。不要把新版生成的锁覆盖到旧项目里。详见[快照与恢复](phase7.md#离线安装与恢复)。

## 发布前核对

每条记录附上候选提交、同一提交的 CI 链接、对应包的 SHA-256、设备和系统版本、UTC 时间及观察结果。更换候选构建后重新核对。已有主线结果仅作参考。

| 范围 | 仍需取得的证据 |
| --- | --- |
| 自动化 | 候选提交通过[跨平台 CI](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml)，核对源码 SDK、Windows 和 Web 验收包 |
| [Windows x64](windows-acceptance.md) | 实体双屏混合 DPI、跨窗口焦点、微软拼音、Narrator、DXGI 与同机对照。WARP 只覆盖离屏路径 |
| [Safari](web-acceptance.md) | 在 Mac 和 iPhone 或 iPad 上使用同一站点，检查画面、实际中文候选窗、单次提交与 VoiceOver 激活 |
| [macOS](device-evidence.md#macos-voiceover-错误无障碍核验) | 真实中文输入与滚动，VoiceOver 对单行和多行控件错误状态的朗读及清除 |

iOS 和 Android 原生宿主仍处于探针阶段，按[设备证据](device-evidence.md)单独评估。Safari 移动端验收只覆盖浏览器。
