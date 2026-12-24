///|
/// Where nothing is turned the numbers here are those of the engine before it had turns.
test "typing in a stretched field pans no further than its unstretched glyphs reach" {
  for scale in ([1.0, 1.3, 1.5, 2.0, 2.5, 3.0] : Array[Float]) {
    let f = turning_fx()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let view = @widgets.ZoomPan::new(f.scope, fitted=false)
    let text = @signal.TextBuffer::new(f.scope, initial="")
    let fields = []
    f.ui.zoom_pan(
      f.scope,
      f.root,
      10UL,
      () => "Page",
      view,
      (scope, body) => {
        let page = f.ui.surface(
          scope,
          body,
          layout=zoom_box_layout(580.0, 150.0),
        )
        let field = f.driver
          .mount_text_field(
            scope,
            page,
            11UL,
            text,
            layout=zoom_box_layout(154.0, 32.0),
          )
          .unwrap()
        f.driver
        .surface_ext()
        .bind_transform(field, () => {
          ..@engine.TransformStyle::default(),
          scale_x: scale,
          pivot_x: 0.0,
        })
        fields.push(field.id())
      },
      size=() => (580.0, 150.0),
      layout={
        ..zoom_box_layout(160.0, 100.0),
        margin_l: 50.0,
        margin_t: 50.0,
      },
    )
    |> ignore
    let settle = () => {
      for _ in 0..<5 {
        f.text_frames(shaper)
      }
    }
    settle()
    f.driver.focus_id(fields[0]) |> ignore
    settle()
    f.driver.push_key(@signal.KeyInput::text("abcdefghijklmnop")) |> ignore
    settle()
    let msg = "stretched \{scale} times"
    assert_eq(view.offset(), (0.0, 0.0), msg~)
    assert_eq(f.scene().window_rect(fields[0]).unwrap().x, 50.0, msg~)
    assert_eq(f.driver.ime_caret_rect().unwrap().1.x, 184.40001, msg~)
  }
}

///|
test "Shift Down goes to a text that a transform moved below the line" {
  let f = turning_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let area = f.ui.selectable(f.scope, f.root, 10UL, layout={
    ..zoom_box_layout(240.0, 100.0),
    direction: Row,
  })
  let line = text => {
    let box = f.ui.surface(
      f.scope,
      area.node,
      layout=zoom_box_layout(90.0, 18.0),
    )
    (box, f.selection_line(box, text))
  }
  let (_, first) = line("first line")
  let (moved, _) = line("second line")
  f.driver
  .surface_ext()
  .bind_transform(moved, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: -90.0,
    translate_y_pt: 28.0,
  })
  f.text_frames(shaper)
  let at = f.scene().window_rect(first.id()).unwrap()
  f.drag((at.x + 3.0, at.y + 6.0), (at.x + 15.0, at.y + 6.0))
  f.text_frames(shaper)
  f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
  f.text_frames(shaper)
  assert_eq(area.region.selected_text(), "first line\nse")
}
