///|
test "focus in a viewport that a clip hides brings the control into sight" {
  for scale in [0.5, 2.0] {
    let (f, _) = picture_fx()
    let inner = @widgets.ZoomPan::new(f.scope, fitted=false)
    let (outer, root) = zoom_view(f, 800.0, 200.0, build=(sc, page) => {
      let clip = f.ui.surface(sc, page, layout={
        ..zoom_box_layout(160.0, 100.0),
        margin_l: 510.0,
      })
      f.ui.zoom_pan(
        sc,
        clip,
        11UL,
        () => "inner",
        inner,
        (s, body) => {
          f.ui.button(s, body, 12UL, () => "Far", () => (), layout=l => {
            ..l,
            margin_l: 510.0,
          })
          |> ignore
        },
        size=() => (600.0, 120.0),
        layout=zoom_box_layout(160.0, 100.0),
      )
      |> ignore
    })
    f.picture_frames()
    outer.zoom_to(scale)
    outer.pan_by(5000.0, 5000.0) |> ignore
    inner.center()
    f.picture_frames()
    let far = f.scene().find_unique_by_key(12UL)
    assert_true(f.driver.focus_id(far))
    for _ in 0..<3 {
      f.picture_frames()
    }
    let view = f.scene().window_rect(root.id()).unwrap()
    let r = f.scene().window_rect(far).unwrap()
    let msg = "scale \{scale}: \{r.x} to \{r.x + r.w} in \{view.x} to \{view.x + view.w}"
    assert_true(r.x >= view.x - 0.01, msg~)
    assert_true(r.x + r.w <= view.x + view.w + 0.01, msg~)
  }
}

///|
test "a sorted row scrolls its list at the edge the frame shows" {
  for zoomed in [false, true] {
    let (f, _) = picture_fx()
    let group = @widgets.SortGroup::new(f.scope, (_, _) => ())
    let area = f.ui.scroll_area(
      f.scope,
      f.root,
      20UL,
      height=100.0,
      auto_hide=false,
    )
    p33_slots(f, area, 100UL, 10, group)
    f.picture_frames()
    let r = f.key_rect(100UL)
    f.driver.push_pointer(r.x + 20.0, r.y + 10.0, Down)
    if zoomed {
      // Written, but no frame shows it yet.
      f.scene().set_node_zoom(area.root.id(), 2.0, 0.0, 0.0) |> ignore
    }
    f.driver.push_pointer(r.x + 20.0, r.y + 95.0, Move)
    assert_eq(
      f.scene().scroll_offset(area.viewport.id()).unwrap().1,
      9.0,
      msg="zoomed \{zoomed}",
    )
    f.driver.push_pointer(r.x + 20.0, r.y + 95.0, Cancel)
  }
}

///|
test "Ctrl and the wheel over a list in a disabled viewport scroll nothing" {
  let (f, _) = picture_fx()
  let view = @widgets.ZoomPan::new(f.scope, fitted=false)
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Plan",
    view,
    (sc, body) => {
      let list = f.ui.surface(sc, body, key=11UL, layout={
        ..zoom_box_layout(80.0, 80.0),
        direction: Column,
      })
      f.ui.surface(sc, list, layout=zoom_box_layout(80.0, 400.0)) |> ignore
    },
    size=() => (200.0, 100.0),
    layout=zoom_box_layout(200.0, 100.0),
    enabled=() => false,
  )
  |> ignore
  f.picture_frames()
  let id = f.scene().find_unique_by_key(11UL)
  let scrolled = () => f.scene().scroll_offset(id).unwrap().1
  f.driver.push_scroll(
    25.0,
    25.0,
    0.0,
    15.0,
    phase=Began,
    mods=@engine.mod_ctrl,
  )
  |> ignore
  f.driver.push_scroll(140.0, 25.0, 0.0, 15.0, phase=Changed) |> ignore
  assert_eq(scrolled(), 0.0)
  f.driver.push_scroll(25.0, 25.0, 0.0, 15.0, phase=Began) |> ignore
  assert_eq(scrolled(), 15.0)
}
