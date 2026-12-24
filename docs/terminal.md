# Local terminal

NativeBit provides a reusable terminal screen model and a desktop pseudo-terminal (macOS/Linux PTY or Windows ConPTY). The PTY starts an interactive local shell for a developer tool. The renderer and window lifecycle belong to the application.

## Run the macOS demo

From the repository root, with MoonBit and the macOS developer tools installed, run:

```sh
bash scripts/build_macos_host.sh
moon run examples/terminal_demo --target native --deny-warn
```

Type commands directly into the terminal. Enter submits input to the shell, arrows move the command-line cursor or recall history, Control-C interrupts the foreground command, and Command-V pastes text into the PTY. Scroll with the mouse or use Shift-Page Up and Shift-Page Down to browse scrollback. Input returns to the live screen. Drag the window edge to change the terminal's rows and columns. Run `exit` to see the exit status, or close the window to tear down the session.

Try these commands to exercise output, color, and resizing:

```sh
printf '\033[32mgreen\033[0m normal\n'
stty size
sleep 10
```

Press Control-C during `sleep`. Resize the window and run `stty size` again to confirm the new dimensions.

The automated smoke opens the NativeBit window, passes text and Enter through the demo's input adapter, checks the shell output and exit status, waits for the final frame to be accepted, and closes the window:

```sh
moon run examples/terminal_demo --target native --deny-warn -- --smoke
```

Run the package gates independently:

```sh
moon check terminal --target all --deny-warn
moon test terminal --target all --deny-warn
moon test packages/nativebit/platform/macos/pty --target native --deny-warn
moon build examples/terminal_demo --target native --deny-warn
```

## 交互终端

```mbt
let term = @terminal.Terminal::new(24, 80)
let view = ui.terminal_input(sc, parent, 3UL, term, viewport_h=320.0,
  on_input=enqueue_bytes, on_resize=resize_session)
```

视图按字体和可见区域调整网格，回调参数依次为行数、列数。应用负责字节流。Web 端可把 WebSocket 二进制消息交给 `term.feed(bytes)`，把 `on_input` 收到的字节发回服务端，按双方约定传输尺寸。每帧合并刷新，只重建变动的可见行。读写队列要有上限，满时暂停上游。视图会取出并发送模型的应答。

Tab 交给程序，Ctrl+Tab 移到下一个控件，Ctrl+Shift+Tab 返回上一个。应用可用纯函数 `shortcut` 查询快捷键，返回 `Some(action)` 时只执行应用动作。其余可编码的键由终端接收，包括 Ctrl、Alt、方向键和 F1–F12。Command 和未匹配的键继续交给应用。系统和浏览器保留键可能不会到达控件。输入法只发送提交后的文字，尚未支持 Kitty 键盘协议。

macOS 上 Option 加字符键默认输入当前键盘布局的文字，也可用重音死键。设 `option_as_meta=() => true` 才发送 ESC 加原键。Option 加方向键、退格或回车仍发送转义序列。Windows 上 Alt 是 Meta，AltGr 输入文字。

Windows 用 Ctrl+Shift+C / V 复制、粘贴。有选区时 Ctrl+C 复制并清除选区，再按一次中断程序。macOS 用 Command+C / V。粘贴前保留制表符、把换行统一为 CR，去除 ESC 等其他控制字符，再按程序要求加上粘贴边界。程序可开启焦点报告及 SGR 1006 鼠标报告（主键、移动、滚轮）。同一格内的连续移动只报告一次。按住 Shift 拖动始终选择文本。备用屏幕未启用鼠标报告时，滚轮每格发送三个方向键，程序可用 CSI ? 1007 l 关闭。传入 `motion` 且未开启减弱动态效果时，闪烁光标才会闪动。

## 只读终端输出

```mbt
let term = @terminal.Terminal::new(24, 80, scrollback=500, scrollback_bytes=8388608)
let view = ui.terminal_view(sc, parent, 3UL, term, viewport_h=320.0)
term.feed(bytes)
```

应用负责提供字节、改变屏幕大小和结束输入。视图显示历史和当前屏幕，支持选择、复制、查找、暂停跟随和跳到末尾，返回与[日志](diff-log.md)相同的 `LogView`，可传 `palette`。它不创建进程、不处理终端输入，也不显示光标。

`length()` 包括屏幕，`history_length()` 只算历史。`output_line(i)` 按从旧到新的顺序返回带样式的快照，`first_key()` 给出最早行键。屏幕行滚入历史时键不变。`subscribe` 订阅每次输入、结束和实际尺寸变化，返回取消订阅的函数。

历史同时受行数和字节预算约束，行数默认 10,000，最多 100,000。`scrollback_bytes` 默认及上限均为 32 MiB，任一限制为零就不保留历史。每行按 64 字节加每个 UTF-16 码元 4 字节、每段样式 96 字节计算，链接按每个 UTF-16 码元另计 4 字节，和具体运行时的堆占用有差异。按最旧行优先淘汰，单行过大时连同更早的行一起丢弃。当前屏幕独立限制在 300 × 500 个格子内。

