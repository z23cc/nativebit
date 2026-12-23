///|
fn zoom_box_layout(w : Double, h : Double) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(Float::from_double(w)))
    .with_h(Pt(Float::from_double(h))),
    overflow: Clip,
    flex_shrink: 0.0,
  }
}

///|
/// Check one axis in window points and the visible interval in content points.
fn check_zoom_axis(
  view : Double,
  content : Double,
  scale : Double,
  offset : Double,
  wanted : Double,
  start : Float,
  length : Float,
  step : String,
) -> Unit raise {
  let step = "\{step}, axis \{view}, offset \{offset}, expected \{wanted} before clamping, scale \{scale}"
  let end = offset + content * scale
  let eps = 0.00001
  if content * scale <= view {
    assert_true((offset - (view - end)).abs() < eps, msg=step)
  } else {
    assert_true(offset <= eps && end >= view - eps, msg=step)
    // Only the edge in the direction of travel can stop the motion.
    if wanted > offset + eps {
      assert_true(offset.abs() < eps, msg=step)
    } else if wanted < offset - eps {
      assert_true((end - view).abs() < eps, msg=step)
    }
  }
  assert_true(
    (start.to_double() * scale + offset - offset.max(0.0)).abs() < 0.01,
    msg=step,
  )
  assert_true(
    (length.to_double() - content.min(view / scale)).abs() < 0.001,
    msg=step,
  )
}

///|
test "random zoom, pan, centre, fit and resize preserve anchors, bounds and visible intervals" {
  // Fixed seed for a reproducible sequence.
  let mut seed = 371
  let draw = (limit : Int32) => {
    seed = seed * 48271 % 44449
    seed % limit
  }
  let failures : Array[String] = []
  for trial in 0..<32 {
    let (f, _) = picture_fx()
    let w = (1 + draw(2400)).to_double()
    let h = (1 + draw(1800)).to_double()
    let mut vw = 200.0
    let mut vh = 100.0
    let view = @widgets.ZoomPan::new(f.scope, min=0.25, max=5.0)
    let root = f.ui.zoom_pan(
      f.scope,
      f.root,
      10UL,
      () => "Map",
      view,
      (_, _) => (),
      size=() => (Float::from_double(w), Float::from_double(h)),
      layout=zoom_box_layout(vw, vh),
    )
    f.picture_frames()
    // The engine draws nothing smaller than 0.001.
    let fit = () => (vw / w).min(vh / h).min(1.0).max(0.001)
    for i in 0..<64 {
      let (x, y) = view.offset()
      let scale = view.scale()
      let op = draw(6)
      let step = "trial \{trial}, step \{i}, op \{op}, content \{w} x \{h}, viewport \{vw} x \{vh}"
      let (k, left, top) = match op {
        0 | 1 => {
          let cx = vw * draw(101).to_double() / 100.0
          let cy = vh * draw(101).to_double() / 100.0
          let amount = draw(800).to_double() / 100.0
          let target = if op == 0 {
            view.zoom_to(amount, center=(cx, cy))
            amount
          } else {
            view.zoom_by(amount, center=(cx, cy))
            scale * amount
          }
          let k = target.clamp(min=fit().min(0.25), max=5.0)
          (k, cx - (cx - x) / scale * k, cy - (cy - y) / scale * k)
        }
        2 => {
          let dx = (draw(2001) - 1000).to_double()
          let dy = (draw(2001) - 1000).to_double()
          view.pan_by(dx, dy) |> ignore
          (scale, x + dx, y + dy)
        }
        3 => {
          view.fit()
          (fit(), (vw - w * fit()) / 2.0, (vh - h * fit()) / 2.0)
        }
        4 => {
          view.center()
          (scale, (vw - w * scale) / 2.0, (vh - h * scale) / 2.0)
        }
        _ => {
          let was_fit = view.is_fitted()
          let mx = (vw / 2.0 - x) / scale
          let my = (vh / 2.0 - y) / scale
          vw = (1 + draw(460)).to_double()
          vh = (1 + draw(500)).to_double()
          root.write_layout(zoom_box_layout(vw, vh)) |> ignore
          f.picture_frames()
          let k = if was_fit { fit() } else { scale.max(fit().min(0.25)) }
          (k, vw / 2.0 - mx * k, vh / 2.0 - my * k)
        }
      }
      try {
        assert_true(
          (view.scale() - k).abs() < 0.00001,
          msg="\{step}, scale \{view.scale()}, expected \{k}",
        )
        assert_true(k >= fit().min(0.25) && k <= 5.0, msg=step)
        let r = view.visible_rect()
        check_zoom_axis(vw, w, k, view.offset().0, left, r.x, r.w, step)
        check_zoom_axis(vh, h, k, view.offset().1, top, r.y, r.h, step)
      } catch {
        error => failures.push(error.to_string())
      }
    }
  }
  if failures.length() > 0 {
    fail(
      "\{failures.length()} of 2048 steps failed. First failure: \{failures[0]}",
    )
  }
}

