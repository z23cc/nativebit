///|
test "only the plain text opens the region menu, leaving controls to their own menus" {
  let results = []
  for target in ["field", "button", "text"] {
    let f = layered_fx()
    let area = f.ui.selectable(
      f.scope,
      f.root,
      10UL,
      copy_label="Region copy",
      select_all_label="Region all",
    )
    let plain = f.selection_line(area.node, "paragraph")
    let buffer = @signal.TextBuffer::new(f.scope, initial="edit here")
    let field = f.ui.text_input(f.scope, area.node, 11UL, buffer)
    let button = f.ui.button(f.scope, area.node, 12UL, () => "Button", () => ())
    let shaper = @engine.DeterministicMetricsShaper::new()
    f.frame_with(shaper)
    area.region.select_all()
    assert_true(f.driver.focus_id(button.id()))
    let rect = match target {
      "field" => f.driver.text_range_rects(field, 0, 4)[0]
      "button" => f.scene().abs_rect(button.id()).unwrap()
      _ => f.driver.text_range_rects(plain, 0, 4)[0]
    }
    let (x, y) = center(rect)
    f.driver.push_pointer(x, y, Down, button=Secondary)
    let took = f.is_focused(area.node)
    f.frame_with(shaper)
    f.frame_with(shaper)
    let rows = ax_view(f.driver.encode_ax_packet_v6(1U).unwrap())
      .filter(a => a.role == 9U && a.label.has_prefix("Region "))
      .map(a => a.label)
    results.push(
      (rows, took || f.is_focused(area.node), area.region.selected_text()),
    )
  }
  assert_eq(results[2].0, ["Region copy", "Region all"])
  assert_eq(results[:2].to_owned(), [
    ([], false, "paragraph"),
    ([], false, "paragraph"),
  ])
}

///|
test "dragging to an ellipsis includes the rest of the logical line without its terminator" {
  let copied = []
  for text in ["one\ntwo", "one\r\ntwo", "one two three four\nhidden"] {
    let f = layered_fx(w=48.0)
    let area = f.ui.selectable(f.scope, f.root, 10UL)
    let line = f.ui.text(
      f.scope,
      area.node,
      () => text,
      size=10.0,
      color=p => p.text_primary,
      format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
      wrap=true,
      layout=@engine.LayoutStyle::default().with_w(Pt(48.0)),
    )
    f.frame()
    let r = f.scene().abs_rect(line.id()).unwrap()
    f.drag((r.x + 1.0, r.y + 4.0), (r.x + r.w, r.y + 4.0))
    let writes = f.capture_copies()
    area.region.copy()
    copied.push(writes)
  }
  assert_eq(copied, [["one"], ["one"], ["one two three four"]])
}

///|
test "vertical selection stays in its visual column across two rows of paragraphs" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  let cells = []
  for pair in [["left", "right"], ["lower", "other"]] {
    let row = f.ui.row(f.scope, area.node, gap=50.0)
    for word in pair {
      let cell = f.ui.surface(f.scope, row, layout=zoom_box_layout(60.0, 20.0))
      cells.push(f.selection_line(cell, word))
    }
  }
  f.frame()
  let selections = []
  for i in 0..<2 {
    let r = f.driver.text_range_rects(cells[i], 0, 1)[0]
    f.click_at(r.x + 1.0, r.y + 4.0)
    let start = area.region.selection()
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    let text = area.region.selected_text()
    f.press(@engine.vk_up, mods=@engine.mod_shift) |> ignore
    selections.push((text, area.region.selection() == start))
  }
  assert_eq(selections, [("left\nright\n", true), ("right\nlower\n", true)])
}

///|
priv struct ZoomSelection {
  f : Fx
  region : @signal.TextRegion
  line : @signal.NodeHandle
  shaper : @engine.DeterministicMetricsShaper
}

