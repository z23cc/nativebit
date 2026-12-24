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
  title~ : Bool = false,
) -> @signal.NodeHandle {
  let bar = self.add_box(sc, parent, key)
  let controls = title && self.driver.draws_window_controls()
  let window_rect = if title {
    self.driver.watch_window_rect(bar)
  } else {
    () => @nb.Rect::zero()
  }
  let edges = sc.memo(() => {
    let pad = self.metrics.get().space(Sm)
    let right : Float = if controls { 0.0 } else { pad }
    guard title else { return (pad, right) }
    let insets = self.driver.titlebar_insets()
    let r = window_rect()
    guard r.y < insets.height && r.y + r.h > 0.0 else { return (pad, right) }
    let (width, _) = self.driver.watch_viewport()
    // A bar that reaches past the window counts as touching its edge. The part outside must not
    // become padding: a bar as wide as its content would grow by it again on every layout.
    let before = r.x.max(0.0)
    let after = (width - r.x - r.w).max(0.0)
    (
      (insets.safe_left - before).max(pad),
      (insets.safe_right - after).max(right),
    )
  })
  bar.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(height(m))),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      pad_l: edges.get().0,
      pad_r: edges.get().1,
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
      outer().w,
      start_w().w + edges.get().0,
      center_w().w,
      end_w().w +
      edges.get().1 +
      (if controls { 3.0 * caption_width } else { 0.0 }),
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
        (Some(w), false) => {
          let used = if justify is Start {
            edges.get().0
          } else {
            edges.get().1 + (if controls { 3.0 * caption_width } else { 0.0 })
          }
          { ..base.with_w(Pt(w - used)), flex_shrink: 1.0, }
        }
        // It asks for what is in it, so that a bar as wide as its content has room for that.
        (None, true) => { ..base, flex_grow: 1.0, flex_shrink: 1.0, }
        (None, false) =>
          { ..base, flex_shrink: if controls { 1.0 } else { 0.0 }, }
      }
    })
    host.append(slot) |> ignore
  }
  place(start, Start, false)
  place(center, Center, true)
  place(end, End, false)
  if controls {
    self.caption_button(sc, bar, part_key(key, 0x4D494EUL), Minimize)
    self.caption_button(sc, bar, part_key(key, 0x4D4158UL), Maximize)
    self.caption_button(sc, bar, part_key(key, 0x434C4FUL), Close)
  }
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
  label? : String,
) -> @signal.NodeHandle {
  let outer = self.add_box(sc, parent, part_key(key, 0x53424F55UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  self.hairline(sc, outer) |> ignore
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
  self.bind_ax_label(sc, bar, () => {
    label.unwrap_or_else(() => self.word(StatusBar, "Status bar"))
  })
  bar
}

///|
/// A bar along the top of a window for an app that draws its own title bar: navigation at the
/// start, the title in the centre, actions at the end, laid out as in `Ui::status_bar`.
///
/// The host drags the window by it and handles the double click. With a unified title bar it
/// leaves room for the system's window buttons, or draws them where the app has to.
/// `inset_start` and `inset_end` leave extra room for the app's own content.
pub fn Ui::title_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  build : (BarSlots) -> Unit,
  label? : String,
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
    m => {
      (m.control_h() + m.space(Sm))
      .max(36.0)
      .max(self.driver.titlebar_insets().height)
    },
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
    title=true,
  )
  self.driver.window_drag_region(bar) |> ignore
  self.hairline(sc, outer) |> ignore
  self.driver.set_ax_role(bar, Some(Group)) |> ignore
  self.bind_ax_label(sc, bar, () => {
    label.unwrap_or_else(() => self.word(TitleBar, "Title bar"))
  })
  bar
}

///|
let caption_width : Float = 46.0

///|
fn Ui::caption_button(
  self : Ui,
  sc : @signal.Scope,
  bar : @signal.NodeHandle,
  key : UInt64,
  kind : @signal.WindowControl,
) -> Unit {
  let d = self.driver
  let node = self.add_box(sc, bar, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(caption_width)).with_h(Pt(32)),
    direction: Row,
    align_self: Start,
    justify_content: Center,
    align_items: Center,
    flex_shrink: 0.0,
  })
  let hover = d.watch_hover(node)
  let face = () => {
    match kind {
      Minimize => ("−", self.word(Minimize, "Minimize"))
      Maximize =>
        if d.window_maximized() {
          ("❐", self.word(Restore, "Restore"))
        } else {
          ("□", self.word(Maximize, "Maximize"))
        }
      Close => ("×", self.word(Close, "Close"))
    }
  }
  node.bind_paint(() => Some(@engine.PaintStyle::default()))
  node.bind_style_deltas(() => {
    let style = self.palette.get().control_style(Ghost, disabled=false)
    if kind is Close {
      {
        ..style,
        hover: @nb.Color::rgb(196, 43, 28),
        active: @nb.Color::rgb(164, 34, 22),
      }.deltas(0.0)
    } else {
      style.deltas(0.0)
    }
  })
  let glyph = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    () => face().0,
    size=_ => if kind is Maximize { 14.0 } else { 18.0 },
    color=p => {
      if kind is Close && hover() {
        @nb.Color::rgb(255, 255, 255)
      } else {
        p.text_primary
      }
    },
  )
  d.set_ax_hidden(glyph, true) |> ignore
  d.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, () => face().1)
  d.on_action(node, () => {
    match kind {
      Minimize => d.minimize_window() |> ignore
      Maximize => d.toggle_maximize_window() |> ignore
      Close => d.close_window() |> ignore
    }
  })
  |> ignore
  d.window_control(node, kind) |> ignore
}
