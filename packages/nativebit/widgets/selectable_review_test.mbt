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
    let rows = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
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
  let shown = z.f.scene().accepted_node(z.line.id()).unwrap().map.map_rect(
    caret,
  )
  assert_true(
    shown.x >= 0.0 && shown.x + shown.w <= 200.0,
    msg=shown.x.to_string(),
  )
}

///|
test "double click and dragging back into the middle of an emoji take the whole character" {
  for emoji in ["👩‍💻", "🇺🇸"] {
    let f = layered_fx()
    let area = f.ui.selectable(f.scope, f.root, 10UL)
    let line = f.selection_line(area.node, "a " + emoji + " b")
    f.frame()
    let end = 2 + emoji.length()
    let r = f.driver.text_range_rects(line, 2, end)[0]
    let (x, y) = center(r)
    for t in [100_000_000UL, 200_000_000UL] {
      f.driver.push_pointer(x, y, Down, now_ns=t)
      f.driver.push_pointer(x, y, Up)
    }
    check_selection(area.region, 2, end, emoji)
    area.region.clear()
    f.drag((r.x + r.w, y), (x, y))
    check_selection(area.region, end, 2, emoji)
  }
}

///|
test "an editable field owns select all and shift arrows inside a selectable" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  f.selection_line(area.node, "outside") |> ignore
  let buffer = @signal.TextBuffer::new(f.scope, initial="edit")
  let field = f.ui.text_input(f.scope, area.node, 11UL, buffer)
  f.frame()
  f.click(field)
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  assert_eq(buffer.selected_text(), "edit")
  assert_true(area.region.selection() is None)
  for
    (key, selector, expected) in [
      (@engine.vk_left, @engine.sel_move_left_and_modify_selection, "edi"),
      (@engine.vk_right, @engine.sel_move_right_and_modify_selection, "edit"),
    ] {
    let event = {
      ..@signal.KeyInput::key(key, mods=@engine.mod_shift),
      selector,
    }
    assert_eq(f.driver.push_key(event), L1)
    assert_eq(buffer.selected_text(), expected)
    assert_true(area.region.selection() is None)
  }
}

///|
test "a region takes context presses on padding and skipped markers but passes a drag control to its parent" {
  for target in ["marker", "padding", "drag"] {
    let f = layered_fx()
    let outer = f.ui.column(f.scope, f.root)
    let area = f.ui.selectable(
      f.scope,
      outer,
      10UL,
      layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        pad_b: 30.0,
      },
      copy_label="Region copy",
      select_all_label="Region all",
    )
    let marker = f.selection_line(area.node, "marker")
    let handle = f.selection_line(area.node, "drag")
    f.selection_line(area.node, "text") |> ignore
    assert_true(f.driver.skip_selection(marker))
    assert_true(f.driver.on_drag(handle, _ => ()))
    assert_true(
      f.ui.context_menu(
        f.scope,
        outer,
        51UL,
        f.scope.signal(@widgets.MenuModel::closed()),
        _ => [@widgets.menu_action(1UL, "Parent", 1U)],
        _ => (),
      ),
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    f.frame_with(shaper)
    let r = f.scene().abs_rect(area.node.id()).unwrap()
    let (x, y) = match target {
      "padding" => (r.x + 10.0, r.y + r.h - 5.0)
      "marker" => center(f.driver.text_range_rects(marker, 0, 1)[0])
      _ => center(f.driver.text_range_rects(handle, 0, 1)[0])
    }
    f.driver.push_pointer(x, y, Down, button=Secondary)
    f.frame_with(shaper)
    f.frame_with(shaper)
    let rows = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
      .filter(a => a.role == 9U)
      .map(a => a.label)
    assert_eq(
      rows,
      if target == "drag" {
        ["Parent"]
      } else {
        ["Region copy", "Region all"]
      },
      msg=target,
    )
  }
}

///|
test "the last paragraph of one column is not followed down into another column" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  let row = f.ui.row(f.scope, area.node, gap=32.0)
  let cells = []
  for column in [["one", "two", "last"], ["right", "middle", "end"]] {
    let box = f.ui.surface(f.scope, row, layout={
      ..zoom_box_layout(100.0, 90.0),
      direction: Column,
    })
    for word in column {
      cells.push(f.selection_line(box, word))
    }
  }
  f.frame()
  let r = f.driver.text_range_rects(cells[2], 0, 1)[0]
  f.click_at(r.x + 1.0, r.y + 4.0)
  f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
  check_selection(area.region, 0, 4, "last")
}

