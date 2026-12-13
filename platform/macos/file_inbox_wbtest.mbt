///|
fn file_inbox_test_bound() -> FileInbox {
  let inbox = FileInbox::new()
  inbox.win = Some({ handle: 0L, id: 7U, last_menu_revision: 0UL, })
  inbox
}

///|
test "file inbox routes only the matching picker request" {
  let inbox = file_inbox_test_bound()
  inbox.pending_req = 42UL
  inbox.route({
    items: [Command(DialogCompleted(43UL, Selected(["/other"])))],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is None)
  inbox.route({
    items: [Command(DialogCompleted(42UL, Selected(["/picked"])))],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(["/picked"])))
  inbox.route({
    items: [Command(DialogCompleted(42UL, Failed("stale completion")))],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is None)
}

///|
test "file inbox cancellation leaves no result and failure delivers an error" {
  let inbox = file_inbox_test_bound()
  inbox.pending_req = 42UL
  inbox.route({
    items: [
      Command(DialogCompleted(42UL, Cancelled)),
      Command(DialogCompleted(42UL, Selected(["/stale"]))),
    ],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is None)
  inbox.pending_req = 43UL
  inbox.route({
    items: [Command(DialogCompleted(43UL, Failed("picker failed")))],
    max_barrier_serial: 0UL,
  })
  assert_true(inbox.take() is Some(Err(_)))
}

///|
test "file inbox keeps only the newest drop for its window and takes it once" {
  let inbox = file_inbox_test_bound()
  inbox.route({
    items: [
      Command(FilesDropped(7U, 0.0, 0.0, ["/first"])),
      Command(FilesDropped(7U, 0.0, 0.0, ["/latest"])),
      Command(FilesDropped(8U, 0.0, 0.0, ["/other-window"])),
    ],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(["/latest"])))
  assert_true(inbox.take() is None)
}

///|
test "file inbox accepts one to eight absolute paths" {
  let inbox = file_inbox_test_bound()
  let paths = ["/1", "/2", "/3", "/4", "/5", "/6", "/7", "/8"]
  inbox.route({
    items: [Command(FilesDropped(7U, 0.0, 0.0, paths))],
    max_barrier_serial: 0UL,
  })
  assert_eq(inbox.take(), Some(Ok(paths)))
  let oversized = [..paths, "/9"]
  for rejected in [oversized, [], ["/absolute", "relative"]] {
    inbox.route({
      items: [Command(FilesDropped(7U, 0.0, 0.0, rejected))],
      max_barrier_serial: 0UL,
    })
    assert_true(inbox.take() is Some(Err(_)))
  }
}

///|
test "file inbox caps the wait once for an unread result" {
  let inbox = file_inbox_test_bound()
  let batch : @element.DispatchBatch = {
    items: [Command(FilesDropped(7U, 0.0, 0.0, ["/drop"]))],
    max_barrier_serial: 0UL,
  }
  assert_eq(inbox.cap_wait_ms(50), 50)
  inbox.route(batch)
  assert_eq(inbox.cap_wait_ms(50), 0)
  assert_eq(inbox.cap_wait_ms(50), 50)
  inbox.route(batch)
  assert_eq(inbox.take(), Some(Ok(["/drop"])))
  assert_eq(inbox.cap_wait_ms(50), 50)
}