///|
test "zero content has no visible area and invalid zoom factors leave it alone" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 0.0, 0.0)
  f.picture_frames()
  let nan = 0.0 / 0.0
  view.zoom_by(nan)
  view.zoom_to(nan)
  assert_true(view.is_fitted())
  assert_eq(view.scale(), 1.0)
  assert_eq(view.offset(), (100.0, 50.0))
  root.write_layout(zoom_box_layout(0.0, 0.0)) |> ignore
  f.picture_frames()
  assert_eq(view.visible_rect(), @nb.Rect::new(0.0, 0.0, 0.0, 0.0))
  assert_eq(view.offset(), (0.0, 0.0))
}

///|
test "reversed zoom bounds still allow fit and clamp to the minimum" {
  let (f, _) = picture_fx()
  let view = @widgets.ZoomPan::new(f.scope, min=2.0, max=0.5)
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Map",
    view,
    (_, _) => (),
    size=() => (400.0, 200.0),
    layout=zoom_box_layout(200.0, 100.0),
  )
  |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
  view.zoom_to(50.0)
  assert_eq(view.scale(), 2.0)
  view.zoom_to(0.0)
  assert_eq(view.scale(), 0.5)
}

///|
test "a measured page refits when it grows and keeps the zoomed middle when it grows again" {
  let (f, _) = picture_fx()
  let view = @widgets.ZoomPan::new(f.scope)
  let height = f.scope.signal(200.0)
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Page",
    view,
    (sc, page) => {
      let body = f.ui.surface(sc, page)
      body.bind_layout(() => zoom_box_layout(120.0, height.get()))
    },
    layout=zoom_box_layout(200.0, 100.0),
  )
  |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
  assert_eq(view.visible_rect(), @nb.Rect::new(0.0, 0.0, 120.0, 200.0))
  height.set(400.0)
  f.picture_frames()
  assert_eq(view.scale(), 0.25)
  view.actual_size()
  assert_true(view.pan_by(0.0, -40.0))
  let before = view.visible_rect()
  height.set(600.0)
  f.picture_frames()
  assert_eq(view.scale(), 1.0)
  assert_eq(view.visible_rect(), before)
  view.fit()
  assert_true((view.scale() * 6.0 - 1.0).abs() < 0.0001)
}

///|
test "when a resize raises the fit floor a manual zoom stays within bounds" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 4000.0, 400.0)
  f.picture_frames()
  view.zoom_to(0.06)
  assert_eq(view.scale(), 0.06)
  root.write_layout(zoom_box_layout(400.0, 100.0)) |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 0.1)
}

///|
test "shrinking after a resize forced against the edge keeps the current middle" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 400.0, 200.0, fitted=false)
  f.picture_frames()
  view.pan_by(1000.0, 0.0) |> ignore
  root.write_layout(zoom_box_layout(300.0, 100.0)) |> ignore
  f.picture_frames()
  assert_eq(view.visible_rect().x, 0.0)
  root.write_layout(zoom_box_layout(200.0, 100.0)) |> ignore
  f.picture_frames()
  // The middle of the previous 300 pt view was 150.
  assert_eq(view.visible_rect().x, 50.0)
}