///|
test "Shift Down steps over the stack in the adjacent cell" {
  let f = layered_fx()
  let area = f.ui.selectable(f.scope, f.root, 10UL)
  let top = f.ui.row(f.scope, area.node)
  let cell = (row : @signal.NodeHandle) => {
    f.ui.surface(f.scope, row, layout={
      ..zoom_box_layout(90.0, 32.0),
      direction: Column,
    })
  }
  let a = f.selection_line(cell(top), "A")
  let stack = cell(top)
  f.selection_line(stack, "B1") |> ignore
  f.selection_line(stack, "B2") |> ignore
  let below = f.ui.row(f.scope, area.node)
  f.selection_line(cell(below), "C") |> ignore
  f.selection_line(cell(below), "D") |> ignore
  f.frame()
  let r = f.driver.text_range_rects(a, 0, 1)[0]
  f.click_at(r.x + 1.0, r.y + 4.0)
  f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
  check_selection(area.region, 0, 0, "A\nB1\nB2\n")
}

///|
fn selection_scroller(
  f : Fx,
  parent : @signal.NodeHandle,
  width : Double,
) -> @widgets.ScrollArea {
  let holder = f.ui.surface(f.scope, parent, layout={
    ..zoom_box_layout(width, 50.0),
    direction: Column,
  })
  f.ui.scroll_area(
    f.scope,
    holder,
    101UL,
    height=50.0,
    horizontal=true,
    vertical=false,
  )
}

///|
test "a short line and a horizontal scroll preserve the goal column at normal and double scale" {
  for zoomed in [false, true] {
    let (f, _) = picture_fx()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let pages = []
    let zoom = if zoomed {
      let (z, _) = zoom_view(f, 400.0, 200.0, fitted=false, build=(_, page) => {
        pages.push(page)
      })
      Some(z)
    } else {
      pages.push(f.root)
      None
    }
    let scroller = selection_scroller(f, pages[0], 90.0)
    let area = f.ui.selectable(f.scope, scroller.viewport, 102UL, layout={
      ..zoom_box_layout(300.0, 42.0),
      direction: Column,
    })
    let line = f.selection_line(area.node, "abcdefghijklmnopqrstuvwxyz")
    f.selection_line(area.node, "x") |> ignore
    f.selection_line(area.node, "ABCDEFGHIJKLMNOPQRSTUVWXYZ") |> ignore
    f.text_frames(shaper)
    if zoom is Some(z) {
      z.zoom_to(2.0)
      z.pan_by(1000.0, 1000.0) |> ignore
      f.text_frames(shaper)
    }
    let map = f.scene().accepted_node(line.id()).unwrap().map
    assert_eq(map.scale().0, if zoomed { 2.0 } else { 1.0 })
    let r = map.map_rect(f.driver.text_range_rects(line, 12, 13)[0])
    f.click_at(r.x + 1.0, r.y + r.h / 2.0)
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    check_selection(area.region, 12, 1, "mnopqrstuvwxyz\nx")
    scroller.scroll.set_offset(48.0, 0.0)
    f.text_frames(shaper)
    assert_eq(scroller.scroll.offset().0, 48.0)
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    check_selection(area.region, 12, 12, "mnopqrstuvwxyz\nx\nABCDEFGHIJKL")
  }
}

///|
test "Shift Right reveals the caret through a zoom and a scroll area in either order" {
  let misses = []
  let pans = []
  for
    (zoom_inside, settle_focus) in [
      (false, true),
      (true, true),
      (false, false),
      (true, false),
    ] {
    let (f, _) = picture_fx()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let scrolls = []
    let scroller = (parent : @signal.NodeHandle) => {
      let box = selection_scroller(f, parent, 130.0)
      scrolls.push(box)
      box.viewport
    }
    let parent = if zoom_inside { scroller(f.root) } else { f.root }
    let zoom = @widgets.ZoomPan::new(f.scope, fitted=false)
    let pages = []
    let viewport = f.ui.zoom_pan(
      f.scope,
      parent,
      10UL,
      () => "Plan",
      zoom,
      (_, page) => pages.push(page),
      size=() => (400.0, 100.0),
      layout=zoom_box_layout(200.0, 50.0),
    )
    let body = if zoom_inside { pages[0] } else { scroller(pages[0]) }
    let area = f.ui.selectable(
      f.scope,
      body,
      12UL,
      layout=zoom_box_layout(300.0, 24.0),
    )
    let line = f.selection_line(area.node, "0123456789".repeat(4))
    f.text_frames(shaper)
    zoom.zoom_to(2.0)
    zoom.pan_by(1000.0, 1000.0) |> ignore
    f.text_frames(shaper)
    area.region.select_all()
    let p = { ..area.region.selection().unwrap().0, offset: 29, }
    assert_true(area.region.select(p, p))
    if settle_focus {
      f.text_frames(shaper)
    }
    f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
    f.text_frames(shaper)
    check_selection(area.region, 29, 30, "9")
    let scene = f.scene()
    let caret = scene.text_caret_rect(shaper, line.id(), 30).unwrap()
    let shown = scene.accepted_node(line.id()).unwrap().map.map_rect(caret)
    for box in [viewport, scrolls[0].viewport] {
      let r = scene.window_rect(box.id()).unwrap()
      if shown.x < r.x ||
        shown.x + shown.w > r.x + r.w ||
        shown.y < r.y ||
        shown.y + shown.h > r.y + r.h {
        misses.push((zoom_inside, settle_focus, shown.x, r.x, r.w))
      }
    }
    assert_true(scrolls[0].scroll.offset().0 > 0.0)
    pans.push(zoom.offset().0)
  }
  assert_eq(misses, [])
  assert_true(pans.iter().all(x => x < 0.0))
}

