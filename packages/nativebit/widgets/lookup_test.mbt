///|
test "dictionary uses the selected text or the word with its own size" {
  let (f, region, r, _, shaper) = selectable_fx()
  let calls = []
  let x = r.x + 2
  let y = r.y + 2
  assert_true(f.driver.dictionary_action(x, y) is None)
  f.driver.set_dictionary((word, _, _, _, size, menu) => {
    calls.push((word, size, menu))
  })
  f.driver.push_scroll(x, y, 0, 0, mods=0x0800U) |> ignore
  assert_true(calls == [("one", 10.0, false)])
  region.select_all()
  f.frame_with(shaper)
  f.driver.push_pointer(x, y, Down, button=Secondary)
  f.frame_with(shaper)
  f.click_key(@widgets.menu_item_key(0x53454C4D454E55UL, 0x4C4F4F4BUL))
  f.frame_with(shaper)
  assert_eq(calls.length(), 2)
  assert_eq(calls[1].0, region.selected_text())
}

///|
test "system dictionary accepts plain fields only" {
  let f = layered_fx()
  let b = @signal.TextBuffer::new(f.scope, initial="apple pie")
  let plain = f.driver.mount_text_field(f.scope, f.root, 2UL, b).unwrap()
  let secret = @signal.SecretBuffer::new(f.scope)
  secret.insert_text("password") |> ignore
  let masked = f.driver
    .mount_secret_field(f.scope, f.root, 3UL, secret)
    .unwrap()
  let calls = []
  f.driver.set_dictionary((word, _, _, _, _, menu) => calls.push((word, menu)))
  f.frame()
  for node in [plain, masked] {
    let r = f.scene().abs_rect(node.id()).unwrap()
    f.driver.push_pointer(r.x + 2, r.y + 2, Down, button=Secondary)
    f.driver.push_scroll(r.x + 2, r.y + 2, 0, 0, mods=0x0800U) |> ignore
  }
  assert_eq(calls.length(), 2)
  assert_true(calls == [("apple", true), ("apple", false)])
}
