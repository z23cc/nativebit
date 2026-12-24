///|
test "shared input port works with an attached window, empty text, denied access and no host" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let node = driver.mount_root(1UL).unwrap()
  let sc = node.scope()
  let read = (port : @signal_page.Port) => {
    let mut answer = ""
    port.read_paste(sc, r => {
      answer = match r {
        Ok(text) => text
        Err(Empty) => "empty"
        Err(Denied) => "denied"
        Err(Unsupported) => "unsupported"
      }
    })
    answer
  }
  let none = @signal_page.Port::new()
  assert_false(none.field_purpose(node, "Email", @signal_page.email_field))
  assert_false(none.link_address(node, "/"))
  assert_eq(read(none), "unsupported")
  let port = @signal_page.desktop(driver)
  assert_eq(read(port), "unsupported")
  driver.set_clipboard_reader(Some(() => ""))
  assert_eq(read(port), "empty")
  driver.set_clipboard_reader(Some(() => "test text"))
  assert_eq(read(port), "test text")
  assert_eq(
    read(@signal_page.Port::new(read=(_, send) => send(Denied, "ignored"))),
    "denied",
  )
  sc.dispose()
  assert_eq(read(port), "")
}

///|
test "a shared view sets email and code keyboards and replaces a link" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let node = driver.mount_root(1UL).unwrap()
  let seen = []
  let port = @signal_page.Port::new(
    field=(_, name, purpose, mode) => {
      seen.push(name + "/" + purpose + "/" + mode)
      true
    },
    link=(_, url) => {
      seen.push(url)
      true
    },
  )
  assert_true(port.field_purpose(node, "Email", @signal_page.email_field))
  assert_true(port.field_purpose(node, "Pin", @signal_page.one_time_code_field))
  assert_false(port.field_purpose(node, "", @signal_page.name_field))
  assert_true(port.link_address(node, "/one"))
  assert_true(port.link_address(node, "/two"))
  assert_eq(seen, [
    "Email/email/email", "Pin/one-time-code/numeric", "/one", "/two",
  ])
}