///|
fn zoom_selection(panned : Bool) -> ZoomSelection raise {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let regions = []
  let lines = []
  let (view, _) = zoom_view(f, 400.0, 300.0, fitted=false, build=(sc, page) => {
    let area = f.ui.selectable(sc, page, 12UL, layout={
      ..zoom_box_layout(300.0, 40.0),
      margin_t: if panned {
        150.0
      } else {
        0.0
      },
    })
    regions.push(area.region)
    lines.push(f.selection_line(area.node, "one two three four five six"))
  })
  f.text_frames(shaper)
  view.zoom_to(2.0)
  view.pan_by(1000.0, 1000.0) |> ignore
  if panned {
    view.pan_by(-24.0, -290.0) |> ignore
  }
  f.text_frames(shaper)
  assert_eq(view.scale(), 2.0)
  assert_false(view.is_fitted())
  { f, region: regions[0], line: lines[0], shaper, }
}

///|
fn ZoomSelection::word(self : ZoomSelection) -> @nb.Rect {
  let glyphs = self.f.driver.text_range_rects(self.line, 4, 7)[0]
  self.f.scene().accepted_node(self.line.id()).unwrap().map.map_rect(glyphs)
}

///|
test "press and drag select and copy the word under the pointer at 200 percent" {
  let results = []
  for panned in [false, true] {
    let z = zoom_selection(panned)
    let r = z.word()
    let y = r.y + r.h / 2.0
    let writes = z.f.capture_copies()
    let d = z.f.driver
    d.push_pointer(r.x + 1.0, y, Down)
    let start = z.region.selection().map(s => s.0.offset)
    d.push_pointer(r.x + r.w, y, Move)
    d.push_pointer(r.x + r.w, y, Up)
    z.region.copy()
    results.push((start, z.region.selection().map(s => s.1.offset), writes))
  }
  assert_eq(results, [(Some(4), Some(7), ["two"]), (Some(4), Some(7), ["two"])])
}

///|
test "double click takes the zoomed word even after panning" {
  let words = []
  for panned in [false, true] {
    let z = zoom_selection(panned)
    let (x, y) = center(z.word())
    for t in [100_000_000UL, 200_000_000UL] {
      z.f.driver.push_pointer(x, y, Down, now_ns=t)
      z.f.driver.push_pointer(x, y, Up)
    }
    words.push(z.region.selected_text())
  }
  assert_eq(words, ["two", "two"])
}

///|
test "selection quads cover the zoomed glyphs even on a line revealed only by panning" {
  let actual = []
  let expected = []
  for panned in [false, true] {
    let z = zoom_selection(panned)
    z.region.select_all()
    let p = z.region.selection().unwrap().0
    assert_true(z.region.select({ ..p, offset: 4, }, { ..p, offset: 7, }))
    z.f.text_frames(z.shaper)
    let packet = @engine.decode_packet(z.f.driver.staged_packet().unwrap())
    let ink = z.f.ui.palette.peek().selection()
    let r = z.word()
    assert_eq(r.w, 36.0)
    assert_true(r.y >= 0.0 && r.y + r.h <= 100.0)
    actual.push(
      packet.quads.filter(q => q.fill == ink).map(q => (q.x, q.y, q.w, q.h)),
    )
    expected.push([(r.x, r.y, r.w, r.h)])
  }
  assert_eq(actual, expected)
}

///|
test "keyboard selection reveals the moving end through the zoom viewport" {
  let z = zoom_selection(false)
  z.region.select_all()
  let p = z.region.selection().unwrap().0
  assert_true(z.region.select(p, p))
  for _ in 0..<21 {
    z.f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
    z.f.text_frames(z.shaper)
  }
  assert_eq(z.region.selection().unwrap().1.offset, 21)
  let caret = z.f.scene().text_caret_rect(z.shaper, z.line.id(), 21).unwrap()
  let shown = z.f.scene().accepted_node(z.line.id()).unwrap().map.map_rect(caret)
  assert_true(
    shown.x >= 0.0 && shown.x + shown.w <= 200.0,
    msg=shown.x.to_string(),
  )
}
