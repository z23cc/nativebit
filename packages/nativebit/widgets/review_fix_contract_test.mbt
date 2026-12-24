///|
fn secret_digit_events(i : Int32) -> Array[@signal.TraceEvent] raise {
  let f = fx()
  let value = f.scope.signal("")
  f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "PIN",
    () => value.get(),
    v => value.set(v),
    secret=true,
  )
  |> ignore
  f.settle_layout()
  let trace = @signal.InputTrace::new(f.driver)
  assert_true(trace.attach())
  let key = pad_key_at(if i == 0 { 10 } else { i - 1 })
  let digit = i.to_string()
  let r = f.key_rect(key)
  let (x, y) = (r.x + r.w / 2.0, r.y + r.h / 2.0)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x + 1.0, y, Move)
  f.driver.push_pointer(x + 1.0, y, Up)
  f.type_char(digit.iter().next().unwrap())
  let btn = f.ax_by_key(key)
  assert_true(f.driver.push_ax_action_packed(1, btn.packed))
  assert_eq(value.peek(), digit + digit + digit)
  let events = trace.events()
  assert_eq(events.map(e => e.kind), [
    PointerDown,
    PointerMove,
    PointerUp,
    Key,
    Ax,
  ])
  for e in events {
    assert_true(e.key is None && e.target is None)
  }
  trace.detach()
  events
}

///|
test "every secret digit gives identical complete pointer, keyboard and AX trace records" {
  let baseline = secret_digit_events(0)
  for i in 1..<10 {
    assert_eq(secret_digit_events(i), baseline)
  }
}

///|
test "captured secret key motion and cancellation stay private beside a public action" {
  let f = fx()
  f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "PIN",
    () => "0123",
    _ => (),
    secret=true,
  )
  |> ignore
  let other = f.ui.button(f.scope, f.root, 90UL, () => "Other", () => ())
  f.settle_layout()
  let trace = @signal.InputTrace::new(f.driver)
  assert_true(trace.attach())
  let r = f.key_rect(pad_key_at(11))
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  f.driver.push_pointer(420.0, 440.0, Move)
  f.driver.push_pointer(420.0, 440.0, Cancel)
  f.settle_layout()
  let events = trace.events()
  assert_eq(events.map(e => e.kind), [PointerDown, PointerMove, PointerCancel])
  for e in events {
    assert_true(e.key is None && e.target is None)
  }
  f.click(other)
  assert_eq(trace.events().last().unwrap().key, Some(90UL))
  trace.detach()
}

///|
test "a newer caller value overrides an in-flight wheel fling without a report" {
  for wrap in [false, true] {
    let w = wheel_fx(count=50, value=7, wrap~)
    w.wheel(100.0)
    w.step(16UL)
    w.step(16UL)
    assert_eq(w.told, [])
    w.value.set(4)
    w.rest()
    assert_eq(w.told, [])
    assert_eq(w.middle(), "r4")
  }
}

///|
test "a wrapping wheel reports nothing when every candidate is disabled before a pending report" {
  let blocked = Ref(false)
  let w = wheel_fx(count=12, value=11, wrap=true, disabled=_ => blocked.val)
  w.drag_row()
  blocked.val = true
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r11")
}

///|
test "a wheel never reports a disabled option selected by AX" {
  let w = wheel_fx(count=9, value=3, disabled=i => i == 4)
  let disabled = w.f.ax().iter().find_first(r => r.label == "r4").unwrap()
  assert_false(has_any(disabled.flags, ax_press | ax_enabled))
  w.f.driver.push_ax_action_packed(1, disabled.packed) |> ignore
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r3")
}

///|
test "a pointer press on a scrolled emoji cell leaves the grid where it was" {
  for frame_between in [true, false] {
    let w = emoji_fx()
    let r = w.f.key_rect(emoji_panel)
    let (x, y) = (r.x + 18.0, r.y + 18.0)
    assert_true(w.f.driver.push_scroll(x, y, 0.0, 360.0, precise=true))
    w.f.settle_hosted()
    let scene = w.f.scene()
    let list = scene.find_unique_by_key(emoji_part(0x4C495354UL))
    assert_eq(scene.scroll_offset_d(list).unwrap().1, 360.0)
    w.f.driver.push_pointer(x, y, Down)
    if frame_between {
      w.f.settle_hosted()
    }
    w.f.driver.push_pointer(x, y, Up)
    w.f.settle_hosted()
    assert_eq(w.picked, ["x39"])
    assert_eq(scene.scroll_offset_d(list).unwrap().1, 360.0)
  }
}

///|
test "two-row paging crosses headers and PageUp on the first page keeps grid focus" {
  let f = layered_fx()
  let picked = []
  f.ui.emoji_picker(
    f.scope,
    f.root,
    700UL,
    emoji_set,
    s => picked.push(s),
    spec=@widgets.EmojiPickerSpec::new(rows=2),
  )
  |> ignore
  f.settle_hosted()
  for
    key in [
      @engine.vk_tab, @engine.vk_down, @engine.vk_page_up, @engine.vk_page_down,
      @engine.vk_return, @engine.vk_page_up, @engine.vk_return,
    ] {
    f.press(key) |> ignore
    f.settle_hosted()
  }
  assert_true(f.on(emoji_panel))
  assert_eq(picked, ["👋", "😀"])
}

///|
test "mixed recent pairs respect the tone version and keep their AX tone order" {
  let pair = "🫱🏿‍🫲🏻"
  for
    (version, label, glyph) in [
      ((13, 1), "handshake", "🤝"),
      ((14, 0), "handshake, dark, light", pair),
    ] {
    let w = emoji_fx(
      set=table_set(
        "30*>0🤝\thandshake\tagreement\t🫱‍🫲",
        newest=version,
      ),
      recents=[pair],
    )
    w.tone.set(Medium)
    w.f.settle_hosted()
    assert_eq(w.names().get(0), Some(label))
    w.write("")
    w.press(@engine.vk_down)
    w.press(@engine.vk_return)
    assert_eq(w.picked, [glyph])
  }
}

