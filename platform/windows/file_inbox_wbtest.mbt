///|
#cfg(platform="windows")
fn push_file_drop(win : NativeWindow, paths : Array[String]) -> Bool {
  win.test_push_files_dropped(paths)
}

///|
#cfg(platform="windows")
test "file inbox routes drops from the bound logical window" {
  let ctx = AppContext::new()
  defer ctx.destroy()
  let win = ctx.test_create_logical_window(400, 300, 1.0)
  defer win.destroy()
  let other = ctx.test_create_logical_window(400, 300, 1.0)
  defer other.destroy()
  let inbox = FileInbox::new()
  inbox.bind(ctx, win)
  defer inbox.detach()

  let paths = ["C:\\資料\\📁.txt", "D:/second.txt"]
  let receive = fn() raise {
    let batch = ctx.poll_dispatch()
    assert_true(batch.max_barrier_serial != 0UL)
    inbox.route(batch)
    ctx.ack_barrier(batch.max_barrier_serial)
  }
  assert_true(push_file_drop(win, paths))
  receive()
  assert_eq(inbox.take(), Some(Ok(paths)))
  assert_true(inbox.take() is None)

  let eight = Array::makei(8, i => "C:/file-\{i}.txt")
  assert_true(push_file_drop(win, paths))
  assert_true(push_file_drop(win, eight))
  assert_false(push_file_drop(other, paths))
  receive()
  inbox.route({
    items: [Command(FilesDropped(other.window_id(), 0.0, 0.0, paths))],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(eight)))
  assert_true(inbox.take() is None)

  let lone_surrogate = String::from_array([
    'C',
    ':',
    '/',
    (0xD800).unsafe_to_char(),
  ])
  for
    rejected in [
      [..eight, "C:/ninth.txt"],
      ["foo.txt"],
      [paths[0], lone_surrogate],
    ] {
    assert_true(push_file_drop(win, rejected))
    receive()
    assert_true(inbox.take() is Some(Err(_)))
    assert_true(inbox.take() is None)
  }

  inbox.choose()
  assert_true(inbox.take() is Some(Err(_)))
  assert_true(push_file_drop(win, paths))
  receive()
  inbox.detach()
  assert_eq(inbox.take(), Some(Ok(paths)))
  assert_false(push_file_drop(win, paths))
  inbox.route(ctx.poll_dispatch())
  assert_true(inbox.take() is None)
}

///|
test "file inbox routes only the current picker completion" {
  let inbox = FileInbox::new()
  inbox.win = Some(NativeWindow::test_detached(7U))
  let paths = ["C:/picked.txt"]
  inbox.pending_req = 42UL
  inbox.route({
    items: [Command(DialogCompleted(43UL, Selected(paths)))],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is None)
  inbox.route({
    items: [
      Command(DialogCompleted(42UL, Selected(paths))),
      Command(DialogCompleted(42UL, Failed("stale completion"))),
    ],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(paths)))

  inbox.pending_req = 43UL
  inbox.route({
    items: [
      Command(FilesDropped(7U, 0.0, 0.0, paths)),
      Command(DialogCompleted(43UL, Cancelled)),
      Command(DialogCompleted(43UL, Failed("stale completion"))),
    ],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(paths)))
  inbox.pending_req = 44UL
  inbox.route({
    items: [Command(DialogCompleted(44UL, Failed("picker failed")))],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is Some(Err(_)))
  assert_true(inbox.take() is None)
}

///|
#cfg(platform="windows")
test "file inbox delivers an unbound picker error and caps the wait once" {
  let inbox = FileInbox::new()
  assert_true(inbox.take() is None)
  assert_eq(inbox.cap_wait_ms(-1), -1)
  inbox.choose()
  assert_eq(inbox.cap_wait_ms(-1), 0)
  assert_eq(inbox.cap_wait_ms(-1), -1)
  assert_true(inbox.take() is Some(Err(_)))
  assert_true(inbox.take() is None)
  inbox.choose()
  assert_true(inbox.take() is Some(Err(_)))
  assert_eq(inbox.cap_wait_ms(50), 50)
}

///|
test "file inbox recognizes absolute Windows paths" {
  for
    (path, absolute) in [
      ("C:\\", true),
      ("c:/", true),
      ("\\\\server\\share", true),
      ("\\\\?\\C:\\", true),
      ("foo.txt", false),
      ("C:", false),
      ("C:relative.txt", false),
      ("/unix", false),
    ] {
    assert_eq(file_inbox_is_absolute(path), absolute)
  }
}
