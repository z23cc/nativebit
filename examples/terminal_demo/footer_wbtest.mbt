///|
extern "C" fn pause_for_footer_test(microseconds : UInt32) -> Int32 = "usleep"

///|
test "footer shows the shell exit after an input overflow, including in scrollback" {
  let shell = @pty.Session::start(2, 40)
  defer shell.close()
  let demo = Demo::new(shell, 8.0, 2, 40)
  demo.terminal.feed(b"first\r\nsecond\r\nthird")
  demo.queue(b"exit 23\n")
  demo.queue(Bytes::make(32_769, b'x'))
  assert_true(demo.status is @pty.Running)
  assert_eq(demo.footer_label(), "Input queue full")

  for _ in 0..<500 {
    demo.pump()
    if demo.status is @pty.Exited(_) {
      break
    }
    ignore(pause_for_footer_test(10_000U))
  }
  assert_true(demo.status is @pty.Exited(23))
  assert_eq(demo.footer_label(), "Shell exited with status 23")

  demo.history_move(1)
  assert_true(demo.scroll > 0)
  assert_eq(demo.footer_label(), "Shell exited with status 23")
}
