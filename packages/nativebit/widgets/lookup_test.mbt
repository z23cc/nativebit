///|
test "dictionary uses the selected text or the word with its own size" {
  let (f, region, r, _, shaper) = selectable_fx(language="zh-CN")
  let calls = []
  let x = r.x + 2
  let y = r.y + 2
  assert_true(f.driver.dictionary_action(x, y) is None)
  f.driver.set_dictionary((word, _, _, _, size, menu) => {
    calls.push((word, size, menu))
  })
  f.driver.push_scroll(x, y, 0, 0, mods=0x0800U) |> ignore
  assert_true(calls == [("one", 10.0, "")])
  region.select_all()
  f.frame_with(shaper)
  f.driver.push_pointer(x, y, Down, button=Secondary)
  f.frame_with(shaper)
  f.frame_with(shaper)
  assert_true(
    ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).any(r => {
      r.role == 9U && r.label == "查询"
    }),
  )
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
  assert_true(calls == [("apple", "Look Up"), ("apple", "")])
}

///|
test "the native field menu follows the language of its UI" {
  let labels = []
  for tag in ["zh-CN", "de"] {
    let f = layered_fx()
    let ui = f.ui.with_words(@widgets.words_for_language(() => tag))
    let b = @signal.TextBuffer::new(f.scope, initial="apple pie")
    f.driver.set_dictionary((_, _, _, _, _, label) => labels.push(label))
    let node = ui.text_input(f.scope, f.root, 123UL, b)
    f.frame()
    let r = f.scene().abs_rect(node.id()).unwrap()
    f.driver.push_pointer(r.x + 5, r.y + r.h / 2, Down, button=Secondary)
  }
  assert_eq(labels, ["查询", "Nachschlagen"])
}
