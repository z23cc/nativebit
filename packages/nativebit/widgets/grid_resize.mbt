///|
/// Stable key of the trailing handle on a resizable fixed column.
pub fn data_grid_resize_key(grid_key : UInt64, column_id : UInt64) -> UInt64 {
  data_grid_mix(data_grid_mix(grid_key, 0x4447524553495A45UL), column_id)
}

///|
priv struct GridResize {
  sizes : @signal.Signal[Map[UInt64, Float]]
  preview : @signal.Signal[(UInt64, Float)?]
  min_limit : (UInt64) -> Float
  limit : (UInt64) -> Float
  fit : Ref[(DataGridColumn) -> Float?]
}

///|
fn GridResize::bounded(self : GridResize, id : UInt64, width : Float) -> Float {
  let rlo = (self.min_limit)(id)
  let lo = if rlo.is_finite() { rlo.clamp(min=16.0, max=4096.0) } else { 48.0 }
  let rhi = (self.limit)(id)
  let hi = if rhi.is_finite() { rhi.max(lo) } else { 4096.0F.max(lo) }
  (if width.is_finite() { width } else { lo }).clamp(min=lo, max=hi)
}

///|
/// Only the layout sees drag previews. Commit a copy on release so cancellation
/// or unmount leaves the caller's map, including any concurrent edits, intact.
fn Ui::grid_resize_handle(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  col : DataGridColumn,
  resize : GridResize,
  width : () -> Float,
  enabled : () -> Bool,
) -> Unit {
  let handle = self.add_box(sc, parent, data_grid_resize_key(key, col.id))
  let origin : Ref[Float?] = Ref(None)
  let mut last_click : (@signal.DragPress, Float, Float)? = None
  let commit = (w : Float?) => {
    let sizes = resize.sizes.peek().copy()
    match w {
      Some(x) => sizes[col.id] = resize.bounded(col.id, x)
      None => sizes.remove(col.id)
    }
    resize.sizes.set(sizes)
  }
  let auto_fit = () => if (resize.fit.val)(col) is Some(w) { commit(Some(w)) }
  handle.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(10.0)).with_h(Pct(100.0)),
    direction: Row,
    flex_shrink: 0.0,
    justify_content: Center,
  })
  let bar = self.add_box(sc, handle, 0UL)
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(2.0)),
    flex_shrink: 0.0,
  })
  bar.bind_paint(() => {
    let p = self.palette.get()
    let active = resize.preview.get() is Some((id, _)) && id == col.id
    Some({
      ..@engine.PaintStyle::default(),
      bg: if active {
        p.accent
      } else {
        p.border
      },
    })
  })
  handle.bind_control_flags(() => control_flags(enabled(), 0U))
  handle.bind_style_deltas(() => {
    self.palette.get().control_style(Ghost, disabled=!enabled()).deltas(0.0)
  })
  self.driver.set_ax_hidden(bar, true) |> ignore
  self.driver.set_ax_role(handle, Some(Group)) |> ignore
  self.bind_ax_label(sc, handle, () => {
    let n = (width() + 0.5).to_int()
    self.word(
      ResizeColumn(col.title, n),
      "Resize " + col.title + ", " + n.to_string() + " pt",
    )
  })
  self.driver.on_keys(
    handle,
    () => {
      if !enabled() || origin.val is Some(_) {
        return []
      }
      let ka = @engine.chord_key(0U, self.inline_arrow(sc, false, false))
      let kb = @engine.chord_key(0U, self.inline_arrow(sc, true, false))
      [
        (ka, () => commit(Some(width() - 8.0))),
        (kb, () => commit(Some(width() + 8.0))),
        (@engine.chord_key(0U, @engine.vk_home), () => commit(None)),
        (return_chord(), auto_fit),
      ]
    },
    repeat=ch => ch != return_chord(),
  )
  |> ignore
  self.driver.bind_cursor(handle, _ => Some(ResizeColumn)) |> ignore
  self.driver.on_drag(handle, touch_x=true, e => {
    if e.phase is Down {
      if enabled() {
        origin.val = Some(width())
      }
      return
    }
    guard origin.val is Some(start) else {
      last_click = None
      return
    }
    let dx = self.inline_delta(sc, e.x - e.start_x)
    if e.phase is Move {
      if dx.abs() > 2.0 {
        last_click = None
      }
      return resize.preview.set(Some((col.id, start + dx)))
    }
    origin.val = None
    resize.preview.set(None)
    guard e.phase is Up && enabled() else {
      last_click = None
      return
    }
    if (e.x - e.start_x).abs() > 2.0 || (e.y - e.start_y).abs() > 2.0 {
      last_click = None
      if dx != 0.0 {
        commit(Some(start + dx))
      }
      return
    }
    if last_click is Some((p, lx, ly)) &&
      e.press.number == p.number + 1U &&
      p.time_ns > 0UL &&
      e.press.time_ns >= p.time_ns &&
      e.press.time_ns - p.time_ns <= 500_000_000UL &&
      (e.window_x - lx).abs() <= 4.0 &&
      (e.window_y - ly).abs() <= 4.0 {
      last_click = None
      auto_fit()
    } else {
      last_click = Some((e.press, e.window_x, e.window_y))
    }
  })
  |> ignore
  sc.on_cleanup(() => if origin.val is Some(_) { resize.preview.set(None) })
}
