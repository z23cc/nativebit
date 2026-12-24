///|
fn Fx::capture_copies(self : Fx) -> Array[String] {
  let writes = []
  self.driver.set_clipboard_writer(
    Some((text, done) => {
      writes.push(text)
      done(Done)
    }),
  )
  writes
}

///|
fn Fx::selection_line(
  self : Fx,
  parent : @signal.NodeHandle,
  text : String,
) -> @signal.NodeHandle {
  self.ui.text(self.scope, parent, () => text, size=10.0, color=p => {
    p.text_primary
  })
}

///|
/// The deterministic shaper advances 6 pt per Latin letter at 10 pt.
fn selectable_fx(
  language~ : String = "en",
  follow~ : () -> Unit = () => (),
  on_copy? : (@signal.ClipboardResult) -> Unit,
  menu~ : Bool = true,
) -> (
  Fx,
  @signal.TextRegion,
  @nb.Rect,
  @nb.Rect,
  @engine.DeterministicMetricsShaper,
) raise {
  let f = layered_fx()
  let area = f.ui
    .with_words(@widgets.words_for_language(() => language))
    .selectable(
      f.scope,
      f.root,
      10UL,
      menu~,
      on_copy?,
      copy_label="Duplicate",
      select_all_label="Everything",
    )
  let plain = f.selection_line(area.node, "one two")
  let rich = f.ui.rich_text(
    f.scope,
    area.node,
    () => {
      [
        @widgets.RichRun::new("red "),
        @widgets.RichRun::new("blue", on_press=follow),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let first = (node : @signal.NodeHandle) => {
    f.driver.text_range_rects(node, 0, 1)[0]
  }
  (f, area.region, first(plain), first(rich), shaper)
}

///|
fn check_selection(
  region : @signal.TextRegion,
  anchor : Int32,
  focus : Int32,
  text : String,
) -> Unit raise {
  assert_eq(
    region.selection().map(s => (s.0.offset, s.1.offset)),
    Some((anchor, focus)),
  )
  assert_eq(region.selected_text(), text)
  assert_eq(region.has_selection(), !text.is_empty())
}

///|
test "drag across plain and rich text copies in reading order and Shift-click keeps the anchor" {
  let (f, region, a, b, _) = selectable_fx()
  let writes = f.capture_copies()
  for (start, end, i, j) in [(a, b, 1, 3), (b, a, 3, 1)] {
    f.driver.push_pointer(
      start.x + Float::from_int(i) * 6.0,
      start.y + 4.0,
      Down,
    )
    let x = end.x + Float::from_int(j) * 6.0
    f.driver.push_pointer(x, end.y + 4.0, Move)
    f.driver.push_pointer(x, end.y + 4.0, Up)
    check_selection(region, i, j, "ne two\nred")
    region.copy()
  }
  assert_eq(writes, ["ne two\nred", "ne two\nred"])
  f.driver.push_pointer(a.x + 24.0, a.y + 4.0, Down, mods=@engine.mod_shift)
  f.driver.push_pointer(a.x + 24.0, a.y + 4.0, Up)
  check_selection(region, 3, 4, "two\nred")
}

///|
test "motion under 3 pt across a caret boundary does not select and Escape cancels a drag" {
  let (f, region, a, _, _) = selectable_fx()
  let y = a.y + 4.0
  f.driver.push_pointer(a.x + 2.0, y, Down)
  f.driver.push_pointer(a.x + 4.0, y, Move)
  f.driver.push_pointer(a.x + 4.0, y, Up)
  check_selection(region, 0, 0, "")
  f.driver.push_pointer(a.x + 1.0, y, Down)
  f.driver.push_pointer(a.x + 18.0, y, Move)
  check_selection(region, 0, 3, "one")
  f.press(@engine.vk_escape) |> ignore
  assert_false(f.driver.dragging())
  f.driver.push_pointer(a.x + 36.0, y, Move)
  f.driver.push_pointer(a.x + 36.0, y, Up)
  check_selection(region, 0, 3, "one")
}

///|
test "double and triple clicks extend by whole words and lines" {
  for
    (count, start, initial, end, extended) in [
      (2, 4, "two", 3, "two\nred"),
      (3, 0, "one two", 8, "one two\nred blue"),
    ] {
    let (f, region, a, b, _) = selectable_fx()
    for i in 1..<(count + 1) {
      f.driver.push_pointer(
        a.x + 31.0,
        a.y + 4.0,
        Down,
        now_ns=i.to_uint64() * 100_000_000UL,
      )
      if i < count {
        f.driver.push_pointer(a.x + 31.0, a.y + 4.0, Up)
      }
    }
    check_selection(region, start, 7, initial)
    f.driver.push_pointer(b.x + 7.0, b.y + 4.0, Move)
    f.driver.push_pointer(b.x + 7.0, b.y + 4.0, Up)
    check_selection(region, start, end, extended)
  }
}

///|
test "a link click preserves selection and a drag even within the link never follows" {
  let mut opens = 0
  let (f, region, _, b, _) = selectable_fx(follow=() => opens += 1)
  region.select_all()
  let y = b.y + 4.0
  f.click_at(b.x + 30.0, y)
  assert_eq(opens, 1)
  check_selection(region, 0, 8, "one two\nred blue")
  for (offset, text) in [(7, "lu"), (0, "red b")] {
    f.driver.push_pointer(b.x + 30.0, y, Down)
    let x = b.x + Float::from_int(offset) * 6.0
    f.driver.push_pointer(x, y, Move)
    f.driver.push_pointer(x, y, Up)
    check_selection(region, 5, offset, text)
    assert_eq(opens, 1)
  }
}

///|
test "controls, skipped nodes and nested regions are outside the outer selection" {
  let f = layered_fx()
  let outer = f.ui.selectable(f.scope, f.root, 10UL)
  f.selection_line(outer.node, "left") |> ignore
  f.ui.button(f.scope, outer.node, 11UL, () => "Ignore", () => ()) |> ignore
  assert_true(f.driver.skip_selection(f.selection_line(outer.node, "marker")))
  let inner = f.ui.selectable(f.scope, outer.node, 12UL)
  f.selection_line(inner.node, "inside") |> ignore
  f.selection_line(outer.node, "right") |> ignore
  let mut presses = 0
  let button = f.ui.button(f.scope, f.root, 13UL, () => "Outside", () => {
    presses += 1
  })
  f.frame()
  outer.region.select_all()
  check_selection(outer.region, 0, 5, "left\nright")
  f.click(button)
  assert_eq(presses, 1)
  check_selection(outer.region, 0, 5, "left\nright")
  inner.region.select_all()
  check_selection(inner.region, 0, 6, "inside")
  assert_true(outer.region.selection() is None)
}

///|
test "a field inside a selectable takes focus and selects its own text" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  f.selection_line(area.node, "outside") |> ignore
  let buffer = @signal.TextBuffer::new(f.scope, initial="edit here")
  let field = f.ui.text_input(f.scope, area.node, 11UL, buffer)
  f.frame()
  area.region.select_all()
  check_selection(area.region, 0, 7, "outside")
  let r = f.driver.text_range_rects(field, 0, 4)[0]
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(r.x + 1.0, y, Down)
  assert_true(f.is_focused(field))
  assert_false(f.driver.dragging())
  assert_true(area.region.selection() is None)
  f.driver.push_pointer(r.x + r.w, y, Move)
  f.driver.push_pointer(r.x + r.w, y, Up)
  assert_eq(buffer.selection(), (0, 4))
  assert_eq(buffer.selected_text(), "edit")
  assert_true(area.region.selection() is None)
}

///|
fn Fx::drag_right(self : Fx, x : Float, y : Float) -> Unit {
  self.driver.push_pointer(x, y, Down)
  self.driver.push_pointer(x + 18.0, y, Move)
  self.driver.push_pointer(x + 18.0, y, Up)
}

///|
test "a drag beside a selectable reaches its parent and a drag on the text stays inside" {
  let f = layered_fx()
  let outer = f.ui.row(f.scope, f.root)
  let phases = []
  assert_true(f.driver.on_drag(outer, e => phases.push(e.phase)))
  let area = f.ui.selectable(
    f.scope,
    outer,
    10UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)),
  )
  let text = f.selection_line(area.node, "one two")
  f.frame()
  let r = f.driver.text_range_rects(text, 0, 1)[0]
  f.drag_right(r.x + 100.0, r.y + 4.0)
  assert_eq(phases, [Down, Move, Up])
  assert_true(area.region.selection() is None)
  phases.clear()
  f.drag_right(r.x + 1.0, r.y + 4.0)
  check_selection(area.region, 0, 3, "one")
  assert_true(phases.is_empty())
}

