///|
extern "C" fn nb_views_begin(
  window : Int64,
  frame : UInt32,
  metrics : UInt32,
  scale : Float,
) = "nb_views_begin"

///|
#borrow(values)
extern "C" fn nb_views_place(
  window : Int64,
  instance : UInt64,
  packed : UInt64,
  command : UInt32,
  inert : Int32,
  values : FixedArray[Float],
  len : Int32,
) -> Int32 = "nb_views_place"

///|
fn view_region(
  out : Array[Float],
  rect : @nb.Rect,
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)],
) -> Unit {
  out.append([rect.x, rect.y, rect.w, rect.h, Float::from_int(rounds.length())])
  for shape in rounds {
    let (r, c) = shape
    out.append([r.x, r.y, r.w, r.h, c.tl, c.tr, c.br, c.bl])
  }
}

///|
pub fn stage_views(handle : Int64, views : @signal.HostViews) -> Bool {
  guard views.staged() is Some(frame) else {
    nb_views_begin(handle, 0U, 0U, 0)
    return true
  }
  nb_views_begin(handle, frame.frame_id, frame.metrics_gen, frame.scale)
  for row in frame.placements {
    let b = row.box
    let r = b.bounds
    let c = b.scissor
    let values = [r.x, r.y, r.w, r.h, c.x, c.y, c.w, c.h, b.opacity, b.zoom]
    view_region(values, c, b.rounds)
    for cut in b.subtract {
      view_region(values, cut.scissor, cut.rounds)
    }
    let buf = FixedArray::makei(values.length(), i => values[i])
    let stop = nb_views_place(
      handle,
      row.id.instance,
      row.id.ax_id(),
      b.command.reinterpret_as_uint(),
      if b.inert {
        1
      } else {
        0
      },
      buf,
      buf.length(),
    )
    guard stop != 0 else { return false }
    // Win32 returns 3 for retired or hidden views.
    if stop != 3 {
      views.tab_stop(row.id, stop == 2)
    }
  }
  true
}
