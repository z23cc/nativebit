///|
/// An upright zoomed page with a selectable, and in it a line, a turned card of eight lines that shows
/// the first five, and a last line. With `around` the page itself is turned too.
priv struct TurnedCard {
  f : Fx
  region : @signal.TextRegion
  lines : Array[@signal.NodeHandle]
  shaper : @engine.DeterministicMetricsShaper
}

///|
let card_poses : Array[(Float, Float)] = [
  (0.0, 0.0),
  (30.0, 0.0),
  (-50.0, 0.0),
  (75.0, 0.0),
  (30.0, 40.0),
]

///|
fn turned_card(rotate : Float, around : Float) -> TurnedCard raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let f = turning_fx()
  let (page, _) = turned_box(f, around)
  let regions = []
  let lines = []
  let box = (h : Double, top : Double) => {
    ..zoom_box_layout(100.0, h),
    direction: Column,
    margin_l: 50.0,
    margin_t: Float::from_double(top),
  }
  f.ui.zoom_pan(
    f.scope,
    page,
    10UL,
    () => "Page",
    @widgets.ZoomPan::new(f.scope, fitted=false),
    (sc, body) => {
      let area = f.ui.selectable(sc, body, 13UL, layout={
        ..zoom_box_layout(200.0, 200.0),
        direction: Column,
      })
      regions.push(area.region)
      let line = (parent, name : String) => {
        let row = f.ui.surface(sc, parent, layout=zoom_box_layout(100.0, 18.0))
        lines.push(f.selection_line(row, name.repeat(12)))
      }
      line(f.ui.surface(sc, area.node, layout=box(18.0, 0.0)), "A")
      let card = f.ui.surface(sc, area.node, layout=box(90.0, 32.0))
      f.driver
      .surface_ext()
      .bind_transform(card, () => {
        ..@engine.TransformStyle::default(),
        rotate,
      })
      for i in 0..<8 {
        line(card, "\{i}")
      }
      line(f.ui.surface(sc, area.node, layout=box(18.0, 40.0)), "Z")
    },
    size=() => (200.0, 200.0),
    layout=zoom_box_layout(200.0, 200.0),
  )
  |> ignore
  f.text_frames(shaper)
  { f, region: regions[0], lines, shaper, }
}

///|
test "each line of a turned card in an upright selectable takes the press on it" {
  for pose in card_poses {
    let (rotate, around) = pose
    let { f, region, lines, shaper, } = turned_card(rotate, around)
    let mut now_ns = 0UL
    let select = (shown : @engine.ShownNode, x : Float) => {
      let (x0, y0) = shown.window_point(x, 6.0)
      let (x1, y1) = shown.window_point(x + 12.0, 6.0)
      now_ns += 1_000_000_000UL
      region.clear()
      f.driver.push_pointer(x0, y0, Down, now_ns~)
      f.driver.push_pointer(x1, y1, Move, now_ns~)
      f.driver.push_pointer(x1, y1, Up, now_ns~)
      f.text_frames(shaper)
      region.selected_text()
    }
    for i in 0..<8 {
      let shown = f.scene().accepted_node(lines[i + 1].id()).unwrap()
      for x in ([4.0, 28.0, 52.0] : Array[Float]) {
        let got = select(shown, x)
        let at = "\{rotate} \{around} line \{i} at \{x}: \{got}"
        if i < 5 {
          assert_eq(got, "\{i}\{i}", msg=at)
        } else {
          // The card cuts it off, so a press there neither begins nor ends in it.
          assert_false(got.has_prefix("\{i}"), msg=at)
          assert_false(got.has_suffix("\{i}"), msg=at)
        }
      }
    }
  }
}

