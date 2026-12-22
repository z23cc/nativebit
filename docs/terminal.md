# Local terminal

NativeBit provides a reusable terminal screen model and a macOS pseudo-terminal (PTY). The PTY starts an interactive local shell for a developer tool. The renderer and window lifecycle belong to the application.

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

## Embed a terminal

Import `z23cc/nativebit/terminal` for the shared model and `z23cc/nativebit/platform/macos/pty` from the native macOS entry point. Give each terminal its own `Terminal` and `Session`. Use the same initial row and column counts for both.

1. Call `Session::start(rows, columns)` after the user's request to open a terminal and arrange to call `close()` on every dismissal or error path.
2. Encode keyboard input with `terminal.encode_key`. Use `Key::Text` for committed text and a key variant for navigation, Enter, or a control character. Pass the encoded bytes to `Session::write`. It accepts at most 16 KiB of the bytes in one call and returns the accepted count. If the result is short or zero, resume from the returned count with the optional `offset` on a later UI turn. Keep the pending input queue bounded and preserve its order.
3. Poll `Session::read()` on the window's event loop and call `Terminal::feed(bytes)` before inspecting status. A read delivers up to 16 KiB. Empty output can mean either idle or end of stream. Keep reading through `Draining` and stop on `Exited(code)`. Call `Terminal::finish()` once to flush any partial UTF-8 at end of stream. The shell's exit status is its ordinary numeric status, or 128 plus the terminating signal.
4. Convert the viewport to a grid using the font's measured advance and your line height. Call `Session::resize(rows, columns)` and `Terminal::resize(rows, columns)` together. Grid dimensions are clamped to 1–120 rows and 1–240 columns. The model preserves cells that fit and does not reflow earlier lines.
5. Draw `Terminal::screen()` as top-to-bottom rows of styled cells. The snapshot is independent of later edits. Draw the cursor from the zero-based `cursor()` coordinates and `cursor_visible()`. Use `transcript()` for plain text history followed by the visible rows, with trailing spaces removed. History defaults to 500 lines and clamps between 0 and 2,000.

Use the native session from one thread and give it ownership of waiting for its shell process. Reads, writes, resize and status polling avoid waiting for child output or exit. Explicit close hangs up the PTY and terminates and reaps the shell. Processes that detach from the terminal or survive terminal hangup can outlive the session. The shell inherits the application's working directory and uses a small environment with fixed system PATH, UTF-8 locale, no shell startup files, no readline configuration and no saved shell history. It runs with the local user's permissions.

## Terminal behavior

The model supports incremental UTF-8, CR, LF, backspace, tabs, delayed wrapping, scrolling, basic cursor movement and save/restore, erase operations, cursor visibility and SGR styles. SGR supports ANSI, indexed and RGB colors, bold, underline and inverse. The demo renders bold as a brighter ANSI foreground for base palette colors. Each Unicode scalar occupies one cell. Wide and combining characters, alternate screens, scrolling regions and full-screen application compatibility are outside this VT subset. Terminal control strings such as OSC and DCS are discarded, including title and clipboard commands embedded in shell output.
