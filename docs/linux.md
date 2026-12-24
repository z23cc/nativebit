# Linux 桌面

x86_64 的 Wayland 和 X11 共用 GTK 4.14 或更高版本、EGL 和 OpenGL ES 3。字体通过 Pango、HarfBuzz、Fontconfig、FreeType 和 Cairo 绘制。宿主动态链接系统库，归档不带这些库。请在要支持的最旧系统上构建，目标机需要兼容的 glibc、libstdc++ 和图形驱动。

| 系统 | 运行包（含 Mesa 软件驱动） | 编译另装 |
| --- | --- | --- |
| Ubuntu 24.04 | `libgtk-4-1 libsecret-1-0 libsoup-3.0-0 glib-networking ca-certificates libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri` | `build-essential pkg-config libgtk-4-dev libsecret-1-dev libsoup-3.0-dev libegl-dev libgles-dev` |
| Fedora | `gtk4 libsecret libsoup3 glib-networking libglvnd-egl libglvnd-gles mesa-libEGL mesa-dri-drivers` | `gcc-c++ pkgconf-pkg-config gtk4-devel libsecret-devel libsoup3-devel libglvnd-devel` |
| Arch | `gtk4 libsecret libsoup3 glib-networking libglvnd mesa` | `base-devel` |

构建需要 Python 3、MoonBit、C++17 和 glibc 2.36 以上版本。支持 Clang、GCC 13/14。GCC 15.2 在 `-O2` 下会误编译 MoonBit 生成的 C，使用 `MOON_CC=clang CXX=clang++` 切换。Ubuntu 24.04、GCC 13 和 llvmpipe 已在容器验证。Fedora、Arch 的包名供安装参考，未在这两个系统运行。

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

`probe` 在无窗口环境验证 Counter。运行时默认使用当前桌面，必要时指定 `GDK_BACKEND=wayland` 或 `x11`。源码仓库还可以一次打包 Counter、组件目录和工作台。

```sh
python3 -B scripts/package_linux_examples.py ../examples.tar.gz
tar -xzf ../examples.tar.gz -C ..
../nativebit/counter
../nativebit/catalog
../nativebit/catalog --workbench
```

## 桌面能力与验证范围

- 窗口使用 GTK 装饰。Wayland 无法自由定位顶层窗口，不提供不激活的辅助面板或系统菜单栏。暂不支持音视频播放、嵌入原生视图、自动更新和系统文件关联，不需要 GStreamer。应用图标注册和发行版安装包由分发方处理。
- GdkPixbuf 在线程池中解码 PNG、JPEG、GIF 和系统支持的 WebP，按 JPEG 的 EXIF 方向旋转。Ubuntu 的 WebP 加载器是 `webp-pixbuf-loader`。GIF 的局部帧由系统合成，未验证 APNG、动态 WebP 或 AVIF。符号图标从当前 GTK 主题读取，缺失时沿用矢量回退。可安装 Adwaita 主题和 SVG 加载器。
- 文件读写、复制和分页枚举在同一后台队列执行。数据、缓存和临时目录分别用 GLib 的用户数据目录、缓存目录和运行目录，后接应用标识。递归监听用 inotify，每个子目录占一个系统监听名额，不跟进符号链接。目录改名、增删或事件溢出后重新登记并请求扫描。系统名额不足时监听会失败。
- 子进程使用独立进程组，主动脱离组的后代无法一并终止。交互终端用系统的 `/bin/sh` 和 POSIX PTY。WebSocket 使用 GIO 和系统 TLS，按条读取，不协商压缩，不跟随跳转。握手响应头上限为 64 KiB。
- HTTP 和 SSE 使用 libsoup 3，在 GTK 主循环中异步收发。程序没有使用 HTTP 时不会链接这个适配器。图片缓存遵循 `XDG_CACHE_HOME`（默认 `~/.cache`），Explorer 偏好保存在 `XDG_CONFIG_HOME`（默认 `~/.config`）下的 `nativebit-explorer`。
- 对话框使用 GTK 和可用的桌面门户。通知、托盘、无障碍和密钥需要会话 D-Bus 及对应服务。托盘要求 StatusNotifierWatcher，GNOME 可使用 AppIndicator 扩展。密钥使用 libsecret 和 Secret Service（如 GNOME Keyring），同步调用可能等待解锁。没有对应服务时需处理不可用的结果。
- GTK 通过 AT-SPI 暴露文本、范围、焦点和动作。GTK 4.14 的文本坐标及设置选区能力有限。已在私有会话验证 Orca 生成的朗读文本，未验证语音输出。
- CI 使用 Xvfb（2 倍）和无屏 Weston（1 倍）。Weston 13 无屏后端只接受整数缩放，未验证分数缩放。尚未在真实 GNOME/KDE 会话验证 IBus 候选窗、Wayland 跨应用粘贴和拖放、桌面门户及面板。