## Embed a terminal

Import `z23cc/nativebit/terminal` for the shared model and `z23cc/nativebit/platform/pty` from either native desktop entry point. Give each terminal its own `Terminal` and `Session`. Use the same initial row and column counts for both.

1. Call `Session::start(rows, columns)` after the user's request to open a terminal and arrange to call `close()` on every dismissal or error path.
2. Encode keyboard input with `terminal.encode_key`. Use `Key::Text` for committed text and a key variant for navigation, Enter, or a control character. Pass the encoded bytes to `Session::write`. It accepts at most 16 KiB of the bytes in one call and returns the accepted count. If the result is short or zero, resume from the returned count with the optional `offset` on a later UI turn. Keep the pending input queue bounded and preserve its order.
3. Poll `Session::read()` on the window's event loop and call `Terminal::feed(bytes)` before inspecting status. A read delivers up to 16 KiB. Empty output can mean either idle or end of stream. Keep reading through `Draining` and stop on `Exited(code)`. Call `Terminal::finish()` once to flush any partial UTF-8 at end of stream. The shell's exit status is its ordinary numeric status, or 128 plus the terminating signal.
4. Convert the viewport to a grid using the font's measured advance and your line height. Call `Session::resize(rows, columns)` and `Terminal::resize(rows, columns)` together. Grid dimensions are clamped to 1–300 rows and 1–500 columns. The model preserves cells that fit and does not reflow earlier lines.
5. Draw `Terminal::screen()` as top-to-bottom rows of styled cells. The snapshot is independent of later edits. Draw the cursor from the zero-based `cursor()` coordinates and `cursor_visible()`. Use `transcript()` for plain text history followed by the visible rows, with trailing spaces removed. History defaults to 10,000 lines under a 32 MiB budget.

## 桌面会话

将 `z23cc/nativebit/platform/pty` 导入为 `@pty`。每个窗口建立自己的会话，用窗口作用域关闭整个会话。原 macOS 包仍导出三个类型。若以前写了 `@pty.Exited(code)` 等带包名的构造器，请改用共享包或写成 `@pty.Status::Exited(code)`。

```mbt
let shell = @pty.Session::start(24, 80)
sc.on_cleanup(() => shell.close())
```

Windows 10 1809 起，使用系统目录的 `cmd.exe /D`，不执行 AutoRun。子进程继承当前目录和环境。输入缓冲 16 KiB，输出缓冲 256 KiB。写入返回已排队的字节数，连续调整大小只提交最新尺寸。异步 I/O 错误在读取时报告。窗口关闭时先终止作业中的进程树，再排空输出并关闭伪控制台。进程退出码按 32 位有符号整数返回。若未挂接交互视图，每次 `feed` 后应将 `take_replies()` 的结果排入发送队列，避免程序启动时等待设备应答。

### macOS

Use the native session from one thread and give it ownership of waiting for its shell process. Reads, writes, resize and status polling avoid waiting for child output or exit. Explicit close hangs up the PTY and terminates and reaps the shell. Processes that detach from the terminal or survive terminal hangup can outlive the session. The shell inherits the application's working directory and uses a small environment with fixed system PATH, UTF-8 locale, no shell startup files, no readline configuration and no saved shell history. It runs with the local user's permissions.

## Terminal behavior

The model supports incremental UTF-8, CR, LF, backspace, tabs, delayed wrapping, scrolling, basic cursor movement and save/restore, erase operations, cursor visibility and SGR styles. SGR supports ANSI, indexed and RGB colors, bold, underline and inverse. The demo renders bold as a brighter ANSI foreground for base palette colors.

## 屏幕和控制序列

主屏使用稳定行键。用 `row_version(index)` 与行键一起判断该行是否需要重绘。`?1049` 进入独立的备用屏幕，退出时恢复主屏和光标。支持滚动区域、反向换行、行和字符的插入、删除与移动。`modes()` 提供应用光标键、焦点、鼠标和粘贴模式及光标形状。

`Cell` 字面量新增 `width` 和 `suffix`，普通单格分别填 `1` 和 `""`。`character` 保留首字符，`text()` 返回完整文本。宽字符占两格，续格宽 0、文本为空。按 Unicode 17.0 东亚宽度 W/F 算两格，歧义宽度算一格，组合标记附到前一格。支持 VS16、肤色、旗帜和常见 ZWJ 表情，每格最多 32 个码点。单列窗口将宽字符压为一格。

OSC 0/2 只更新 `title()`（最多 256 个码点），OSC 8 只提供 `Style.link`。视图不打开链接、不操作文件、不处理 OSC 52。OSC 和 CSI 载荷上限 4096 字节，超长序列丢弃到结尾。`take_replies()` 取走并清空最多 1 KiB 的应答，只含 DA1、DSR 5 和 DSR 6 的固定字节和屏幕坐标。只读视图会丢弃应答。