///|
test "Shift Down that scrolls a list to its next line leaves the zoom around the list where it is" {
  let f = layered_fx()
  let zoom = @widgets.ZoomPan::new(f.scope, fitted=false)
  let column = (w, h) => { ..zoom_box_layout(w, h), direction: Column, }
  let lists = []
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Page",
    zoom,
    (sc, page) => {
      let list = f.ui.surface(sc, page, key=12UL, layout=column(220.0, 90.0))
      let area = f.ui.selectable(sc, list, 13UL)
      for i in 0..<9 {
        let row = f.ui.surface(
          sc,
          area.node,
          layout=zoom_box_layout(90.0, 18.0),
        )
        f.selection_line(row, "line \{i}") |> ignore
      }
      lists.push((list, area.region))
    },
    size=() => (400.0, 340.0),
    layout=zoom_box_layout(300.0, 100.0),
  )
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.text_frames(shaper)
  zoom.pan_by(1000.0, 1000.0) |> ignore
  f.text_frames(shaper)
  let (list, region) = lists[0]
  f.drag((6.0, 6.0), (12.0, 6.0))
  f.text_frames(shaper)
  for _ in 0..<7 {
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    f.text_frames(shaper)
  }
  assert_true(region.selected_text().contains("line 6"))
  assert_true(f.scene().scroll_offset(list.id()).unwrap().1 > 40.0)
  assert_eq(zoom.offset(), (0.0, 0.0))
}

///|
test "a pending pan leaves presses, double clicks and drags in the last accepted frame" {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let regions = []
  let lines = []
  let (view, _) = zoom_view(f, 400.0, 200.0, fitted=false, build=(sc, page) => {
    let area = f.ui.selectable(sc, page, 12UL, layout={
      ..zoom_box_layout(200.0, 40.0),
      direction: Column,
    })
    regions.push(area.region)
    for text in ["alpha", "bravo"] {
      lines.push(f.selection_line(area.node, text))
    }
  })
  let region = regions[0]
  f.text_frames(shaper)
  view.zoom_to(2.0)
  view.pan_by(1000.0, 1000.0) |> ignore
  f.text_frames(shaper)
  let scene = f.scene()
  let line = scene.window_rect(lines[0].id()).unwrap()
  let (x, y) = (line.x + 12.0, line.y + line.h / 2.0)
  assert_eq(view.scale(), 2.0)
  region.select_all()
  let (first, last) = region.selection().unwrap()
  region.clear()
  assert_true(view.pan_by(0.0, -line.h.to_double()))
  let results = []
  for i, key in [first.key, last.key] {
    if i == 1 {
      f.text_frames(shaper)
    }
    assert_eq(scene.hit_test_accepted_ext(x, y), lines[i].id())
    f.driver.push_pointer(x, y, Down, now_ns=100_000_000UL)
    let pressed = region.selection().map(s => (s.0.key == key, s.0.offset))
    f.driver.push_pointer(x, y, Up)
    f.driver.push_pointer(x, y, Down, now_ns=200_000_000UL)
    f.driver.push_pointer(x, y, Up)
    let word = region.selected_text()
    f.drag((x, y), (x + 36.0, y))
    results.push((pressed, word, region.selected_text()))
  }
  assert_eq(results, [
    (Some((true, 1)), "alpha", "lph"),
    (Some((true, 1)), "bravo", "rav"),
  ])
}