///|
test "tabbing from a short last group reveals its option without losing the group selection" {
  let w = emoji_fx()
  let flags = w.f
    .ax()
    .iter()
    .find_first(r => r.label == "Flags" && has(r.flags, ax_press))
    .unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, flags.packed))
  w.f.settle_hosted()
  for _ in 0..<4 {
    if w.f.on(emoji_panel) {
      break
    }
    w.press(@engine.vk_tab)
  }
  assert_true(w.f.on(emoji_panel))
  assert_eq(w.lit(), "flag: Wales")
  assert_true(
    w.f.ax().iter().any(r => r.label == "Flags" && has(r.flags, ax_checked)),
  )
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["🏴"])
}

///|
test "ordinary list box children and a separate virtual list retain their AX roles" {
  let f = fx()
  let box = f.ui.surface(f.scope, f.root, key=12UL)
  assert_true(f.driver.set_ax_role(box, Some(ListBox)))
  assert_true(f.driver.set_ax_label(box, "Choices"))
  f.ui.button(f.scope, box, 13UL, () => "Reset", () => ()) |> ignore
  let list = @signal.mount_virtual_list(
    f.scope,
    f.root,
    14UL,
    row_h=20.0,
    viewport_h=80.0,
    () => 4,
    (_, _, _) => (),
  )
  f.driver.track_virtual_list(list)
  f.settle_layout()
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  let reset = ax.iter().find_first(r => r.label == "Reset").unwrap()
  assert_eq(reset.role, 2U)
  assert_eq(ax[reset.parent_idx].role, 19U)
  let rows = ax.filter(r => r.role == 7U)
  assert_eq(rows.length(), 4)
  for row in rows {
    assert_eq(ax[row.parent_idx].role, 6U)
  }
}

///|
test "rolling through complex graphemes keeps unchanged clusters together across a carry" {
  let suffix = [
    "👩🏾‍🚀", "🇨🇦", "🇳🇿", "#️⃣", "a\u{301}\u{308}", "\r\n",
  ]
  let r = roll_fx("9" + suffix.join(""))
  assert_eq(r.mounted(), ["9", ..suffix])
  r.text.set("10" + suffix.join(""))
  r.frame()
  assert_eq(r.mounted(), ["1", "90", ..suffix])
  for _ in 0..<80 {
    r.frame()
  }
  assert_eq(r.mounted(), ["1", "0", ..suffix])
  assert_true(r.sleeps())
}

///|
test "a lone UTF-16 surrogate does not prevent rolling to the next value" {
  let r = roll_fx("0")
  for i in 0..<2 {
    let unit = "😀".unsafe_substring(start=i, end=i + 1)
    assert_eq(unit.length(), 1)
    r.text.set(unit)
    r.frame()
  }
  r.text.set("1")
  for _ in 0..<80 {
    r.frame()
  }
  assert_eq(r.mounted(), ["1"])
}

///|
test "the next grapheme after a line break can begin with a combining mark" {
  let r = roll_fx("a\r\n\u{301}b", reduced=true)
  assert_eq(r.mounted(), ["a", "\r\n", "\u{301}", "b"])
}

///|
test "an external value can replace a disabled pending wheel candidate before release" {
  let w = wheel_fx(count=30, value=2, disabled=i => i >= 3 && i <= 5)
  let r = w.f.key_rect(wheel_key(0))
  let (x, y) = (r.x + 8.0, r.y + r.h / 2.0)
  let row = Float::from_double(w.f.ui.metrics.peek().row_h_pt)
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x, y - row * 2.0, Move)
  w.step(16UL)
  w.value.set(18)
  w.step(16UL)
  w.f.driver.push_pointer(x, y - row * 2.0, Up)
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r18")
}

///|
test "reverse Tab reveals the previous active emoji after scrolling while focus is away" {
  let w = emoji_fx()
  w.write("")
  w.press(@engine.vk_down)
  w.press(@engine.vk_end)
  w.press(@engine.vk_tab)
  assert_false(w.f.on(emoji_panel))
  let r = w.f.key_rect(emoji_panel)
  assert_true(
    w.f.driver.push_scroll(r.x + 10.0, r.y + 10.0, 0.0, -2000.0, precise=true),
  )
  w.f.settle_hosted()
  assert_false(w.names().contains("flag: Wales"))
  w.f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  w.f.settle_hosted()
  assert_true(w.f.on(emoji_panel))
  assert_eq(w.lit(), "flag: Wales")
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["🏴"])
}

///|
test "remounted wheel options keep the correct list box in both packet versions" {
  let w = wheel_fx(count=80, value=3)
  w.value.set(62)
  w.rest()
  for
    packet in [
      w.f.driver.encode_ax_packet_v7(1U).unwrap(),
      w.f.driver.encode_ax_packet_v7(2U).unwrap(),
    ] {
    let ax = ax_view(packet)
    let options = ax.filter(n => n.role == ax_option)
    assert_true(options.iter().any(n => n.label == "r62"))
    assert_true(options.iter().any(n => n.label == "h0"))
    for option in options {
      assert_true(option.parent_idx >= 0)
      let parent = ax[option.parent_idx]
      assert_eq(parent.role, 19U)
      assert_eq(
        parent.label,
        if option.label.has_prefix("r") {
          "Hour"
        } else {
          "Half"
        },
      )
    }
  }
}
