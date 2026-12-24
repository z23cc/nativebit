///|
/// Scrolling and selecting where some of it is turned: distances are the scroller's own, and lines
/// follow each other as in the document. `turned_card` is in `turn_inside_test.mbt`.
let steep : Array[Float] = [0.0, 30.0, 75.0, 90.0, 120.0, 180.0, 270.0]

///|
fn TurnedCard::shown(self : TurnedCard, line : Int32) -> @engine.ShownNode {
  self.f.scene().accepted_node(self.lines[line].id()).unwrap()
}

///|
test "a drag past the edge of a turned card scrolls it as an upright one" {
  let scrolled = steep.map(rotate => {
    let card = turned_card(rotate, 0.0)
    let { f, region, lines, shaper, } = card
    let top = () => f.scene().abs_rect(lines[1].id()).unwrap().y
    let (x0, y0) = card.shown(1).window_point(15.0, 6.0)
    let (x1, y1) = card.shown(7).window_point(45.0, 6.0)
    let before = top()
    let start = 100_000_000UL
    f.driver.set_frame_time_ns(start)
    f.driver.push_pointer(x0, y0, Down, now_ns=start)
    f.driver.push_pointer(x1, y1, Move, now_ns=start + 5_000_000UL)
    for i in 1..<6 {
      f.driver.set_frame_time_ns(start + i.to_uint64() * 30_000_000UL)
      f.text_frames(shaper)
    }
    f.driver.push_pointer(x1, y1, Up)
    let count = region.selected_text().split("\n").count()
    assert_eq(count, 7, msg="\{rotate}")
    before - top()
  })
  assert_true(scrolled[0] > 20.0)
  for i, by in scrolled {
    assert_true((by - scrolled[0]).abs() < 0.1, msg="\{steep[i]}: \{by}")
  }
}

///|
test "Shift Down enters a card at its first line, however far it is turned" {
  for rotate in ([0.0, 90.0, 120.0, 170.0, 180.0, 200.0] : Array[Float]) {
    let card = turned_card(rotate, 0.0)
    let { f, region, shaper, .. } = card
    let count = (code : UInt32) => {
      f.press(code, mods=@engine.mod_shift) |> ignore
      f.text_frames(shaper)
      region.selected_text().split("\n").count()
    }
    let first = card.shown(0)
    f.drag(first.window_point(3.0, 6.0), first.window_point(12.0, 6.0))
    f.text_frames(shaper)
    let down = Array::makei(9, _ => count(@engine.vk_down))
    assert_eq(down, [2, 3, 4, 5, 6, 7, 8, 9, 10], msg="down \{rotate}")
    let up = Array::makei(9, _ => count(@engine.vk_up))
    assert_eq(up, [9, 8, 7, 6, 5, 4, 3, 2, 1], msg="up \{rotate}")
    // From the line after the card, and up into it. In the upright one the last line, which the card
    // cuts off, would be beside it.
    if rotate == 0.0 {
      continue
    }
    let last = card.shown(9)
    f.drag(last.window_point(27.0, 6.0), last.window_point(12.0, 6.0))
    f.text_frames(shaper)
    let up = Array::makei(9, _ => count(@engine.vk_up))
    assert_eq(up, [2, 3, 4, 5, 6, 7, 8, 9, 10], msg="up from below \{rotate}")
  }
}

///|
/// A list of 200 by 100 points, and in it a page of 200 by 400 turned by `rotate`.
fn turned_in_scroller(
  f : Fx,
  rotate : Float,
) -> (@widgets.ScrollArea, @signal.NodeHandle) {
  let place = f.ui.surface(f.scope, f.root, layout={
    ..zoom_box_layout(200.0, 100.0),
    direction: Column,
    margin_l: 100.0,
    margin_t: 100.0,
  })
  let area = f.ui.scroll_area(
    f.scope,
    place,
    20UL,
    height=100.0,
    auto_hide=false,
  )
  let page = f.ui.surface(area.viewport.scope(), area.viewport, layout={
    ..zoom_box_layout(200.0, 400.0),
    direction: Column,
  })
  f.driver
  .surface_ext()
  .bind_transform(page, () => { ..@engine.TransformStyle::default(), rotate, })
  (area, page)
}

///|
/// Whether the list shows all of the node, down and up.
fn all_in_view(
  f : Fx,
  area : @widgets.ScrollArea,
  id : @engine.StableId,
  msg : String,
) -> Unit raise {
  let v = f.scene().window_rect(area.viewport.id()).unwrap()
  let r = f.scene().accepted_node(id).unwrap().window_rect()
  assert_true(
    r.y >= v.y - 0.01 && r.y + r.h <= v.y + v.h + 0.01,
    msg="\{msg}: \{r.y} \{r.h} in \{v.y} \{v.h}",
  )
}

