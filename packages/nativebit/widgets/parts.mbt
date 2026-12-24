// Pieces the navigation and overlay widgets share.

///|
/// A square button that shows a glyph and is called `name()`: previous, next, close, more.
/// `lit` tints it while it stands for what is current or open.
fn Ui::glyph_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  glyph : () -> String,
  name : () -> String,
  on_press : () -> Unit,
  enabled~ : () -> Bool = always,
  lit~ : () -> Bool = () => false,
  size~ : (Metrics) -> Float = m => m.control_h(),
  pad~ : (Metrics) -> Float = m => m.space(Xs),
  flags~ : () -> UInt32 = () => 0U,
  keys~ : () -> Array[(UInt32, () -> Unit)] = no_keys,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(size(m)))
      .with_min_w(Pt(size(m))),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      pad_l: pad(m),
      pad_r: pad(m),
    }
  })
  let style = (p : Palette) => {
    p.control_style(if lit() { Soft } else { Ghost }, disabled=!enabled())
  }
  node.bind_paint(() => {
    Some(style(self.palette.get()).paint(self.metrics.get().radius(Md)))
  })
  node.bind_style_deltas(() => style(self.palette.get()).deltas(0.0))
  node.bind_control_flags(() => control_flags(enabled(), flags()))
  let face = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    glyph,
    size=m => m.font_size_pt,
    color=p => style(p).foreground,
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  self.driver.on_action(node, on_press, keys=() => {
    [(return_chord(), on_press), ..keys()]
  })
  |> ignore
  self.driver.set_ax_hidden(face, true) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, name)
  node
}

///|
/// Whether the pointer of a drag is on the node it began on.
fn drag_inside(event : @signal.DragEvent) -> Bool {
  let r = event.rect
  event.x >= r.x && event.x < r.x + r.w && event.y >= r.y && event.y < r.y + r.h
}

///|
/// The focus ring of a region that takes keyboard focus and has no other state to show.
pub fn Ui::bind_focus_ring(self : Ui, node : @signal.NodeHandle) -> Unit {
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(2.0, self.palette.get().focus_ring),
      },
    ]
  })
}

///|
/// Focuses the first control in `node` after the next layout. `SceneDriver::focus_id` needs a node
/// that is already laid out; a node mounted or uncovered just now is not.
fn Ui::focus_soon(self : Ui, node : @signal.NodeHandle) -> Unit {
  let scene = self.scene()
  scene.set_focus_scope(node.id(), 0U) |> ignore
  if scene.set_focus_scope(node.id(), @engine.scope_autofocus) {
    scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
  }
}

///|
/// More room than any row of parts asks for. Parts laid out in it never have to shrink, so what
/// they measure depends neither on the room there is nor on which of them show.
let fold_lane_pt : Float = 100000.0

///|
/// A row slot that can take its content out of the row and keep it mounted: closed it is 0 pt
/// wide, takes no input and is gone from AX, while `content` keeps its natural width. What fits can
/// then be worked out from widths that do not depend on what is shown.
priv struct FoldSlot {
  node : @signal.NodeHandle
  content : @signal.NodeHandle
  width : () -> Float
}

///|
fn flow_axis(vertical : Bool) -> @engine.FlexDirection {
  if vertical {
    Column
  } else {
    Row
  }
}

///|
fn along_axis(
  base : @engine.LayoutStyle,
  vertical : Bool,
  size : @engine.Dim,
) -> @engine.LayoutStyle {
  if vertical {
    base.with_h(size)
  } else {
    base.with_w(size)
  }
}

///|
fn Ui::fold_slot(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  shown : () -> Bool,
  vertical~ : Bool = false,
) -> FoldSlot {
  let base = {
    ..@engine.LayoutStyle::default(),
    direction: flow_axis(vertical),
    align_items: Center,
    flex_shrink: 0,
  }
  let slot = self.new_box(sc, key)
  slot.bind_layout(() => {
    if shown() {
      base
    } else {
      { ..along_axis(base, vertical, Pt(0)), overflow: Clip, }
    }
  })
  sc.effect(() => self.driver.set_hidden(slot, !shown()) |> ignore)
  let lane = self.add_box(sc, slot, part_key(key, 0x464F4C4EUL))
  lane.bind_layout(() => {
    if shown() {
      base
    } else {
      along_axis(base, vertical, Pt(fold_lane_pt))
    }
  })
  let content = self.add_box(sc, lane, part_key(key, 0x464F4C44UL), layout=base)
  let rect = self.driver.watch_layout(content)
  {
    node: slot,
    content,
    width: () => if vertical { rect().h } else { rect().w },
  }
}

///|
/// A row that may fold what does not fit: `node`, with the caller's key, name and role, and `row`,
/// which holds the parts. `room` is the width there is for them, `None` until it is laid out.
priv struct FoldRow {
  node : @signal.NodeHandle
  row : @signal.NodeHandle
  strut : @signal.NodeHandle
  room : () -> Float?
}

///|
/// `node` asks for the width given to `FoldRow::ask` and takes less wherever there is less. A row
/// hands the width it may use on to what is in it, even where a column around it is as wide as its
/// content and a percentage would mean nothing; and only the strut in it gives way, so the parts
/// are measured the same at every width.
///
/// While the row has no width at all, its parts are mounted and out of reach.
fn Ui::fold_row(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  vertical~ : Bool = false,
  gap~ : (Metrics) -> Float = _ => 0.0,
) -> FoldRow {
  let base = @engine.LayoutStyle::default()
  let direction : @engine.FlexDirection = if vertical { Column } else { Row }
  let node = self.add_box(sc, parent, key, layout={
    ..(if vertical {
      base.with_max_h(Pct(100))
    } else {
      base.with_max_w(Pct(100))
    }),
    direction,
    align_items: Start,
    flex_shrink: 1.0,
    overflow: Clip,
  })
  let strut = self.add_box(sc, node, part_key(key, 0x464F5354UL))
  let row = self.add_box(sc, strut, part_key(key, 0x464F5257UL))
  row.bind_layout(() => {
    ..along_axis(base, vertical, Pt(fold_lane_pt)),
    direction,
    align_items: Center,
    flex_shrink: 0.0,
    gap: gap(self.metrics.get()),
  })
  { node, row, strut, room: self.fold_room(sc, node, strut, vertical~), }
}

///|
/// The width of the laid-out `node`, `None` until it is. At no width `parts`, the box in it, is out
/// of reach.
fn Ui::fold_room(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  parts : @signal.NodeHandle,
  vertical~ : Bool = false,
) -> () -> Float? {
  let rect = self.driver.watch_layout(node)
  let extent = () => if vertical { rect().h } else { rect().w }
  sc.effect(() => self.driver.set_hidden(parts, extent() <= 0.0) |> ignore)
  () => {
    let r = rect()
    if r.w > 0.0 || r.h > 0.0 {
      Some(extent())
    } else {
      None
    }
  }
}

///|
/// `width` is that of the row with nothing folded, so that it gets wider again when there is room.
fn FoldRow::ask(
  self : FoldRow,
  width : () -> Float,
  vertical~ : Bool = false,
) -> Unit {
  self.strut.bind_layout(() => {
    ..along_axis(@engine.LayoutStyle::default(), vertical, Pt(width())),
    direction: flow_axis(vertical),
    align_items: Start,
    flex_shrink: 1.0,
  })
}
