///|
/// Stable key of the trailing handle on a resizable fixed column.
pub fn data_grid_resize_key(grid_key : UInt64, column_id : UInt64) -> UInt64 {
  data_grid_mix(data_grid_mix(grid_key, 0x4447524553495A45UL), column_id)
}

///|
priv struct GridResize {
  sizes : @signal.Signal[Map[UInt64, Float]]
  preview : @signal.Signal[(UInt64, Float)?]
  limit : (UInt64) -> Float
}

///|
fn GridResize::bounded(self : GridResize, id : UInt64, width : Float) -> Float {
  let hi = (self.limit)(id)
  let hi = if hi.is_finite() { hi.max(48.0) } else { 4096.0 }
  width.clamp(min=48.0, max=hi)
}

///|
fn GridResize::resolve(
  self : GridResize,
  col : DataGridColumn,
) -> DataGridColumn {
  if self.preview.get() is Some((id, w)) && id == col.id {
    return { ..col, width_pt: self.bounded(id, w), }
  }
  if self.sizes.get().get(col.id) is Some(w) && w.is_finite() && w > 0.0 {
    return { ..col, width_pt: self.bounded(col.id, w), }
  }
  col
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
  let commit = (w : Float?) => {
    let sizes = resize.sizes.peek().copy()
    match w {
      Some(x) => sizes[col.id] = resize.bounded(col.id, x)
      None => sizes.remove(col.id)
    }
    resize.sizes.set(sizes)
  }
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
      [
        (
          @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
          () => commit(Some(width() - 8.0)),
        ),
        (
          @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
          () => commit(Some(width() + 8.0)),
        ),
        (@engine.chord_key(0U, @engine.vk_home), () => commit(None)),
      ]
    },
    repeat=_ => true,
  )
  |> ignore
  self.driver.bind_cursor(handle, _ => Some(ResizeColumn)) |> ignore
  self.driver.on_drag(handle, touch_x=true, event => {
    match event.phase {
      Down => if enabled() { origin.val = Some(width()) }
      Move | Up | Cancel => {
        guard origin.val is Some(start) else { return }
        let dx = self.inline_delta(sc, event.x - event.start_x)
        if event.phase is Move {
          resize.preview.set(Some((col.id, start + dx)))
        } else {
          origin.val = None
          resize.preview.set(None)
          if event.phase is Up && enabled() && dx != 0.0 {
            commit(Some(start + dx))
          }
        }
      }
    }
  })
  |> ignore
  sc.on_cleanup(() => if origin.val is Some(_) { resize.preview.set(None) })
}