///|
test "a control with its own drag inside a selectable keeps the press" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  let text = f.selection_line(area.node, "one two")
  let button = f.ui.button(f.scope, area.node, 11UL, () => "Drag", () => ())
  let phases = []
  assert_true(f.driver.on_drag(button, e => phases.push(e.phase)))
  f.frame()
  let (x, y) = center(f.scene().abs_rect(button.id()).unwrap())
  let r = f.driver.text_range_rects(text, 0, 1)[0]
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(r.x + 1.0, r.y + 4.0, Move)
  f.driver.push_pointer(r.x + 1.0, r.y + 4.0, Up)
  assert_eq(phases, [Down, Move, Up])
  assert_true(area.region.selection() is None)
}

///|
test "a click on selectable text clicks its parent but a drag selecting text does not" {
  let f = layered_fx()
  let outer = f.ui.column(f.scope, f.root)
  let mut clicks = 0
  assert_true(f.driver.on_action(outer, () => clicks += 1))
  let area = f.ui.selectable(f.scope, outer, 10UL)
  let text = f.selection_line(area.node, "one two")
  f.frame()
  let r = f.driver.text_range_rects(text, 0, 1)[0]
  f.click_at(r.x + 1.0, r.y + 4.0)
  assert_eq(clicks, 1)
  assert_true(area.region.selection() is None)
  f.drag_right(r.x + 1.0, r.y + 4.0)
  check_selection(area.region, 0, 3, "one")
  assert_eq(clicks, 1)
}

