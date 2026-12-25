# Linux 桌面

x86_64 的 Wayland 和 X11 共用 GTK 4.14 或更高版本、EGL 和 OpenGL ES 3。字体通过 Pango、HarfBuzz、Fontconfig、FreeType 和 Cairo 绘制。宿主动态链接系统库，归档不带这些库。请在要支持的最旧系统上构建，目标机需要兼容的 glibc、libstdc++ 和图形驱动。

| 系统 | 运行包（含 Mesa 软件驱动） | 编译另装 |
| --- | --- | --- |
| Ubuntu 24.04 | `libgtk-4-1 libsecret-1-0 libsoup-3.0-0 glib-networking ca-certificates libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri` | `build-essential pkg-config libgtk-4-dev libsecret-1-dev libsoup-3.0-dev libegl-dev libgles-dev` |
| Fedora | `gtk4 libsecret libsoup3 glib-networking libglvnd-egl libglvnd-gles mesa-libEGL mesa-dri-drivers` | `gcc-c++ pkgconf-pkg-config gtk4-devel libsecret-devel libsoup3-devel libglvnd-devel` |
| Arch | `gtk4 libsecret libsoup3 glib-networking libglvnd mesa` | `base-devel` |

构建需要 Python 3、MoonBit、C++17 和 glibc 2.36 以上版本。支持 Clang、GCC 13/14。GCC 15.1 至 16.2 在 `-O2` 下会误编译 MoonBit 生成的 C（[PR 128092](https://gcc.gnu.org/bugzilla/show_bug.cgi?id=128092)，GCC 17 已修复），使用 `MOON_CC=clang CXX=clang++` 切换。Ubuntu 24.04、GCC 13 和 llvmpipe 已在容器验证。Fedora、Arch 的包名供安装参考，未在这两个系统运行。

[网页视图](web-page.md#linux-接入和限制)按需加载 WebKitGTK 6.0。Ubuntu 24.04 运行该功能另装 `libwebkitgtk-6.0-4`，无需开发包。未安装时其他控件仍可用。组件目录第 310 页在本地显示离线报告。

## 独立应用

在 SDK 根目录执行。项目和输出目录应在 SDK 外，且事先不存在。

```sh
python3 -B scripts/nativebit.py new ../Counter
python3 -B scripts/nativebit.py doctor ../Counter --target linux
python3 -B scripts/nativebit.py probe ../Counter
python3 -B scripts/nativebit.py run ../Counter
python3 -B scripts/nativebit.py package ../Counter --target linux --out-dir ../dist
tar -xzf ../dist/counter-linux-x64.tar.gz -C ../dist
../dist/counter/counter
```

`probe` 无需显示服务器，会挂载 Counter、Gallery、LogViewer 或 Explorer 模板并验证首帧提交。Counter 还检查计数变化。运行时默认使用当前桌面，必要时指定 `GDK_BACKEND=wayland` 或 `x11`。源码仓库还可以一次打包 Counter、组件目录和工作台。

```sh
python3 -B scripts/package_linux_examples.py ../examples.tar.gz
tar -xzf ../examples.tar.gz -C ..
../nativebit/counter
../nativebit/catalog
../nativebit/catalog --workbench
```

## 启动与关联

在解压的应用目录运行 `sh install.sh`，卸载时在同一目录运行 `sh uninstall.sh`。保留这份归档以供卸载。自动更新会把新版的两个脚本放进应用目录，此后也可在该目录运行 `sh uninstall.sh`。两个脚本均可重复运行，只操作当前用户的文件，无需管理员权限或网络。程序、`nativebit.info` 和 `assets/` 安装到 `$XDG_DATA_HOME/nativebit/<应用标识>/`，默认使用 `~/.local/share`。命令链接放在 `~/.local/bin`。

脚本安装桌面入口、配置的图标和文件类型。有 `update-mime-database` 和 `update-desktop-database` 时刷新索引，否则可能需要桌面自行刷新。脚本不指定默认处理程序。URL 入口接收单个 URL。文件入口用 `%U` 接收一批本地路径或文件 URI。程序可更新主入口的一级启动任务。

若同名文件已存在且不属于此次安装，脚本退出并报告冲突。卸载只删除与归档一致的文件和仍指向本程序的命令链接，保留已修改的入口和资源。替换版本前请用原版本卸载。

## 桌面能力与验证范围

- Wayland 下，请在按键或点击后请求写入系统剪贴板。失去焦点或收到外部剪贴板更新后，要求系统确认的写入会返回失败，直到下一次输入。GTK 只能同步确认接收了请求，合成器没有最终确认信号。

- 窗口使用 GTK 装饰。统一标题栏由 GTK 放置窗口按钮，按桌面配置留出左右空间，双击、中键和右键操作遵循窗口管理器或 GTK 设置。弹层用 GtkPopover，不抢主窗口的键盘焦点。需要读取下层背景时退回窗内绘制。菜单栏在窗内，警告和错误对话框在标题中分别标记 ⚠ 和 ⛔。没有 macOS 式全局菜单栏。
- X11 可按工作区恢复窗口、定位托盘窗口、显示不激活的辅助面板，向窗口管理器请求置顶、跨桌面显示、隐藏任务栏按钮、最大尺寸和宽高比。管理器可忽略这些提示。Wayland 由合成器决定顶层位置、层级、辅助面板焦点和弹层翻转，工作区按整屏估算，不提供上述 X11 控制。两端都可按帧的透明像素设置输入区域，会增加读回成本。
- X11 只在窗口管理器声明 KDE 模糊区域协议时请求背景模糊，不和透明穿透共用。Wayland 和不支持协议的桌面使用应用的实色回退。未在实际 KWin 会话验证模糊效果。
- 提示框使用 GTK，提示音由桌面决定。分享通过 Email 门户打开邮件草稿，仅支持正文、链接或本地普通文件，需要用户自行发送。打印把已准备的 PDF 交给 GTK 4.14 打印对话框。无系统取色器和快速预览。
- 拼写检查按需加载 Enchant 2，缺少库或词典时不标错。英语词典示例为 Ubuntu 的 `libenchant-2-2 hunspell-en-us`、Fedora 的 `enchant2 hunspell-en-US` 和 Arch 的 `enchant hunspell-en_us`。
- [原生视图](host-views.md#在-linux-接入一个文本框)可嵌入 GTK 控件，不能与透明穿透或系统模糊共用。[媒体运行库](sound.md#linux-运行库)按需加载。[自动更新](package-app.md#linux-安装与回退)限当前用户可写的应用目录。
- GdkPixbuf 在线程池中解码 PNG、JPEG、GIF 和系统支持的 WebP，按 JPEG 的 EXIF 方向旋转。Ubuntu 的 WebP 加载器是 `webp-pixbuf-loader`。GIF 由系统合成。APNG、动态 WebP 共用 Windows 的分帧代码，在工作线程合成并缓存局部帧。AVIF 只解第一帧，需要可选的 `libavif-gdk-pixbuf` 加载器。符号图标从当前 GTK 主题读取，缺失时沿用矢量回退。可安装 Adwaita 主题和 SVG 加载器。
- `Ui::effect` 在共享的 EGL 上下文中后台编译，失败时保留填充。像素图支持最近邻放大。
- 触控板捏合通过 GTK 传递，Ctrl 加滚轮使用共享的缩放逻辑。X11 指针锁用鼠标抓取和重新居中，位移受桌面加速设置影响。Wayland 要求合成器同时支持 pointer constraints 和 relative pointer，可能需要点击授权，1.5 秒未授权会报告拒绝。CI 用嵌套 Weston 验证锁定，未在实体触控板验证。
- 文件读写、复制和分页枚举在同一后台队列执行。数据、缓存和临时目录分别用 GLib 的用户数据目录、缓存目录和运行目录，后接应用标识。递归监听用 inotify，每个子目录占一个系统监听名额，不跟进符号链接。目录改名、增删或事件溢出后重新登记并请求扫描。系统名额不足时监听会失败。
- 子进程使用独立进程组，主动脱离组的后代无法一并终止。交互终端用系统的 `/bin/sh` 和 POSIX PTY。WebSocket 使用 GIO 和系统 TLS，按条读取，不协商压缩，不跟随跳转。握手响应头上限为 64 KiB。
- TCP 与 WebSocket 共用 GIO。TCP 支持明文、连接时 TLS 和显式 StartTLS，按系统信任库校验证书和主机名。读写分别超时，升级时留在流中的字节进入 TLS 握手。
- 单实例通过会话 D-Bus 转交，服务不可用或未获确认时独立启动。无参数再次打开会报告当前窗口可见性。通知支持点击和按钮，未接入文本回复。角标、进度和提醒使用 Unity LauncherEntry，桌面可能忽略这些信号或启动任务。最近文档使用可执行文件的绝对路径写入 XBEL，清理时保留其他应用的记录。
- 全局快捷键仅支持 X11，按当前布局注册，忽略 Caps Lock 和通常位于 Mod2 的 Num Lock。Wayland 的快捷键门户需要异步用户授权，现有同步接口返回 ENOTSUP。登录启动只读写当前用户配置目录下的自有 autostart 条目，需稳定的程序路径与打包标识。
- 网络状态来自 GNetworkMonitor，键盘布局按下一次按键的组号刷新，不提供本地化名称。电量依赖 UPower，会话与睡眠依赖 login1。屏保激活状态不能代表物理显示器断电。系统和显示器抑制分别需要 login1 和 ScreenSaver 授权。
- HTTP 和 SSE 使用 libsoup 3，在 GTK 主循环中异步收发。程序没有使用 HTTP 时不会链接这个适配器。图片缓存遵循 `XDG_CACHE_HOME`（默认 `~/.cache`），Explorer 偏好保存在 `XDG_CONFIG_HOME`（默认 `~/.config`）下的 `nativebit-explorer`。
- 对话框使用 GTK 和可用的桌面门户。通知、托盘、无障碍和密钥需要会话 D-Bus 及对应服务。托盘要求 StatusNotifierWatcher，GNOME 可使用 AppIndicator 扩展。密钥使用 libsecret 和 Secret Service（如 GNOME Keyring），同步调用可能等待解锁。没有对应服务时需处理不可用的结果。
- GTK 通过 AT-SPI 暴露文本、范围、焦点和动作。表格行列数、位置、跨度、排序及当前项也写入可访问描述，兼容未转发这些关系的 GTK 版本。状态更新按序号播报一次，忽略模态框背后的更新。GTK 4.14 可以读取选区。使用 GTK 4.16 以上头文件构建时接入可见文字边界与按坐标定位，4.22 以上支持写入光标与选区。已在私有会话验证 Orca 生成的朗读文本，未验证语音输出。
- CI 使用 Xvfb（2 倍）和无屏 Weston（1 倍）。嵌套 Sway 已验证跨进程粘贴文本、拖出文件以及 125% 和 150% 缩放。放下后才生成的文件在 X11 和 Sway 的两个进程之间验证，未用真实文件管理器验证。GTK 4.14 的 GtkGLArea 此时按 2 倍分配，宿主直接按同样大小绘制，GTK 最后缩放一次，细线和文字仍可能稍软。尚未在真实 GNOME/KDE 会话验证 IBus 候选窗、桌面门户和面板，未测跨沙箱文件授权。

## 会话和通知

`run_signal_windows`、`run_signal` 接受 `shutdown_reason=() => "尚未保存"`。支持 Inhibit v3 会话监控的桌面在注销前发出退出投票。拒绝时提交原因，桌面决定是否继续。750 毫秒内未作决定时放行，恢复会话或退出时释放阻止请求。不提供该门户的环境只有应用内投票。窗口按所在显示器的刷新率推进，未知时按 60 Hz。

设备接入不等待 UPower 和 login1 的初始属性，首次读到有效值后通知。通知服务的权限查询返回 Undecided，系统能接受请求不代表用户允许展示。查询或发送后用 `@linux.notification_actions()` 读取最近一次服务声明的按钮能力。返回 `Some(false)` 时只发标题和正文。直接服务不存在时才尝试通知门户，门户不报告按钮能力，返回 `None`。