///|
test "Shift Down and Up go through a turned card and out of it line by line" {
  for pose in card_poses {
    let (rotate, around) = pose
    let { f, region, lines, shaper, } = turned_card(rotate, around)
    let shown = f.scene().accepted_node(lines[0].id()).unwrap()
    f.drag(shown.window_point(3.0, 6.0), shown.window_point(12.0, 6.0))
    f.text_frames(shaper)
    // From the first line down to line `i`, of which it may have nothing yet.
    let check = (i : Int32) => {
      let got = region.selected_text()
      assert_eq(
        got.split("\n").count(),
        i + 1,
        msg="\{rotate} \{around} line \{i}: \{got}",
      )
    }
    for i in 1..<10 {
      f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
      f.text_frames(shaper)
      check(i)
    }
    for i = 8; i > 0; i = i - 1 {
      f.press(@engine.vk_up, mods=@engine.mod_shift) |> ignore
      f.text_frames(shaper)
      check(i)
    }
  }
}

///|
test "Shift Down goes on through a card that is almost upside down" {
  let { f, region, lines, shaper, } = turned_card(170.0, 0.0)
  let shown = f.scene().accepted_node(lines[1].id()).unwrap()
  f.drag(shown.window_point(3.0, 6.0), shown.window_point(12.0, 6.0))
  f.text_frames(shaper)
  for i in 1..<8 {
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    f.text_frames(shaper)
    let got = region.selected_text()
    assert_true(got.contains("\{i}") && !got.contains("\{i + 1}"), msg=got)
  }
}

///|
test "Tab and typing bring what is in a turned card into view of an upright zoom, once" {
  for rotate in ([0.0, 30.0, -50.0, 90.0] : Array[Float]) {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let f = turning_fx()
    let view = @widgets.ZoomPan::new(f.scope, fitted=false)
    let text = @signal.TextBuffer::new(f.scope, initial="")
    let root = f.ui.zoom_pan(
      f.scope,
      f.root,
      10UL,
      () => "Plan",
      view,
      (sc, page) => {
        let card = f.ui.surface(sc, page, layout={
          ..zoom_box_layout(300.0, 120.0),
          direction: Column,
          margin_l: 600.0,
          margin_t: 400.0,
        })
        f.driver
        .surface_ext()
        .bind_transform(card, () => {
          ..@engine.TransformStyle::default(),
          rotate,
        })
        f.ui.button(sc, card, 11UL, () => "Far", () => (), layout=l => {
          l.with_w(Pt(60.0))
        })
        |> ignore
        f.driver.mount_text_field(
          sc,
          card,
          12UL,
          text,
          layout=zoom_box_layout(280.0, 28.0),
        )
        |> ignore
      },
      size=() => (1000.0, 800.0),
      layout=zoom_box_layout(200.0, 100.0),
    )
    f.text_frames(shaper)
    view.pan_by(5000.0, 5000.0) |> ignore
    f.text_frames(shaper)
    let inside = (r : @nb.Rect) => {
      let v = f.scene().window_rect(root.id()).unwrap()
      assert_true(
        r.x >= v.x - 0.01 &&
        r.y >= v.y - 0.01 &&
        r.x + r.w <= v.x + v.w + 0.01 &&
        r.y + r.h <= v.y + v.h + 0.01,
        msg="\{rotate}: \{r.x} \{r.y} \{r.w} \{r.h}",
      )
    }
    assert_true(f.driver.focus_id(root.id()))
    f.press(@engine.vk_tab) |> ignore
    f.text_frames(shaper)
    let far = f.scene().find_unique_by_key(11UL)
    assert_eq(f.focused(), far)
    inside(f.scene().window_rect(far).unwrap())
    f.press(@engine.vk_tab) |> ignore
    for _ in 0..<30 {
      f.driver.push_key(@signal.KeyInput::text("m")) |> ignore
      f.text_frames(shaper)
      inside(f.driver.ime_caret_rect().unwrap().1)
    }
    assert_eq(text.text().length(), 30)
    // Going back and forth in view moves nothing.
    let pan = view.offset()
    f.press(@engine.vk_left) |> ignore
    f.text_frames(shaper)
    f.press(@engine.vk_right) |> ignore
    f.text_frames(shaper)
    assert_true(zoom_near(view.offset(), pan))
  }
}