///|
test "Mod+A and Mod+C copy the full selection and deliver host receipts" {
  let results = []
  let (f, region, a, _, _) = selectable_fx(on_copy=r => results.push(r))
  let writes = []
  let receipts : Array[(@signal.ClipboardResult) -> Unit] = []
  f.driver.set_clipboard_writer(
    Some((text, done) => {
      writes.push(text)
      receipts.push(done)
    }),
  )
  f.click_at(a.x + 6.0, a.y + 4.0)
  let pm = f.driver.primary_mod()
  f.driver.push_key(@signal.KeyInput::chord(pm, 'a')) |> ignore
  check_selection(region, 0, 8, "one two\nred blue")
  for i, result in [@signal.ClipboardResult::Done, Denied] {
    f.driver.push_key(@signal.KeyInput::chord(pm, 'c')) |> ignore
    assert_eq(writes[i], "one two\nred blue")
    assert_eq(results.length(), i)
    receipts[i](result)
  }
  assert_eq(results, [Done, Denied])
  f.press(@engine.vk_escape) |> ignore
  assert_true(region.selection() is None)
}

///|
test "Shift arrows extend by character, word and line at the same column" {
  let (f, region, a, _, _) = selectable_fx()
  f.click_at(a.x + 6.0, a.y + 4.0)
  let shift = @engine.mod_shift
  let word = shift | @engine.mod_alt
  for
    (key, mods, end, text) in [
      (@engine.vk_right, shift, 2, "n"),
      (@engine.vk_down, shift, 2, "ne two\nre"),
      (@engine.vk_up, shift, 2, "n"),
      (@engine.vk_right, word, 3, "ne"),
      (@engine.vk_right, word, 7, "ne two"),
      (@engine.vk_left, word, 4, "ne "),
      (@engine.vk_left, shift, 3, "ne"),
    ] {
    f.press(key, mods~) |> ignore
    check_selection(region, 1, end, text)
  }
}

///|
test "Escape clears a focused selection before dismissing the dialog" {
  let f = layered_fx()
  let open = f.scope.signal(true)
  let area : Ref[@signal.TextRegion?] = Ref(None)
  assert_true(
    f.ui.dialog(
      f.scope,
      10UL,
      () => open.get(),
      "Read",
      (sc, panel) => {
        let box = f.ui.selectable(sc, panel, 11UL)
        f.ui.text(sc, box.node, () => "dialog", size=10.0, color=p => {
          p.text_primary
        })
        |> ignore
        area.val = Some(box.region)
      },
      _ => open.set(false),
    ),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  f.frame_with(shaper)
  let region = area.val.unwrap()
  region.select_all()
  assert_true(f.is_focused(region.node))
  check_selection(region, 0, 6, "dialog")
  f.press(@engine.vk_escape) |> ignore
  assert_true(open.peek())
  assert_true(region.selection() is None)
  f.press(@engine.vk_escape) |> ignore
  assert_false(open.peek())
}

///|
test "a drag past the viewport scrolls on the timer until release or the last row" {
  for release in [true, false] {
    let f = layered_fx()
    let scroll = f.ui.scroll_area(
      f.scope,
      f.root,
      10UL,
      height=40.0,
      auto_hide=false,
    )
    let area = f.ui.selectable(f.scope, scroll.viewport, 11UL)
    for row in ["a", "b", "c", "d", "e", "f", "g", "h"] {
      f.selection_line(area.node, row) |> ignore
    }
    let shaper = @engine.DeterministicMetricsShaper::new()
    f.frame_with(shaper)
    let r = f.scene().abs_rect(scroll.viewport.id()).unwrap()
    let y = r.y + r.h + 40.0
    f.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down)
    f.driver.push_pointer(r.x + 10.0, y, Move)
    f.driver.set_frame_time(100UL)
    f.frame_with(shaper)
    assert_eq(scroll.scroll.offset().1, 0.0)
    assert_eq(f.driver.work_wait_ms(100UL, -1), 16)
    f.driver.set_frame_time(116UL)
    f.frame_with(shaper)
    let first = scroll.scroll.offset().1
    assert_true(first > 0.0 && !scroll.scroll.at_edge().3)
    if release {
      f.driver.push_pointer(r.x + 10.0, y, Up)
    }
    for tick in 2..<15 {
      f.driver.set_frame_time(100UL + tick.to_uint64() * 16UL)
      f.frame_with(shaper)
    }
    assert_eq(f.driver.work_wait_ms(324UL, -1), -1)
    if release {
      assert_eq(scroll.scroll.offset().1, first)
    } else {
      assert_true(scroll.scroll.at_edge().3)
      check_selection(area.region, 0, 1, "a\nb\nc\nd\ne\nf\ng\nh")
      f.driver.push_pointer(r.x + 10.0, y, Up)
    }
  }
}

