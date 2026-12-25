# Package a standalone NativeBit app

From the root of a checkout or [extracted source SDK](sdk.md),
use `scripts/nativebit.py package` to build an external
project created with `scripts/nativebit.py new`. The project needs the format 1
`nativebit.json`, the matching SDK version in `moon.mod`, and the entry point
for the selected target. Use the same Python and MoonBit toolchain as
[`nativebit.py run`](../README.mbt.md#quick-start). Keep the application outside
the SDK directory. Counter, Gallery, Logviewer and Explorer use the same commands.

The original `scripts/package_app.py` entry point accepts the same arguments. The project, application output and any build logs should stay outside the extracted SDK.

## Build a target

```sh
python3 -B scripts/nativebit.py new ../counter
python3 -B scripts/nativebit.py doctor ../counter --target web
python3 -B scripts/nativebit.py check ../counter
# On macOS
python3 -B scripts/nativebit.py package ../counter --target macos --out-dir ../counter-macos
# On any supported Web build host
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../counter-web
```

On Windows, create the same Counter project first. Run this command in an
x64 Visual Studio developer shell with the Windows SDK.

```powershell
python -B scripts/nativebit.py doctor ../counter --target windows
python -B scripts/nativebit.py package ../counter --target windows --out-dir ../counter-windows
```

Each target uses `moon build --release --strip`. Select one target per invocation. The output directory must be new, and its
parent must exist. An existing directory, file, or symlink at the destination
is rejected. If staging fails, the tool removes the output directory it created.
The command prints the output path on success. The desktop app name comes
from the last component of the module name in `moon.mod`.

| Target | Build host | Output for `outside/counter` |
| --- | --- | --- |
| `macos` | macOS with Xcode command-line tools | `counter.app` with `Contents/Info.plist` and `Contents/MacOS/counter`, built for the toolchain's architecture and deployment target |
| `windows` | Windows x64 with MSVC | `counter.exe`, linked with the NativeBit host and using Windows system libraries |
| `web` | A host that supports the MoonBit `wasm-gc` build | `index.html`, `app.mjs`, `web.wasm`, and the SDK's browser runtime modules under `js/`, plus `files.mjs` and `files-worker.mjs` for Explorer |

By default on macOS the packager removes local symbols from the executable and signs the finished bundle ad hoc. Ship only `counter.app` and keep the matching unstripped `symbols/counter` from the same output directory for crash reports. Check the UUID with `/usr/bin/dwarfdump --uuid symbols/counter`, then run `atos -o symbols/counter -l <load-address> <address>` using the addresses in the report.

## 签名与安装包

默认仍生成本地开发包。发布时在相应系统上运行，签名身份只通过命令行指定。单独传 `--identity` 会签署并验证应用。指定安装包时必须提供签名身份。工具缺失、签名或验证失败、公证未获接受、票据装订或验证失败都会返回非零状态并移除这次创建的输出目录。Linux 和 Web 不接受这些选项。

### macOS

```sh
NATIVEBIT_NOTARY_PROFILE=distribution python3 -B scripts/nativebit.py package ../counter \
  --target macos --out-dir ../release-mac --identity "Developer ID Application: Example (TEAMID)" --dmg --notarize
```

用钥匙串中证书的完整通用名或 40 位 SHA-1 指纹。应用使用强化运行时、安全时间戳和已声明的摄像头、麦克风权限。`--dmg` 生成只包含应用的签名磁盘映像，符号文件留在输出目录。`--notarize` 会把该映像上传到 Apple，等待接受后将票据装订到 DMG 并验证。省略它不会提交公证。

优先使用预先通过 `xcrun notarytool store-credentials` 保存的钥匙串配置名 `NATIVEBIT_NOTARY_PROFILE`。也可由 CI 的机密管理器注入 App Store Connect 团队密钥的三个环境变量 `NATIVEBIT_NOTARY_KEY`（完整的多行 PEM 内容）、`NATIVEBIT_NOTARY_KEY_ID` 和 `NATIVEBIT_NOTARY_ISSUER`。打包命令在构建前将这些变量从子进程环境中移除。为满足 notarytool 的路径参数，密钥内容只在提交期间写入系统 /tmp 下权限为 0600 的随机临时文件，退出该步骤即删除。请勿在项目文件、命令行或日志中填写密钥。

### Windows x64

```powershell
python -B scripts/nativebit.py package ../counter --target windows --out-dir ../release-win `
  --identity $env:SIGNING_THUMBPRINT --msix --publisher "CN=Example" `
  --timestamp-url $env:TIMESTAMP_URL
```

在带有 Windows SDK 的 x64 开发者命令行中运行。指定当前用户个人证书存储区中代码签名证书的 40 位 SHA-1 指纹。发布者须与证书的 Subject 一致。SignTool 使用 SHA-256 先签 EXE，再签 MakeAppx 生成的 MSIX，两次均以 `verify /pa` 校验。证书链须受信任。脚本不会导入证书或更改信任。

正式发布建议把 `TIMESTAMP_URL` 设为证书颁发机构提供的 HTTP 或 HTTPS 时间戳服务地址。`--timestamp-url` 让 [SignTool](https://learn.microsoft.com/windows/win32/seccrypto/signtool) 为 EXE 和 MSIX 请求 RFC 3161 时间戳，摘要算法为 SHA-256。没有默认服务器。省略该选项时，签名证书过期后签名将无法通过验证，MSIX 也将无法安装。

包名取自 `app.identifier`（3 到 50 个字符）。升级时递增 `app.build`，首段 1 到 65535，后两段可省略，每段不超过 65535，补零至四段。例如 `2.3` 生成 `2.3.0.0`。安装包保留应用的图标和资源，省略指向构建目录的 associations.reg。打包不会运行、安装应用或提交商店。

## 网页静态首屏

公开展示页可以把文字、标题、链接、背景盒和图片直接写进 index.html。浏览器禁用脚本或 Wasm 尚未下载时也能阅读。

```sh
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../site --first-frame
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../small --first-frame 390x844,1280x800
```

用 Node.js 22 或更新版本和已安装的 Chrome、Edge 或 Chromium。可以把浏览器可执行文件的路径写入环境变量 `NATIVEBIT_CHROMIUM`。未启用时打包不需要这些工具。只适用于标准单画布 `startApp` 入口。
打包器在临时配置中运行应用，阻止外部资源请求，使用 UTC 1970 年元旦零点的 JS 墙钟和固定的 Math.random 序列，等待首帧和字体就绪。请用相同系统、浏览器和字体复现构建。**打包时的内容会原样写进页面**。不要对含登录内容、密钥或私人信息的页面开启此选项。应用仍可能使用其他时间源、随机源和异步数据。

默认采集 390×844、820×1180、1440×900 三个视口的浅色和深色主题。最多八个不同宽度，宽高各 1 到 4096。网页按系统明暗偏好选用不超过当前宽度的最宽样本，比最窄样本还小时选最窄的。左上对齐，原尺寸显示，背景铺满，多余部分裁掉。只在视口与样本一致且应用初始内容、字体一致时保证布局不跳，文字边缘可能有抗锯齿差异。没有选中的样本用 `display:none` 隐藏。
静态层不能编辑或操作应用。输入框的内容不导出。页面原有输入框和画布不会被替换，首次成功提交立即移除静态层，焦点在静态链接上时交给画布。保留标题级别，链接需在无障碍链接节点中带网址，只有回调时只显示文字。视频、动态效果、复杂变换和原生控件不复刻。

新增 HTML 和 CSS 合计最多 gzip 40 KiB。超出时先省略图片，仍超出就打包失败，不截断文字。应用字体继续使用页面的 `@font-face`，通过字体端口注册的二进制字体另存一份相同字节的资源，请完整发布 js 目录并确认字体允许分发。新增样式集中在一个 `<style>` 中。内容安全策略需允许该样式块的哈希或部署时添加的 nonce，允许 `font-src 'self'` 和 `img-src 'self' data:`。运行应用还需允许同源模块和 Wasm 编译。

## Rebuild against a pinned SDK

After validating an application with an extracted SDK, [record the snapshot](sdk.md) once. To reproduce it, use the SDK that matches the project's `nativebit.lock`. Keep the original ZIP and the lock with the source distribution.

```sh
python3 -B scripts/nativebit.py doctor ../counter --target web --locked
python3 -B scripts/nativebit.py check ../counter --locked
python3 -B scripts/nativebit.py package ../counter --target web --out-dir ../counter-rebuilt --locked
```

An SDK mismatch stops the build before compilation. Restore the correct extraction and retry. A lock does not select the compiler, sign the output or guarantee identical native binaries across machines.

## Run the packaged Explorer

For a project created with [`--template explorer`](phase6.md#运行-explorer),
choose the commands for the host you are using. Desktop users can omit
`--open` to start with the sample workspace and use **Open files** or drop files.

```sh
# macOS
python3 -B scripts/nativebit.py package ../Explorer --target macos --out-dir ../Explorer-macos
../Explorer-macos/explorer.app/Contents/MacOS/explorer --open README.mbt.md
```

```powershell
# Windows x64
python -B scripts/nativebit.py package ../Explorer --target windows --out-dir ../Explorer-windows
..\Explorer-windows\explorer.exe --open README.mbt.md
```

```sh
# Web
python3 -B scripts/nativebit.py package ../Explorer --target web --out-dir ../Explorer-site
python3 -m http.server 8000 --bind 127.0.0.1 --directory ../Explorer-site
```

Open `http://127.0.0.1:8000/`, select a UTF-8 file and check that its name
appears in the workspace. Press Ctrl+C in the terminal to stop the server.
For a repeatable check, run the [Explorer browser replay](../bench/web/README.md#explorer-replay).

## Deployment contents

Serve the Web directory over HTTP or HTTPS on a static host. Use
`application/wasm` for `.wasm` and a JavaScript MIME type for `.mjs`, and use a
browser with WebAssembly GC support. The output can also be served at a URL
subpath because its generated asset URLs are relative.

Ship the whole site from one build. Each template includes six host modules
under `js/`. Explorer adds two modules beside `app.mjs`, for eleven files in
total. The packager copies `files-worker.mjs` when present and checks for
the literal Worker or URL references used by the template. Older FileReader-only
entries can still package without it. A worker startup failure makes Explorer
use FileReader on the main thread. A successful import alone does not establish
that the worker ran. See the [Web entry contract](../platform/web/WEB_ABI.md#5-explorer-template).

Applications using the [optional HTTP adapter](../platform/web/WEB_ABI.md#6-optional-http-transport) must reference `./js/http_client.mjs` from `web/app.mjs`. The CLI then adds `js/http_client.mjs` from the SDK to the site. A reference to `./js/image_decoder.mjs` adds the [image decoder](../platform/web/WEB_ABI.md#11-optional-image-decoder) in the same way. The CLI checks the shared host modules and the target entry before compiling. Keep the JS and Wasm files from the same build together.

### Link preview text (`page`)

Link previews are fetched without running any script, so the text a preview shows must already be in `index.html`. An optional `page` object in `nativebit.json` declares it:

```json
{ "format": 1, "page": {
  "description": "Count things, together.",
  "image": "cover.png",
  "language": "en",
  "url": "https://example.com/counter"
} }
```

All four fields are optional. Web packaging writes the description as `description` and `og:description`, the page's existing `<title>` as `og:title`, the image as `og:image`, the URL as `og:url`, `summary_large_image` (or `summary` without an image) as `twitter:card`, and `language` as the `<html lang>` value. Every value is escaped. `description` is printable text of at most 320 characters; `language` is a BCP 47 tag; `url` is an absolute HTTP(S) URL.

`image` is either an absolute HTTPS URL, used as written, or the name of a file in the project's `web/` directory, which packaging copies into the site; a project file requires `page.url`, because crawlers do not resolve relative image URLs. A page without a `page` object produces an `index.html` that is byte-for-byte identical to today's.

Packaging copies the compiled application and the listed Web deployment files.
Project source trees, SDK source trees, build caches, and user data directories
stay outside the output. Native entry points should use the system libraries
and statically linked dependencies. Dynamic libraries require separate packaging.

## 应用图标和随包文件

在项目的 `nativebit.json` 中可任选以下两项，路径从项目目录算起。省略时保留原来的输出。

```json
{"format":1,"app":{"icon":"art/icon.png"},"assets":"assets"}
```

图标使用 1024 × 1024 的正方形 PNG。macOS 在签名前生成 AppIcon.icns，Windows 在 EXE 中存放 16 到 256 像素的图标，Web 使用同一张图作为网站图标和触屏图标。

随包目录最多 4096 个文件，共 256 MiB。相对路径按 / 分段，使用英文字母、数字、空格、点、下划线或连字符。每段不能以点开头或以点、空格结尾。禁止 Windows 设备名、大小写冲突、符号链接和目录联接。macOS 放在 Contents/Resources/assets，Web 放在站点的 assets，Windows 放在 EXE 旁边的 assets- 加 16 位内容哈希目录。分发时保留此目录，更新时先放入新版目录，再替换 EXE。旧版仍可使用原目录。

从 services/launch 导入 @launch。桌面端从 platform/services/launch、Web 从 platform/web_services/launch 导入 @host。调用 `@launch.asset("font/Regular.ttf", info?=@host.app_info().to_option())` 得到可选文件路径或 Web URL，不会检查文件是否存在。直接用 moon run 时省略 info，从工作目录的 assets/ 读取。命令行 run 和 dev 读取配置的目录。

This command creates local build output without launching the application.
Store submission and deployment are separate steps.

### Notification prerequisites

A macOS app needs a bundle identifier. Windows desktop toasts require a separately installed current-user Programs shortcut named `<AppUserModelID>.lnk` targeting the executable, with that AppUserModelID and a stub ToastActivatorCLSID, plus the registered launch scheme. Neither the build nor the runtime creates shortcuts or imports the registry file. Web staging copies the notification worker to the site root when the entry imports `./js/notify.mjs`. The app registers it explicitly. See [系统通知和应用图标](system.md#系统通知和应用图标).

## 桌面应用的签名更新

macOS、Windows 和 Linux 的应用可以检查、下载、安装更新，失败时回退。没有配置更新的应用仍按原方式打包。使用 OpenSSL 生成密钥，路径必须在 Git 工作树和项目以外。用交互提示输入口令，或在 CI 中通过秘密变量 `NATIVEBIT_UPDATE_PASSPHRASE` 提供。备份加密的 PKCS#8 私钥和口令，分开保管。

```sh
python3 -B scripts/nativebit.py update-keygen "$HOME/update.pem"
```

把输出的公钥填入项目 `nativebit.json` 的 `updates.publicKey`。同级 `updates.feed` 是对应平台与架构的 HTTPS 清单直链，例如 `https://example.org/mac/arm64/latest.json`。保持 `app.identifier` 不变。在 `moon.mod` 中递增三段数字版本。重新打包初始版和新版。Windows 将应用信息和更新配置嵌入 EXE，macOS 采用包内资源。应用的代码签名独立于清单签名。macOS 发行前须用 Developer ID 签名并公证，临时签名无法发布更新。

在各自的系统上打包整个应用。下例在 macOS 上运行，Windows 改用对应的 EXE，Linux 改用打包生成的 `*-linux-x64.tar.gz`。生成清单可在单独的签名机上进行，输出路径须为空。

```sh
python3 -B scripts/nativebit.py update-archive dist/counter.app counter-1.2.3.zip
python3 -B scripts/nativebit.py update-manifest counter-1.2.3.zip --key "$HOME/update.pem" --out latest.json
```

先上传 ZIP（仅存储，最大 256 MiB），再在同一目录发布单个清单文件。前 128 个十六进制字符表示签名 r||s，紧跟一个 LF 和已签名的原始 JSON 字节。不要改写清单或换行。可加 `--expires` 指定 UTC Unix 秒，默认不过期。旧服务器响应可能掩盖新版本。换密钥必须换清单地址。回退过的最高版本及以下版本不会再次提供。换密钥时，用旧密钥签发包含新公钥及新地址的过渡版，保留旧地址供落后版本升级。

`platform/updates` 的 `current()` 从本应用读取配置。`updates.Package::check` 接收整个清单文件的字节、验证函数 `platform/updates.verify` 和当前 UTC 秒。先用 P-256 和 SHA-256 验证原始字节，再检查应用、平台、版本和期限。没有新版本或已回退的版本返回 `Ok(None)`，不支持的平台使用 `updates.unsupported`。

应用可用 `platform/updates.desktop(driver, scope, send)` 创建客户端。`send` 来自桌面 HTTP 端口的 `bind`。三个桌面端自动记录回退过的最高三段版本号。`rollback=` 只能进一步提高门槛。创建后不联网。先调用 `client.check()`，界面通过 `client.state()` 读取状态。测试和目录示例可用 `updates.fake(scope)` 模拟一个可下载版本，不访问网络或磁盘。需要自定义传输、时钟和存储的测试用 `updates.connect(scope, source)`。

- `Nothing` 表示空闲或没有新版。`Checking` 成功后，`Available(offer)` 提供版本和大小。只有此时调用 `client.download()` 才会开始下载。
- 两次请求均禁止重定向，要求服务器直接返回 200 且不带 Content-Encoding。清单上限 16 KiB。压缩包从同目录获取，按块写入应用旁的随机暂存目录。`Downloading(received, total)` 按已写入的字节计数。
- 后台线程核对 SHA-256，按打包器的路径规则解开仅存储的 ZIP，核对内置更新配置的应用标识、平台、版本和清单期限。`Ready(offer)` 在 macOS 上还要求新版符合当前应用的指定签名要求，签名覆盖的应用标识和版本也必须相符。Windows 会核对 EXE 内嵌资源和资源目录，已签名的安装还要求新版通过 Authenticode 验证。
- `Failed(reason)` 表示失败。`client.cancel()`、重新检查或销毁作用域会停止请求并清理暂存目录。若后台校验正在进行，线程退出时完成清理。已经安排的安装可以跨过窗口作用域的销毁，仍可用取消或重新检查撤销。

### 更新窗口

`updates/prompt` 在客户端之上提供现成的对话框，包含版本、更新说明、跳过、稍后、下载进度、立即重启或退出时安装，失败后可以重试。各端共用，在有弹层的窗口里挂载一次。不导入这个包的应用不会增大。

```moonbit
let window = @prompt.prompt(ui, sc, 900UL, client,
  app="Notes", version="1.0.0",
  install=client.installer(manager),
  notes=version => notes.get(),
  skipped=() => skipped.get(),
  on_skip=version => skipped.set(version))
window.check_quietly()
```

- 启动时用 `check_quietly()`，只有发现未跳过的新版才打开。没有新版、检查失败和已跳过的版本都不提示。菜单里的“检查更新”用 `check()`，每种结果都会显示，已跳过的版本也会再次列出。跳过或稍后之后再检查，会重新询问服务器。
- `notes` 按版本返回 Markdown，由应用提供，清单不含说明。可以读信号，内容到达后自动显示，空字符串不占位置。链接交给 `on_link`，应用检查后再打开。
- 跳过的版本由应用保存，例如用 `services/store` 按名称写入。不传 `on_skip` 就不显示跳过按钮。
- 桌面传入 `client.installer(manager)`。按钮在窗口轮次之外触发，不能直接调用 `install_and_restart`，它会用 `manager.next_turn` 等到下一轮。自定义 `install=(restart, answer) => …` 时须调用一次 `answer`，传入假时窗口提示安装没有开始。关闭守卫拒绝退出后更新仍然就绪，再次调用 `check()` 会回到安装这一步。
- 焦点先落在不改变任何东西的按钮上。Esc 等于稍后，在检查和下载时等于取消。文字随 [`ui.with_words`](language.md#组件的默认文案) 翻译，穷举匹配 `WidgetText` 的应用需补上 `Cancel` 和 `Update*` 分支。

### macOS 安装与回退

各版本都要链接 `platform/updates`，使用 `run_signal_windows`。应用及其目录必须允许当前用户更新，不请求提权。新增的失败原因有 `NotWritable`（无法创建暂存文件）、`Translocated`（系统隔离运行）和 `CodeSignature`（包括未签名和临时签名）。穷举匹配 `Failure` 的应用需要处理这三项。

在 `Ready` 时从 `on_turn` 调用 `client.install_and_restart(manager)`。返回真表示已发起退出表决。等各窗口处理完在途帧后，任一关闭守卫拒绝都会保留窗口和 `Ready`。全体同意且窗口正常关闭后，再次检查有效期，原子交换两个应用包，关闭单实例服务，再启动新版。旧进程等待首帧实际显示，最多 60 秒。新版提前退出或超时，旧进程等新版结束后恢复并启动备份。

也可调用 `client.install_on_quit(manager)`。正常退出时才交换，不启动新版。首次显示画面后清除备份。连续两次启动未显示画面，第三次会在单实例选举和应用入口之前恢复旧版。如果系统连新版进程都无法加载，计数器无法运行，需要手动恢复。备份在应用旁的隐藏目录 `.nb-update-XXXXXX/candidate.app` 内。

如果登录时只进入托盘，或锁屏、窗口被遮挡时可能收不到首帧通知，请在应用完成初始化、可以正常使用后调用 `platform/updates.confirm()`。它与首次显示画面的确认效果相同，重复调用无影响。不要在初始化前确认。重启时若更新已过期或交换失败，会重新打开未改动的应用。

新版由旧进程启动。macOS 是否会把麦克风、文件访问等权限归到新版应用，尚未用 Developer ID 签名的发行版验证。

### Linux 安装与回退

退出表决、60 秒重启监护、`confirm()` 和两次未确认后的回退与 macOS 相同，X11 和 Wayland 都以首次显示的画面为准。新版在应用目录旁的 `.nb-update-XXXXXX/` 中解开，再用一次改名整体交换两个目录，任何时刻断电，原位置都是完整的旧版或新版。用户给目录起的名字和指向它的符号链接保持不变。

- 应用目录须归当前用户所有，它和上级目录都可写，并在同一文件系统上。不满足时在下载前返回 `NotWritable`，AppImage 和 Flatpak 也一样。检查不看路径，装在 `/usr` 或 `/opt` 的应用通常归 root 所有，所以会被拒绝。
- 应用目录只能含打包器放入的名称，下载前和替换前各查一次，有其他文件就不更新。`assets` 里的一切，以及以应用标识开头的 `.png`、`.xml`、`.desktop` 都算应用自己的，更新时随旧目录删除。用户数据请放到[应用目录](linux.md#桌面能力与验证范围)以外。
- 两个实例同时退出时只有一个安装。从应用目录内启动时，新版在新目录的同一位置启动。更新后还没打开过就卸载，会一并删除保留的旧版。
- 验签用系统的 `libgnutls.so.30`，GTK 4 的常见发行版都已安装，缺少时返回 `Unsupported`。目前只支持 x86-64。各版本的可执行文件名必须一致。
- 更新只替换应用目录，不刷新桌面入口、图标和文件类型。这些内容有变化时，请让用户先卸载，再用新版归档安装。
- 另一个实例仍在运行时，它的旧文件会保留到退出以后。

### Windows 安装与回退

与 macOS 使用相同的安装、退出表决、60 秒重启监护和两次未确认后的回退规则。窗口未显示时同样需要在应用就绪后调用 `platform/updates.confirm()`。无签名的安装依赖已签名的清单。签名证书可以续换。最高回退版本保存在 EXE 旁的 `.exe.nb-rollback` 文件中。

目录必须允许当前账户写入。先核对按内容命名的资源目录，已有目录只校验和复用。先放好新资源，再用 `ReplaceFileW` 替换 EXE。如果系统不允许，会先把旧 EXE 移到旁边的随机暂存目录，再把新版移到原位。两次移动之间中断，或退出安装后新版根本无法加载时，可能需要手动从 `.nb-update-*/!old-版本.exe` 恢复。确认后等待旧进程退出再清理备份。如果同一目录有其他 EXE，会保留可能共享的旧资源。
