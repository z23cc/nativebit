///|
test "WebDriver negotiates NBAX v2 only when opted in" {
  let legacy : WebDriver[Unit, Unit] = WebDriver::new()
  let opted_in : WebDriver[Unit, Unit] = WebDriver::new(nbax_v2=true)
  for i in 0..<6 {
    assert_eq(legacy.protocol_version(i), 1)
    assert_eq(opted_in.protocol_version(i), if i == 4 { 2 } else { 1 })
  }
  assert_eq(legacy.protocol_version(-1), 0)
  assert_eq(legacy.protocol_version(6), 0)
  assert_eq(opted_in.protocol_version(-1), 0)
  assert_eq(opted_in.protocol_version(6), 0)
}

///|
test "WebDriver negotiates NBAX v3 with or without the v2 opt-in" {
  let v3_only : WebDriver[Unit, Unit] = WebDriver::new(nbax_v3=true)
  let both : WebDriver[Unit, Unit] = WebDriver::new(nbax_v2=true, nbax_v3=true)
  for i in 0..<6 {
    let expected = if i == 4 { 3 } else { 1 }
    assert_eq(v3_only.protocol_version(i), expected)
    assert_eq(both.protocol_version(i), expected)
  }
  assert_eq(v3_only.protocol_version(-1), 0)
  assert_eq(v3_only.protocol_version(6), 0)
  assert_eq(both.protocol_version(-1), 0)
  assert_eq(both.protocol_version(6), 0)
}

///|
test "WebDriver negotiates NBAX v4 with any earlier opt-ins" {
  for (v2, v3) in [(false, false), (true, false), (false, true), (true, true)] {
    let driver : WebDriver[Unit, Unit] = WebDriver::new(
      nbax_v2=v2,
      nbax_v3=v3,
      nbax_v4=true,
    )
    for i in 0..<6 {
      assert_eq(driver.protocol_version(i), if i == 4 { 4 } else { 1 })
    }
    assert_eq(driver.protocol_version(-1), 0)
    assert_eq(driver.protocol_version(6), 0)
  }
}

///|
test "copy_result decodes only final clipboard result codes" {
  assert_true(copy_result(0) is Some(Done))
  assert_true(copy_result(1) is Some(Denied))
  assert_true(copy_result(2) is Some(Unavailable))
  assert_true(copy_result(-1) is None)
  assert_true(copy_result(3) is None)
}

///|
test "WebDriver ignores copy completions and reports zero scene stats without a session" {
  let driver : WebDriver[Unit, Unit] = WebDriver::new()
  for code in 0..<3 {
    driver.finish_copy(-1, 1, code, 0)
  }
  assert_true(driver.runtime() is None)
  assert_false(driver.post_message(()))
  assert_eq(driver.needs_frame(), 0)
  for kind in 18..<=20 {
    assert_eq(driver.stat(kind), 0)
  }
}

///|
test "WebDriver ignores invalid copy results and late replies for a reused ID" {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) { @element.div() },
    on_host: fn(_) { None },
  }
  // Build a session directly so the test can inspect its queue without invoking host imports.
  let session : WebSession[Unit, Unit] = {
    rt: @element.Runtime::new(app, (), 160.0, 100.0, 1.0),
    shaper: @web_core.WebTextShaper::new(),
    icons: @web_core.WebIconPort::new(),
    surfaces: @web_core.WebSurfacePort::new(),
    host: @web_core.WebHostOutbound::new(),
    clipboard: WebClipboardPort::new(),
    ax: WebAxBridge::new(),
    queue: [],
    posted: [],
    surface_dirty: false,
    ime_seq: 0UL,
    accepted_frames: 0,
    last_base_bytes: 0,
    last_ext_bytes: 0,
    render_attempts: 0,
    nbax_refused: 0,
  }
  let driver : WebDriver[Unit, Unit] = WebDriver::new()
  driver.current = Some(session)
  driver.generation = 2
  driver.finish_copy(-1, 1, 0, 1)
  driver.finish_copy(-1, 1, -1, 2)
  driver.finish_copy(-1, 1, 3, 2)
  driver.finish_copy(-1, 1, 1, 2)
  assert_true(session.queue is [Copied(0x1FFFFFFFFUL, Denied)])
}