///|
test "drag to the end of a cut line copies the hidden text without an ellipsis" {
  for ellipsis in [true, false] {
    let f = layered_fx(w=48.0)
    let area = f.ui.selectable(f.scope, f.root, 10UL)
    let text = "one two three four"
    let line = f.ui.text(
      f.scope,
      area.node,
      () => text,
      size=10.0,
      color=p => p.text_primary,
      format=@engine.TextFormat::new(max_lines=1, ellipsis~),
      wrap=true,
      layout=@engine.LayoutStyle::default().with_w(Pt(48.0)),
    )
    let writes = f.capture_copies()
    f.frame()
    assert_true(line.is_text_truncated())
    let r = f.scene().abs_rect(line.id()).unwrap()
    f.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down)
    f.driver.push_pointer(r.x + r.w, r.y + 4.0, Move)
    f.driver.push_pointer(r.x + r.w, r.y + 4.0, Up)
    check_selection(area.region, 0, text.length(), text)
    area.region.copy()
    assert_eq(writes, [text])
  }
}

///|
test "the optional selection menu uses custom labels, preserves Copy and selects all" {
  for menu in [false, true] {
    let (f, region, a, _, shaper) = selectable_fx(menu~)
    let writes = f.capture_copies()
    f.driver.push_pointer(a.x + 1.0, a.y + 4.0, Down)
    f.driver.push_pointer(a.x + 18.0, a.y + 4.0, Up)
    check_selection(region, 0, 3, "one")
    for select_all in [false, true] {
      f.driver.push_pointer(a.x + 6.0, a.y + 4.0, Down, button=Secondary)
      f.frame_with(shaper)
      f.frame_with(shaper)
      let rows = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).filter(r => {
        r.role == 9U
      })
      if !menu {
        assert_eq(rows.length(), 0)
        break
      }
      assert_eq(rows.map(r => r.label), ["Duplicate", "Everything"])
      if select_all {
        f.press(@engine.vk_down) |> ignore
      }
      f.press(@engine.vk_return) |> ignore
      f.frame_with(shaper)
      f.frame_with(shaper)
      assert_eq(writes, ["one"])
      if select_all {
        check_selection(region, 0, 8, "one two\nred blue")
      } else {
        check_selection(region, 0, 3, "one")
      }
    }
  }
}

///|
test "the selection cursor follows plain text but not links, controls or outside text" {
  let (f, region, plain, rich, shaper) = selectable_fx()
  let button = f.ui.button(f.scope, region.node, 11UL, () => "Action", () => ())
  let outside = f.selection_line(f.root, "outside")
  f.frame_with(shaper)
  let (x, y) = center(plain)
  f.driver.push_pointer(x, y, Move)
  assert_eq(
    f.scene().text_of(f.scene().hit_test_accepted(x, y)).map(t => t.0),
    Some("one two"),
  )
  assert_eq(f.driver.cursor(), Some(IBeam))
  f.driver.push_pointer(rich.x + 30.0, rich.y + 4.0, Move)
  assert_eq(f.driver.cursor(), Some(PointingHand))
  // The press on the link follows it until it has become a selection, which then goes anywhere.
  f.driver.push_pointer(rich.x + 30.0, rich.y + 4.0, Down)
  f.driver.push_pointer(rich.x + 31.0, rich.y + 4.0, Move)
  assert_eq(f.driver.cursor(), Some(PointingHand))
  let (bx, by) = center(f.scene().abs_rect(button.id()).unwrap())
  f.driver.push_pointer(bx, by, Move)
  assert_eq(f.driver.cursor(), Some(IBeam))
  f.driver.push_pointer(bx, by, Up)
  assert_eq(f.driver.cursor(), None)
  for
    r in [
      f.scene().abs_rect(button.id()).unwrap(),
      f.driver.text_range_rects(outside, 0, 1)[0],
    ] {
    let (x, y) = center(r)
    f.driver.push_pointer(x, y, Move)
    assert_eq(f.driver.cursor(), None)
  }
}
