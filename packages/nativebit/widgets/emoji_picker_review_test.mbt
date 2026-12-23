///|
/// The options of an AX packet with the role of what each is directly in.
fn option_parents(f : Fx) -> Array[(String, UInt32)] {
  let ax = ax_view(f.driver.encode_ax_packet_v6(1U).unwrap())
  ax
  .filter(r => r.role == ax_option)
  .map(r => {
    let parent = ax[r.parent_idx]
    (r.label, parent.role)
  })
}

///|
fn table_set(line : String, newest? : (Int32, Int32)) -> @widgets.EmojiSet {
  @widgets.EmojiSet::new(
    [@utf8.encode("People\n" + line)],
    [(0x1F91D, 0x1F91D), (0x1F9D1, 0x1F9D1)],
    newest?,
  )
}

///|
test "focus coming back to a scrolled grid shows the cell that Return picks" {
  let w = emoji_fx()
  let r = w.f.key_rect(emoji_panel)
  w.f.driver.push_scroll(
    r.x + 10.0,
    r.y + 10.0,
    0.0,
    450.0,
    now_ns=1_000_000_000UL,
    precise=true,
  )
  |> ignore
  w.f.settle_hosted()
  assert_false(w.names().contains("grinning face"))
  for _ in 0..<3 {
    w.press(@engine.vk_tab)
  }
  assert_true(w.f.on(emoji_panel))
  assert_eq(w.lit(), "grinning face")
  assert_true(w.names().contains("grinning face"))
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["😀"])
}

///|
test "a page of a grid with one row is one row" {
  let f = layered_fx()
  f.ui.emoji_picker(
    f.scope,
    f.root,
    700UL,
    emoji_set,
    _ => (),
    spec=@widgets.EmojiPickerSpec::new(rows=1),
  )
  |> ignore
  f.settle_hosted()
  let lit = () => {
    f
    .ax()
    .filter(n => n.role == ax_option && has(n.flags, ax_active))
    .map(n => n.label)
  }
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_down)
  f.settle_hosted()
  assert_true(f.on(emoji_panel))
  let first = lit()
  f.step_key(@engine.vk_page_down)
  f.settle_hosted()
  assert_eq(lit(), ["waving hand"])
  f.step_key(@engine.vk_page_up)
  f.settle_hosted()
  assert_eq(lit(), first)
  assert_true(f.on(emoji_panel))
}

///|
test "a group too short to reach the top stays chosen until the grid moves" {
  let w = emoji_fx()
  let checked = () => {
    w.f.ax().filter(r => has(r.flags, ax_checked)).map(r => r.label)
  }
  let flags = w.f
    .ax()
    .iter()
    .find_first(r => r.label == "Flags" && has(r.flags, ax_press))
    .unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, flags.packed))
  w.f.settle_hosted()
  assert_eq(checked(), ["Flags", "default"])
  let r = w.f.key_rect(emoji_panel)
  w.f.driver.push_scroll(
    r.x + 10.0,
    r.y + 10.0,
    0.0,
    -2000.0,
    now_ns=1_000_000_000UL,
    precise=true,
  )
  |> ignore
  w.f.settle_hosted()
  assert_false(checked().contains("Flags"))
}

///|
test "nothing stands between the grid's list box and its options" {
  let w = emoji_fx()
  w.write("")
  w.press(@engine.vk_down)
  let parents = option_parents(w.f)
  assert_false(parents.is_empty())
  for p in parents {
    assert_eq(p.1, 19U, msg=p.0)
  }
  let active = w.f.ax().filter(r => has(r.flags, ax_active))
  assert_eq(active.length(), 1)
}

///|
test "nothing stands between a wheel and its options" {
  let w = wheel_fx(count=8, value=3, wrap=true)
  w.f.step_key(@engine.vk_tab)
  let parents = option_parents(w.f)
  assert_false(parents.is_empty())
  for p in parents {
    assert_eq(p.1, 19U, msg=p.0)
  }
}

///|
test "tones that came later than their emoji wait for their own version" {
  // The handshake is older than its tones, which came with 14.0.
  let line = "30*>0🤝\thandshake\tagreement\t🫱‍🫲"
  for (newest, glyph) in [((13, 1), "🤝"), ((14, 0), "🤝🏽")] {
    let w = emoji_fx(set=table_set(line, newest~))
    w.tone.set(Medium)
    w.write("handshake")
    w.press(@engine.vk_return)
    assert_eq(w.picked, [glyph])
  }
}

///|
test "a recent pair in two tones stays as it was given" {
  let hands = "30*>0🤝\thandshake\tagreement\t🫱‍🫲"
  let people = "<0+🧑‍🤝‍🧑\tpeople holding hands\tpair"
  for
    (line, pair) in [
      (hands, "🫱🏻‍🫲🏼"),
      (people, "🧑🏻‍🤝‍🧑🏿"),
    ] {
    let w = emoji_fx(set=table_set(line), recents=[pair])
    assert_true(w.f.ax().iter().any(n => n.label == "Recent"))
    let cell = w.f.ax().filter(n => n.role == ax_option)[0]
    assert_true(w.f.driver.push_ax_action_packed(1, cell.packed))
    assert_eq(w.picked, [pair])
  }
}
