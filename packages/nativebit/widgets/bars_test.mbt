///|
test "bar balancing reserves room for the larger side at either end" {
  assert_true(@widgets.bar_side_width(240.0, 90.0, 60.0, 20.0) is Some(90.0))
  assert_true(@widgets.bar_side_width(239.0, 20.0, 60.0, 90.0) is None)
  assert_true(@widgets.bar_side_width(40.0, 0.0, 60.0, 0.0) is None)
  assert_true(@widgets.bar_side_width(60.0, 0.0, 60.0, 0.0) is Some(0.0))
}

///|
test "title and status bars centre the middle until the sides need the room" {
  for title in [true, false] {
    let f = layered_fx(w=900.0)
    let (host, width) = f.resize_host(false)
    let part = (slot : @signal.NodeHandle, key : UInt64, w : Float) => {
      let _ = f.ui.surface(f.scope, slot, key~, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(10.0)),
        flex_shrink: 0.0,
      })
    }
    let build = (slots : @widgets.BarSlots) => {
      part(slots.start, 11UL, 140.0)
      part(slots.center, 12UL, 60.0)
      part(slots.end, 13UL, 30.0)
    }
    let _ = if title {
      f.ui.title_bar(f.scope, host, 10UL, build)
    } else {
      f.ui.status_bar(f.scope, host, 10UL, build)
    }
    for w in ([800.0, 280.0, 500.0] : Array[Float]) {
      width.set(w)
      f.settle_layout()
      let bar = f.key_rect(10UL)
      let start = f.key_rect(11UL)
      let mid = f.key_rect(12UL)
      let end = f.key_rect(13UL)
      assert_eq(bar.w, w)
      assert_true(start.x + start.w <= mid.x && mid.x + mid.w <= end.x)
      let expected = if w == 280.0 {
        (start.x + start.w + end.x) / 2.0
      } else {
        bar.x + w / 2.0
      }
      assert_eq(mid.x + mid.w / 2.0, expected)
    }
  }
}
