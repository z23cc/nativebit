///|
fn selection_color() -> @nb.Color {
  @nb.Color::rgb(14, 91, 211)
}

///|
fn selection_text(
  parent : @signal.NodeHandle,
  key : UInt64,
  text : String,
) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::text(
    parent.scope().child(),
    parent.scene(),
    key,
    text,
  )
  parent.append(node) |> ignore
  node
}

///|
test "ordinary text without a region does not request a selection cursor" {
  let (d, root) = watch_fx()
  let text = selection_text(root, 2UL, "plain")
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  d.push_pointer(2.0, 4.0, Move)
  assert_eq(d.scene().hit_test_accepted(2.0, 4.0), text.id())
  assert_true(d.cursor() != Some(IBeam))
}

///|
test "only edits before an endpoint or removal of its item invalidate a selection" {
  let (d, root) = watch_fx()
  let a = selection_text(root, 2UL, "first")
  let mid = selection_text(root, 3UL, "middle")
  let b = selection_text(root, 4UL, "last")
  let region = d.text_region(root, color=selection_color)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  region.select_all()
  let (first, last) = region.selection().unwrap()
  let start = { ..first, offset: 2, }
  assert_true(region.select(start, last))
  assert_eq(region.selected_text(), "rst\nmiddle\nlast")
  assert_true(d.scene().set_text(b.id(), "last grows"))
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_eq(region.selected_text(), "rst\nmiddle\nlast")
  assert_true(d.scene().set_text(mid.id(), "new"))
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_eq(region.selected_text(), "rst\nnew\nlast")
  assert_true(region.selection() == Some((start, last)))
  assert_true(d.scene().set_text(a.id(), "First"))
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_true(region.selection() is None)
  region.select_all()
  assert_eq(region.selected_text(), "First\nnew\nlast grows")
  b.scope().dispose()
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_true(region.selection() is None)
}

///|
test "programmatic and keyboard endpoints stay on UTF-16 scalar boundaries" {
  let (d, _) = query_label("a😀z", 100.0, @engine.TextFormat::plain())
  let region = d.text_region(d.root().unwrap(), color=selection_color)
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  region.select_all()
  let (start, end) = region.selection().unwrap()
  assert_eq(end.offset, 4)
  assert_true(region.select({ ..start, offset: 2, }, { ..end, offset: 2, }))
  let p = { ..start, offset: 1, }
  assert_true(region.selection() == Some((p, p)))
  for
    (key, offset, text) in [
      (@engine.vk_right, 3, "😀"),
      (@engine.vk_left, 1, ""),
    ] {
    d.push_key(@signal.KeyInput::key(key, mods=@engine.mod_shift)) |> ignore
    assert_true(region.selection() == Some((p, { ..p, offset, })))
    assert_eq(region.selected_text(), text)
  }
}

///|
test "window blur preserves the selection and text field focus clears it" {
  let (d, root) = watch_fx()
  selection_text(root, 2UL, "copy me") |> ignore
  let field = d
    .mount_text_field(
      root.scope(),
      root,
      3UL,
      @signal.TextBuffer::new(root.scope()),
      layout=field_layout(),
    )
    .unwrap()
  let region = d.text_region(root, color=selection_color)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  region.select_all()
  d.push_window_focus(false)
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_eq(region.selected_text(), "copy me")
  d.push_window_focus(true)
  assert_true(d.focus_id(field.id()))
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_true(region.selection() is None)
  region.take_focus()
  assert_true(region.selection() is None)
}

///|
test "a virtual list keeps unmounted ends, reveals a keyboard move and copies without building rows" {
  let (d, root) = watch_fx()
  let rows = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]
  let mut builds = 0
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    2UL,
    row_h=20.0,
    viewport_h=40.0,
    () => rows.length(),
    (sc, row, i) => {
      builds += 1
      let text = @signal.NodeHandle::text(
        sc,
        d.scene(),
        100UL + i.to_uint64(),
        rows[i],
      )
      ignore(row.append(text))
    },
    stride=1,
    overscan=0,
  )
  d.track_virtual_list(list)
  let revealed = []
  let items : @signal.TextItems = {
    count: () => rows.length(),
    key: i => 10UL + i.to_uint64(),
    index: k => if k >= 10UL && k < 20UL { Some(k.to_int() - 10) } else { None },
    text: i => rows[i],
    copied: None,
    shown: () => {
      let (first, end) = list.window()
      let shown = []
      for i in first..<end {
        shown.push((i, d.scene().children_ids(list.row_id(i).unwrap())[0]))
      }
      shown
    },
    joint: i => if i % 2 == 1 { "\t" } else { "" },
    reveal: i => revealed.push(i),
  }
  let region = d.text_region(root, color=selection_color, items=() => items)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  region.take_focus()
  let a : @signal.TextPoint = { key: 10UL, offset: 0, }
  let b : @signal.TextPoint = { key: 11UL, offset: 1, }
  let anchor = list.row_id(0).unwrap()
  assert_true(region.select(a, b))
  assert_true(d.scene().apply_scroll_request(list.id(), 0.0, 100.0))
  assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
  assert_false(d.scene().is_valid(anchor))
  assert_true(list.row_id(2) is None)
  assert_true(region.selection() == Some((a, b)))
  assert_eq(region.selected_text(), "a\tb")
  d.push_key(@signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift))
  |> ignore
  assert_eq(revealed, [2])
  assert_true(region.selection() == Some((a, { key: 12UL, offset: 0, })))
  let before = builds
  let writes = []
  d.set_clipboard_writer(
    Some((s, done) => {
      writes.push(s)
      done(Done)
    }),
  )
  region.select_all()
  region.copy()
  assert_true(region.selection() == Some((a, { key: 19UL, offset: 1, })))
  assert_eq(writes, ["a\tbc\tde\tfg\thi\tj"])
  assert_eq(builds, before)
  assert_eq(revealed, [2])
}

///|
test "removing either a code decoration or a selection keeps the other painter" {
  let red = @nb.Color::rgb(211, 14, 91)
  for remove_code in [true, false] {
    let (fx, _) = decorated_code("code", [Squiggle(0, 4, red)])
    let d = fx.driver
    let root = d.root().unwrap()
    let box = @signal.NodeHandle::box(root.scope().child(), d.scene(), 10UL)
    assert_true(root.append(box))
    selection_text(box, 11UL, "read") |> ignore
    let region = d.text_region(box, color=selection_color)
    fx.frame()
    region.select_all()
    let painted = fn() -> (Bool, Bool) raise {
      let quads = @engine.decode_packet(d.staged_packet().unwrap()).quads
      (
        quads.any(q => q.fill == red),
        quads.any(q => q.fill == selection_color()),
      )
    }
    fx.frame()
    assert_eq(painted(), (true, true))
    if remove_code {
      fx.field.scope().dispose()
    } else {
      box.scope().dispose()
    }
    fx.frame()
    assert_eq(painted(), (!remove_code, remove_code))
  }
}

///|
test "making a region focusable under a disabled box preserves its own enabled state" {
  let (d, root) = watch_fx()
  let child = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    5UL,
    layout=ax_row(),
  )
  assert_true(d.scene().set_control_flags(root.id(), @engine.ctrl_disabled))
  assert_true(root.append(child))
  d.text_region(child, color=selection_color) |> ignore
  assert_false(d.focus_id(child.id()))
  assert_true(d.scene().set_control_flags(root.id(), 0U))
  assert_true(d.focus_id(child.id()))
}
