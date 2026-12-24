///|
extern "C" fn sleep_ms(ms : UInt32) -> Unit = "Sleep"

///|
extern "C" fn ticks() -> Int64 = "GetTickCount64"

///|
fn send(shell : @pty.Session, bytes : Bytes) -> Unit raise {
  let mut at = 0
  for _ in 0..<500 {
    at += shell.write(bytes, offset=at)
    if at == bytes.length() {
      return
    }
    sleep_ms(10U)
  }
  fail("input queue stalled")
}

///|
fn read(shell : @pty.Session, screen : @terminal.Terminal) -> Int32 raise {
  let b = shell.read()
  screen.feed(b)
  let reply = screen.take_replies()
  if !reply.is_empty() {
    println(
      "ConPTY requested terminal response: " +
      @utf8.decode_lossy(reply).escape(),
    )
    send(shell, reply)
  }
  b.length()
}

///|
fn start_shell() -> (@pty.Session, @terminal.Terminal) raise {
  let shell = @pty.Session::start(24, 100)
  let screen = @terminal.Terminal::new(24, 100)
  // Drain the startup negotiation before submitting the first command.
  for _ in 0..<500 {
    read(shell, screen) |> ignore
    if screen
      .transcript()
      .any(line => line.contains("Microsoft") || line.contains(">")) {
      return (shell, screen)
    }
    sleep_ms(10U)
  }
  shell.close()
  fail("no shell prompt: \{screen.transcript().join("|")}")
}

///|
test "ConPTY reports the live console size and drains the last bytes before exit" {
  let (shell, screen) = start_shell()
  defer shell.close()
  shell.resize(31, 107)
  screen.resize(31, 107)
  send(shell, b"mode con\r")
  for _ in 0..<1000 {
    read(shell, screen) |> ignore
    let rows = screen.transcript()
    if rows.any(l => l.has_suffix(" 31")) && rows.any(l => l.has_suffix(" 107")) {
      break
    }
    sleep_ms(10U)
  } nobreak {
    fail("expected 31 rows and 107 columns: \{screen.transcript().join("|")}")
  }
  send(shell, b"echo NB_^FINAL&exit 23\r")
  for _ in 0..<1000 {
    read(shell, screen) |> ignore
    if shell.status() is Exited(code) {
      assert_eq(code, 23)
      assert_true(screen.transcript().any(l => l.contains("NB_FINAL")))
      return
    }
    sleep_ms(10U)
  }
  fail("exit stalled: \{screen.transcript().join("|")}")
}

///|
test "close a nested cmd writing past the output limit without reading the backlog" {
  let (shell, _) = start_shell()
  let window = @signal.Scope::root(@signal.Graph::new())
  window.on_cleanup(() => shell.close())
  defer window.dispose()
  send(
    shell, b"cmd.exe /D /Q /C \"for /L %i in (1,1,2147483647) do @echo %i-abcdefghijklmnopqrstuvwxyz-0123456789\"\r",
  )
  let mut n = 0
  for _ in 0..<1000 {
    n += shell.read().length()
    if n > 32768 {
      break
    }
    sleep_ms(5U)
  }
  assert_true(n > 32768)
  sleep_ms(500U)
  let before = ticks()
  window.dispose()
  assert_true(ticks() - before < 5000L)
  assert_true(shell.status() is Closed)
  shell.close()
}
