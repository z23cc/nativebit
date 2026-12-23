///|
/// The three places of a bar. Each is a row; fill it with `Ui::text`, `Ui::button` and the like.
pub struct BarSlots {
  bar : @signal.NodeHandle
  start : @signal.NodeHandle
  center : @signal.NodeHandle
  end : @signal.NodeHandle
}

///|
/// The width both sides of a bar take so that its centre is the bar's own centre, or `None` when
/// there is no room for that and the centre has to give way.
pub fn bar_side_width(
  available : Float,
  start : Float,
  center : Float,
  end : Float,
) -> Float? {
  let side = (available - center) * 0.5
  if side >= start.max(end) {
    Some(side)
  } else {
    None
  }
}

///|
fn Ui::bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  height : (Metrics) -> Float,
  paint : (Palette) -> @nb.Color,
  gap : (Metrics) -> Float,
  build : (BarSlots) -> Unit,
) -> @signal.NodeHandle {
  let bar = self.add_box(sc, parent, key)
  bar.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(height(m))),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      pad_l: m.space(Sm),
      pad_r: m.space(Sm),
      overflow: Clip,
    }
  })
  bar.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: paint(self.palette.get()), })
  })
  let row = (salt : UInt64) => {
    let node = self.new_box(sc, part_key(key, salt))
    node.bind_layout(() => {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: gap(self.metrics.get()),
    })
    node
  }
  let start = row(0x53544152UL)
  let center = row(0x43454E54UL)
  let end = row(0x454E4420UL)
  let outer = self.driver.watch_layout(bar)
  let start_w = self.driver.watch_layout(start)
  let center_w = self.driver.watch_layout(center)
  let end_w = self.driver.watch_layout(end)
  let side = sc.memo(() => {
    bar_side_width(
      outer().w - self.metrics.get().space(Sm) * 2.0,
      start_w().w,
      center_w().w,
      end_w().w,
    )
  })
  // The slots measure their own content; only the boxes around them take the room.
  let place = (
    slot : @signal.NodeHandle,
    justify : @engine.JustifyContent,
    middle : Bool,
  ) => {
    let host = self.add_box(sc, bar, part_key(slot.key(), 0x484F5354UL))
    host.bind_layout(() => {
      let base = {
        ..@engine.LayoutStyle::default(),
        direction: Row,
        align_items: Center,
        justify_content: justify,
        overflow: Clip,
      }
      match (side.get(), middle) {
        (Some(_), true) => { ..base, flex_shrink: 0.0, }
        (Some(w), false) => { ..base.with_w(Pt(w)), flex_shrink: 1.0, }
        // It asks for what is in it, so that a bar as wide as its content has room for that.
        (None, true) => { ..base, flex_grow: 1.0, flex_shrink: 1.0, }
        (None, false) => { ..base, flex_shrink: 0.0, }
      }
    })
    host.append(slot) |> ignore
  }
  place(start, Start, false)
  place(center, Center, true)
  place(end, End, false)
  build({ bar, start, center, end, })
  bar
}

///|
/// A thin bar along the bottom of a window: what the document is at, counts, small actions.
/// `build` fills its start, centre and end. The centre is the middle of the bar while the sides
/// leave room for that, otherwise the middle of what they leave. Its height follows the label
/// size. AX reads a group named `label`.
pub fn Ui::status_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  build : (BarSlots) -> Unit,
  label~ : String = "Status bar",
) -> @signal.NodeHandle {
  let outer = self.add_box(sc, parent, part_key(key, 0x53424F55UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  self.divider(sc, outer) |> ignore
  let bar = self.bar(
    sc,
    outer,
    key,
    m => m.label_size_pt + m.space(Md) + 2.0,
    p => p.bg_elevated,
    m => m.space(Md),
    build,
  )
  self.driver.set_ax_role(bar, Some(Group)) |> ignore
  self.driver.set_ax_label(bar, label) |> ignore
  bar
}

///|
/// A bar along the top of a window for an app that draws its own title bar: navigation at the
/// start, the title in the centre, actions at the end, laid out as in `Ui::status_bar`.
///
/// It is a layout container only. Dragging the window by it, a double click that zooms, and room
/// for or drawing of the window buttons need the host: until hosts take a drag region and report
/// where their buttons are, leave `inset_start` or `inset_end` free for them and keep the system
/// title bar where the window must be movable.
pub fn Ui::title_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  build : (BarSlots) -> Unit,
  label~ : String = "Title bar",
  inset_start~ : Float = 0.0,
  inset_end~ : Float = 0.0,
) -> @signal.NodeHandle {
  let outer = self.add_box(sc, parent, part_key(key, 0x54424F55UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  let bar = self.bar(
    sc,
    outer,
    key,
    m => m.control_h() + m.space(Sm),
    p => p.bg_elevated,
    m => m.space(Xs),
    slots => {
      let inset = (node : @signal.NodeHandle, width : Float) => {
        if width > 0.0 {
          self.add_box(sc, node, part_key(node.key(), 0x494E5345UL), layout={
            ..@engine.LayoutStyle::default().with_w(Pt(width)),
            flex_shrink: 0.0,
          })
          |> ignore
        }
      }
      inset(slots.start, inset_start)
      build(slots)
      inset(slots.end, inset_end)
    },
  )
  self.divider(sc, outer) |> ignore
  self.driver.set_ax_role(bar, Some(Group)) |> ignore
  self.driver.set_ax_label(bar, label) |> ignore
  bar
}
