///|
test "multiline seed reload paste commit and Enter share the newline policy" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial="one\ntwo\t\u{7F}",
  )
  ignore(driver.mount_text_field(scope, root, 2UL, buffer).unwrap())
  assert_eq(buffer.text(), "one\ntwo")
  assert_false(buffer.is_dirty())
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)

  assert_true(driver.reload_text(buffer, "a\rb\r\nc\nd\u{0001}"))
  assert_eq(buffer.text(), "a\rb\r\nc\nd")
  assert_false(buffer.is_dirty())
  assert_true(driver.push_paste("\np\tq"))
  assert_eq(buffer.text(), "a\rb\r\nc\nd\npq")

  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("draft", session~))
  assert_true(driver.push_ime_commit("\ni\r\nm", session~))
  assert_eq(buffer.text(), "a\rb\r\nc\nd\npq\ni\r\nm")
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_newline)),
    L1,
  )
  assert_true(driver.push_key(@signal.KeyInput::text("!")) is L1)
  assert_eq(buffer.text(), "a\rb\r\nc\nd\npq\ni\r\nm\n!")

  let single = @signal.TextBuffer::new(scope, initial="one\ntwo")
  assert_eq(single.text(), "onetwo")
  assert_true(single.set_text("one\r\ntwo\n"))
  assert_eq(single.text(), "one two ")
  assert_false(single.apply_selector(@engine.sel_insert_newline))
  assert_true(single.insert_text("\n!"))
  assert_eq(single.text(), "one two  !")
}

///|
test "multiline Enter paste and IME commit honor one UTF-16 replacement budget" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let filter = { ..@signal.InputFilterSpec::default(), max_utf16_len: 5, }
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial="a😀b",
    filter~,
  )
  ignore(driver.mount_text_field(scope, root, 2UL, buffer).unwrap())
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  let enter = @signal.KeyInput::selector(@engine.sel_insert_newline)
  assert_eq(driver.push_key(enter), L1)
  assert_eq(buffer.text(), "a😀b\n")
  assert_eq(driver.push_key(enter), L1)
  assert_eq(buffer.text(), "a😀b\n")
  assert_eq(buffer.rejected(), 1)

  assert_true(buffer.select_all())
  assert_true(driver.push_paste("😀\na😀"))
  assert_eq(buffer.text(), "😀\na")
  assert_eq(buffer.rejected(), 2)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("very long composing string", session~))
  assert_true(driver.push_ime_commit("\n😃", session~))
  assert_eq(buffer.text(), "😀\na\n")
  assert_eq(buffer.rejected(), 3)
  assert_false(buffer.is_composing())
  assert_true(driver.reload_text(buffer, "z\n😀a😀"))
  assert_eq(buffer.text(), "z\n😀a")
  assert_eq(buffer.rejected(), 4)
}