///|
test "Tab, into_view and a sorted row show what is on a turned page of a list" {
  for rotate in ([0.0, 30.0, 90.0, 180.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (area, page) = turned_in_scroller(f, rotate)
    let rows = []
    let button = (key : UInt64, top : Float) => {
      rows.push(
        f.ui.button(f.scope, page, key, () => "Row", () => (), layout=l => {
          ..l.with_w(Pt(60.0)).with_h(Pt(30.0)),
          margin_t: top,
          margin_l: 70.0,
          flex_shrink: 0.0,
        }),
      )
    }
    // At a quarter turn the page is 200 points high in the list, around its middle.
    button(30UL, 120.0)
    button(31UL, 30.0)
    button(32UL, 30.0)
    f.picture_frames()
    // The list itself comes before its rows.
    f.press(@engine.vk_tab) |> ignore
    f.picture_frames()
    for i in 0..<3 {
      f.press(@engine.vk_tab) |> ignore
      f.picture_frames()
      assert_eq(f.focused(), rows[i].id())
      all_in_view(f, area, rows[i].id(), "Tab \{rotate} row \{i}")
    }
    for i in [0, 2, 1] {
      area.scroll.into_view(rows[i])
      f.picture_frames()
      all_in_view(f, area, rows[i].id(), "into_view \{rotate} row \{i}")
    }
  }
}

///|
test "keys that sort rows of a turned page keep the row to go to in view" {
  for rotate in ([0.0, 180.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (area, page) = turned_in_scroller(f, rotate)
    let moves = []
    let group = @widgets.SortGroup::new(f.scope, (from, to) => {
      moves.push((from.index, to.index))
    })
    let slots = Array::makei(8, i => {
      let slot = f.ui.surface(
        f.scope,
        page,
        layout=zoom_box_layout(100.0, 40.0),
      )
      f.ui.sortable(
        slot,
        group,
        () => { list: 1UL, index: i, },
        () => i.to_string(),
        scroll=area.scroll,
      )
      slot
    })
    f.picture_frames()
    area.scroll.into_view(slots[1])
    f.picture_frames()
    assert_true(f.driver.focus_id(slots[1].id()))
    f.press(@engine.vk_space) |> ignore
    for i in 2..<7 {
      f.press(@engine.vk_down) |> ignore
      f.picture_frames()
      all_in_view(f, area, slots[i].id(), "\{rotate} row \{i}")
    }
    f.press(@engine.vk_space) |> ignore
    f.picture_frames()
    assert_eq(moves, [(1, 6)], msg="\{rotate}")
  }
}

///|
test "a looping canvas that a round corner cuts off asks for no frame, turned or not" {
  for rotate in ([0.0, 45.0, 90.0] : Array[Float]) {
    // The second one is behind the curve, and in front of the line that touches it at 45 degrees.
    for
      at in (
        [
          (4.0, 4.0, 15.0, false),
          (0.0, 44.0, 8.0, false),
          (90.0, 90.0, 15.0, true),
        ] : Array[(Float, Float, Double, Bool)]) {
      let f = turning_fx()
      let shaper = @engine.DeterministicMetricsShaper::new()
      let frame = f.ui.surface(
        f.scope,
        f.root,
        layout={
          ..zoom_box_layout(200.0, 200.0),
          margin_l: 100.0,
          margin_t: 50.0,
        },
        paint=_ => {
          ..@engine.PaintStyle::default(),
          radius: @nb.Corners::all(100.0),
        },
      )
      frame.bind_control_flags(() => @engine.ctrl_clip_rounded)
      let node = f.ui.surface(f.scope, frame, layout={
        ..zoom_box_layout(at.2, at.2),
        margin_l: at.0,
        margin_t: at.1,
      })
      let mut draws = 0
      f.driver.bind_canvas(
        node,
        size => {
          draws += 1
          size.buffer()
        },
        loop_ms=1000UL,
      )
      f.driver
      .surface_ext()
      .bind_transform(node, () => {
        ..@engine.TransformStyle::default(),
        rotate,
      })
      for i in 0..<20 {
        f.driver.set_frame_time_ns(i.to_uint64() * 50_000_000UL)
        f.text_frames(shaper)
      }
      let msg = "\{rotate} at \{at.0},\{at.1}: \{draws}"
      assert_eq(draws > 0, at.3, msg~)
      assert_eq(f.driver.picture_wait_ms(-1) >= 0, at.3, msg~)
    }
  }
}

///|
test "the first frame at another scale puts the input method where it draws the caret" {
  let f = turning_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let field = f.driver
    .mount_text_field(
      f.scope,
      f.root,
      11UL,
      @signal.TextBuffer::new(f.scope, initial="abcd"),
      layout={
        ..zoom_box_layout(141.0, 30.0),
        margin_l: 100.0,
        margin_t: 150.0,
      },
    )
    .unwrap()
  f.driver
  .surface_ext()
  .bind_transform(field, () => {
    ..@engine.TransformStyle::default(),
    rotate: 90.0,
  })
  f.text_frames(shaper)
  f.driver.focus_id(field.id()) |> ignore
  f.text_frames(shaper)
  let places = []
  for scale in ([1.0, 2.0, 2.0, 1.0, 1.0] : Array[Float]) {
    f.scene().mark_dirty(@engine.dirty_paint)
    f.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0, scale~)
    |> ignore
    let ime = f.driver.ime_caret_rect().unwrap().1
    let (group, caret) = f.scene().drawn_caret(field.id()).unwrap()
    let caret = group.map_rect(caret)
    assert_true(
      (ime.x - caret.x).abs() < 0.01 && (ime.y - caret.y).abs() < 0.01,
      msg="\{scale}: \{ime.x},\{ime.y} and \{caret.x},\{caret.y}",
    )
    places.push(ime)
  }
  assert_eq(places[1], places[2])
  assert_eq(places[3], places[4])
  assert_eq(places[0], places[4])
  assert_true(places[0] != places[1])
}
