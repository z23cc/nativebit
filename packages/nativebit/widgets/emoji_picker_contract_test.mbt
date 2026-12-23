///|
test "Return back in the search field picks the first match after grid navigation" {
  let w = emoji_fx()
  w.write("  HAP   FACE ")
  assert_eq(w.names(), ["grinning face", "grinning face with big eyes"])
  w.press(@engine.vk_down)
  w.press(@engine.vk_right)
  assert_eq(w.lit(), "grinning face with big eyes")
  w.press(@engine.vk_up)
  assert_true(w.f.on(emoji_field))
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["😀"])
}

///|
test "search cleared by Backspace after no matches restores the first group" {
  let w = emoji_fx()
  w.write("z")
  assert_eq(w.names(), [])
  w.f.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
  |> ignore
  w.f.settle_hosted()
  assert_eq(w.names().get(0), Some("grinning face"))
  assert_eq(w.lit(), "")
  w.press(@engine.vk_return)
  assert_eq(w.picked, [])
}

///|
test "tones follow each person but skip the joined handshake and replace the selector" {
  let groups = [
    @utf8.encode(
      "People\n12+🧑‍🤝‍🧑\tpeople holding hands\tpair\n06+✌️\tvictory hand\tpeace",
    ),
  ]
  let bases = [(0x270C, 0x270C), (0x1F91D, 0x1F91D), (0x1F9D1, 0x1F9D1)]
  let set = @widgets.EmojiSet::new(groups, bases)
  groups.clear()
  bases.clear()
  let w = emoji_fx(set~)
  w.tone.set(Medium)
  w.write("pair")
  w.press(@engine.vk_return)
  w.press(@engine.vk_escape)
  w.write("peace")
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["🧑🏽‍🤝‍🧑🏽", "✌🏽"])
}

///|
test "a pointer alone freezes recents until it leaves the picker" {
  let w = emoji_fx(recents=["🚀"])
  let r = w.f.key_rect(emoji_panel)
  w.f.driver.push_pointer(r.x + 18.0, r.y + 54.0, Move)
  w.f.settle_hosted()
  w.recents.set(["🍇", "🎉"])
  w.f.settle_hosted()
  assert_eq(w.names()[0], "rocket")
  w.f.driver.push_pointer(450.0, 580.0, Move)
  w.f.settle_hosted()
  assert_eq(w.names()[:2].to_owned(), ["grapes", "party popper"])
}

///|
test "a short final row clamps the column then Down crosses the next heading" {
  let set = @widgets.EmojiSet::new(
    [
      @utf8.encode(
        "First\n" + Array::makei(10, i => "10-x\{i}\titem \{i}\t").join("\n"),
      ),
      @utf8.encode("Last\n10-😀\tface\t\n10-🚀\trocket\t"),
    ],
    [],
  )
  let w = emoji_fx(set~)
  w.write("")
  w.press(@engine.vk_down)
  for _ in 0..<7 {
    w.press(@engine.vk_right)
  }
  w.press(@engine.vk_down)
  assert_eq(w.lit(), "item 9")
  w.press(@engine.vk_down)
  assert_eq(w.lit(), "rocket")
  w.press(@engine.vk_up)
  assert_eq(w.lit(), "item 9")
}

///|
test "a rejected tone choice preserves the checked tone and the glyph" {
  let f = layered_fx()
  let tones : Array[@widgets.SkinTone] = []
  let names = ["original", "one", "two", "three", "four", "five"]
  let spec = @widgets.EmojiPickerSpec::new(tone_names=names, on_tone=t => {
    tones.push(t)
  })
  names.clear()
  let picked : Array[String] = []
  f.ui.emoji_picker(
    f.scope,
    f.root,
    700UL,
    emoji_set,
    s => picked.push(s),
    spec~,
  )
  |> ignore
  f.settle_hosted()
  let choice = f.ax().iter().find_first(r => r.label == "two").unwrap()
  assert_true(f.driver.push_ax_action_packed(1, choice.packed))
  f.settle_hosted()
  assert_eq(tones, [@widgets.MediumLight])
  assert_true(
    f.ax().iter().any(r => r.label == "original" && has(r.flags, ax_checked)),
  )
  let hand = f.ax().iter().find_first(r => r.label == "waving hand").unwrap()
  assert_true(f.driver.push_ax_action_packed(1, hand.packed))
  assert_eq(picked, ["👋"])
}

///|
test "a disabled picker with search text offers no AX edits or presses" {
  let w = emoji_fx()
  w.write("yes")
  let options = w.f.ax().filter(r => has(r.flags, ax_press))
  assert_true(options.length() > 0)
  w.enabled.set(false)
  w.f.settle_hosted()
  for node in options {
    w.f.driver.push_ax_action_packed(1, node.packed) |> ignore
  }
  w.press(@engine.vk_return)
  assert_eq(w.picked, [])
  assert_eq(w.tone.peek(), @widgets.Untoned)
  assert_eq(
    w.f
    .ax()
    .filter(r => has_any(r.flags, ax_press | ax_settable))
    .map(r => r.label),
    [],
  )
}

///|
test "two inline pickers keep search state and keys separate" {
  let f = layered_fx(w=680.0)
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let picked : Array[(UInt64, String)] = []
  for key in [700UL, 701UL] {
    f.ui.emoji_picker(f.scope, line, key, emoji_set, s => picked.push((key, s)))
    |> ignore
  }
  f.settle_hosted()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(emoji_field)))
  for c in "rocket" {
    f.type_char(c)
  }
  f.settle_hosted()
  f.press(@engine.vk_return) |> ignore
  assert_eq(picked, [(700UL, "🚀")])
  assert_eq(f.scene().duplicate_key_count(), 0)
  assert_true(f.ax().iter().any(r => r.label == "grinning face"))
}

///|
test "scrolling results keeps the popover anchored in every frame" {
  let f = layered_fx()
  f.ui.surface(
    f.scope,
    f.root,
    layout=@engine.LayoutStyle::default().with_h(Pt(60.0)),
  )
  |> ignore
  let anchor = f.ui.button(f.scope, f.root, 90UL, () => "Pick", () => ())
  let open = f.scope.signal(true)
  assert_true(
    f.ui.popover(
      f.scope,
      91UL,
      anchor,
      () => open.get(),
      (sc, at) => f.ui.emoji_picker(sc, at, 700UL, emoji_set, _ => ()) |> ignore,
      _ => open.set(false),
      width=() => 0.0,
    ),
  )
  f.settle_hosted()
  let field = f.key_rect(emoji_field)
  assert_true(field.y > 0.0)
  let r = f.key_rect(emoji_panel)
  assert_true(
    f.driver.push_scroll(r.x + 10.0, r.y + 10.0, 0.0, 100.0, precise=true),
  )
  for _ in 0..<4 {
    f.driver.take_actions() |> ignore
    f.frame()
    assert_eq(f.key_rect(emoji_field).y, field.y)
  }
  f.settle_hosted()
  assert_false(f.driver.needs_frame())
}

///|
test "disposing the picker during a cell press cancels the pick" {
  let f = layered_fx()
  let sc = f.scope.child()
  let picked : Array[String] = []
  f.ui.emoji_picker(sc, f.root, 700UL, emoji_set, s => picked.push(s)) |> ignore
  f.settle_hosted()
  let r = f.key_rect(emoji_panel)
  let (x, y) = (r.x + 18.0, r.y + 54.0)
  f.driver.push_pointer(x, y, Down)
  f.settle_hosted()
  sc.dispose()
  f.driver.push_pointer(x, y, Up)
  f.settle_hosted()
  assert_eq(picked, [])
  assert_false(f.driver.needs_frame())
}

///|
test "an anchor removed by a scroll effect dismisses the picker once before idle" {
  let f = layered_fx()
  let owner = f.scope.child()
  let anchor = f.ui.button(owner, f.root, 90UL, () => "Open", () => ())
  let list = @signal.mount_virtual_list(
    f.scope,
    f.root,
    92UL,
    row_h=20.0,
    viewport_h=100.0,
    () => 100,
    (_, _, _) => (),
  )
  f.driver.track_virtual_list(list)
  let scroll = f.driver.watch_scroll(list.node())
  f.scope.effect(() => if scroll.offset().1 > 0.0 { owner.dispose() })
  let open = f.scope.signal(true)
  let dismissed = []
  assert_true(
    f.ui.popover(
      f.scope,
      91UL,
      anchor,
      () => open.get(),
      (sc, at) => f.ui.emoji_picker(sc, at, 700UL, emoji_set, _ => ()) |> ignore,
      reason => {
        dismissed.push(reason)
        open.set(false)
      },
      width=() => 0.0,
    ),
  )
  f.settle_hosted()
  scroll.set_offset(0.0, 100.0)
  f.settle_hosted()
  assert_eq(scroll.offset().1, 100.0)
  assert_eq(dismissed, [AnchorLost])
}
