///|
/// A column child with zero net advance. All positions share the canvas origin.
fn place(x : Double, y : Double, w : Double, h : Double) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(Float::from_double(w)))
    .with_h(Pt(Float::from_double(h))),
    flex_shrink: 0,
    margin_l: Float::from_double(x),
    margin_t: Float::from_double(y),
    margin_b: -Float::from_double(y + h),
    overflow: Clip,
  }
}

///|
fn Frame::step(
  self : Frame,
  current : Int32?,
  delta : Int32,
  vertical : Bool,
) -> Int32? {
  let here = self.hits.iter().find_first(h => Some(h.row) == current)
  let mut best = @double.infinity
  let mut result = current
  for hit in self.hits {
    if Some(hit.row) == current {
      continue
    }
    if hit.target is (Sector(_, _, _, _) | Node) {
      let distance = match here {
        None => if delta > 0 { hit.row } else { -hit.row }
        Some(old) => (hit.row - old.row) * delta
      }
      if (here is None || distance > 0) && distance.to_double() < best {
        best = distance.to_double()
        result = Some(hit.row)
      }
      continue
    }
    let along = if vertical || hit.target is Row { hit.y } else { hit.x }
    let d = match here {
      None => if delta > 0 { along } else { -along }
      Some(old) => {
        let across = vertical || old.target is Row
        let forward = (along - (if across { old.y } else { old.x })) *
          delta.to_double()
        if forward <= 0 {
          continue
        }
        let side = if across {
          (hit.x - old.x).abs()
        } else {
          (hit.y - old.y).abs()
        }
        if hit.target is Tile && side > 0.01 {
          continue
        }
        if hit.target is Leaf {
          forward + side * 2
        } else {
          forward
        }
      }
    }
    if d < best {
      best = d
      result = Some(hit.row)
    }
  }
  result
}

///|
priv struct Overlay {
  layout : @engine.LayoutStyle
  paint : @engine.PaintStyle
}

///|
fn hover_nodes(
  palette : @widgets.Palette,
  boxes : Array[Overlay],
  f : Frame,
  row : Int32,
  text : String,
) -> @engine.LayoutStyle? {
  let b = f.box
  let box = (
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    color : @nb.Color,
    r : Float,
  ) => {
    boxes.push({
      layout: place(x, y, w, h),
      paint: {
        ..@engine.PaintStyle::default(),
        bg: color,
        radius: @nb.Corners::all(r),
      },
    })
  }
  let mut first : Hit? = None
  for hit in f.hits {
    if hit.row != row {
      continue
    }
    if first is None {
      first = Some(hit)
      let line = palette.text_muted.with_opacity(0.45)
      match hit.target {
        Column => box(hit.x - 0.5, b.y, 1, b.h, line, 0)
        Row => box(b.x, hit.y - 0.5, b.w, 1, line, 0)
        _ => ()
      }
    }
    if hit.w > 0 && hit.h > 0 && !(hit.target is Nearest) {
      box(
        hit.x - hit.w / 2,
        hit.y - hit.h / 2,
        hit.w,
        hit.h,
        palette.text_primary.with_opacity(0.20),
        2,
      )
    } else {
      let r = (hit.w / 2).max(3)
      box(
        hit.x - r - 1,
        hit.y - r - 1,
        2 * r + 2,
        2 * r + 2,
        palette.bg_surface,
        Float::from_double(r + 1),
      )
      box(hit.x - r, hit.y - r, 2 * r, 2 * r, hit.color, Float::from_double(r))
    }
  }
  guard first is Some(hit) && text != "" && b.h >= 24 && b.w >= 32 else {
    return None
  }
  let w = (text.length().to_double() * 8 + 18).min(b.w)
  let x = (hit.x - w / 2).max(b.x).min(b.x + b.w - w)
  let y = if hit.y > b.y + 32 {
    hit.y - 32
  } else {
    (hit.y + 10).min(b.y + b.h - 24)
  }
  box(x, y, w, 24, palette.text_primary, 5)
  Some(place(x + 6, y + 4, w - 12, 16))
}

///|
fn interaction(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  model : @signal.Signal[(Plot, Frame)?],
  enabled : () -> Bool,
  on_hover : (Int32?) -> Unit,
) -> Unit {
  let d = ui.driver
  node.bind_control_flags(() => {
    if enabled() {
      @engine.ctrl_focusable
    } else {
      @engine.ctrl_disabled
    }
  })
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2,
          ui.palette.get().focus_ring,
          offset_pt=0,
        ),
      },
    ]
  })
  let pointer = d.watch_pointer(node)
  let row : @signal.Signal[Int32?] = sc.signal(None)
  let select = (next : Int32?) => {
    if row.set_if_changed(next) {
      sc.graph().untrack(() => on_hover(next))
    }
  }
  sc.effect(() => {
    let pos = pointer()
    let state = model.get()
    if !enabled() {
      select(None)
    } else if pos is Some((x, y)) && state is Some((_, frame)) {
      select(frame.nearest(x.to_double(), y.to_double()))
    } else {
      select(None)
    }
  })
  let navigate = (delta : Int32, vertical : Bool) => {
    if enabled() && model.peek() is Some((_, frame)) {
      select(frame.step(row.peek(), delta, vertical))
    }
  }
  let edge = (last : Bool) => {
    if enabled() && model.peek() is Some((_, f)) && !f.hits.is_empty() {
      select(Some(f.hits[if last { f.hits.length() - 1 } else { 0 }].row))
    }
  }
  d.on_keys(node, () => {
    if !enabled() {
      return []
    }
    let keys : Array[(UInt32, () -> Unit)] = [
      (@engine.chord_key(0U, @engine.vk_left), () => navigate(-1, false)),
      (@engine.chord_key(0U, @engine.vk_right), () => navigate(1, false)),
      (@engine.chord_key(0U, @engine.vk_up), () => navigate(-1, true)),
      (@engine.chord_key(0U, @engine.vk_down), () => navigate(1, true)),
      (@engine.chord_key(0U, @engine.vk_home), () => edge(false)),
      (@engine.chord_key(0U, @engine.vk_end), () => edge(true)),
    ]
    if row.get() is Some(_) {
      keys.push((@engine.chord_key(0U, @engine.vk_escape), () => select(None)))
    }
    keys
  })
  |> ignore
  d.on_blur(node, () => select(None)) |> ignore
  d.on_ax_step(node, delta => navigate(delta, false)) |> ignore
  // Keep the hit node alive while moving the overlay. Removing it between
  // frames makes a stationary pointer leave and re-enter over a keyboard pick.
  let mut layer = sc.child()
  sc.effect(() => {
    let state = model.get()
    layer.dispose()
    layer = sc.child()
    guard state is Some((p, f)) else {
      d.set_ax_value(node, "") |> ignore
      return
    }
    let empty = place(0, 0, 0, 0)
    let slots : @signal.Signal[Array[Overlay]] = layer.signal([])
    for i in 0..<(2 * p.marks.length() + 2) {
      let part = ui.surface(layer, node)
      part.bind_layout(() => {
        if slots.get().get(i) is Some(v) {
          v.layout
        } else {
          empty
        }
      })
      part.bind_paint(() => slots.get().get(i).map(v => v.paint))
      d.set_ax_hidden(part, true) |> ignore
    }
    let content = layer.signal("")
    let position = layer.signal(empty)
    let tip = ui.text(layer, node, () => content.get(), size=12, color=p => {
      p.bg_surface
    })
    tip.bind_layout(() => position.get())
    d.set_ax_hidden(tip, true) |> ignore
    layer.effect(() => {
      let boxes = []
      let mut text = ""
      let layout = if row.get() is Some(i) && i < p.rows {
        text = (p.tooltip)(i)
        hover_nodes(ui.palette.get(), boxes, f, i, text)
      } else {
        None
      }
      slots.set(boxes)
      position.set(layout.unwrap_or(empty))
      content.set(if layout is Some(_) { text } else { "" })
      d.set_ax_value(node, text) |> ignore
    })
  })
}

///|
/// Animate only the node opacity. Timer ownership follows the chart's scope.
fn appear(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  motion : @signal.WorkbenchExt,
) -> Unit {
  if motion.reduced_motion() {
    return
  }
  let progress = sc.signal(0.0F)
  let mut timer : @signal.Timer? = None
  let t = ui.driver.timer(sc, () => {
    let v = if motion.reduced_motion() {
      1.0F
    } else {
      (progress.peek() + 0.1).min(1)
    }
    progress.set(v)
    if v < 1 && timer is Some(next) {
      next.start(16)
    }
  })
  timer = Some(t)
  node.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), opacity: progress.get(), })
  })
  t.start(16)
}

///|
/// Mount a reactive plot. Only data, theme and size feed the canvas.
pub fn chart(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  source : () -> Plot,
  alt~ : String,
  key~ : UInt64 = 0UL,
  height~ : Float = 180,
  enabled~ : () -> Bool = () => true,
  interactive~ : Bool = true,
  on_hover~ : (Int32?) -> Unit = _ => (),
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let model : @signal.Signal[(Plot, Frame)?] = sc.signal(None)
  let node = @graphics.drawing(
    ui,
    sc,
    parent,
    (c, _, _) => if model.get() is Some((_, f)) { f.draw(c) },
    alt~,
    key~,
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(height)),
      flex_shrink: 0,
      overflow: Clip,
      direction: Column,
    },
  )
  let read = ui.driver.watch_layout(node)
  let size = sc.memo(() => {
    let r = read()
    (r.w, r.h)
  })
  let mut labels = sc.child()
  sc.effect(() => {
    let (w, h) = size.get()
    labels.dispose()
    labels = sc.child()
    guard w > 0 && h > 0 else {
      model.set(None)
      return
    }
    let p = source()
    let f = p.frame(
      w.to_double(),
      h.to_double(),
      dark=ui.palette.get().bg_surface.g() < 128,
      scale=match ui.driver.surface_host() {
        Some(host) => host.pixels().device_scale().to_double().max(1)
        None => 1
      },
    )
    model.set(Some((p, f)))
    for c in f.labels {
      let label = ui.text(
        labels,
        node,
        () => c.text,
        size=11,
        color=p => c.ink.unwrap_or(p.text_primary),
        layout=place(c.x, c.y, c.w, 16),
      )
      ui.driver.set_ax_hidden(label, true) |> ignore
    }
  })
  if interactive {
    interaction(ui, sc, node, model, enabled, on_hover)
  }
  if motion is Some(ext) {
    appear(ui, sc, node, ext)
  }
  node
}

///|
/// A legend item is controlled by the same signal that selects the marks.
pub fn legend(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  name : String,
  color : () -> @nb.Color,
  visible~ : () -> Bool = () => true,
  toggle? : (Bool) -> Unit,
  enabled~ : () -> Bool = () => true,
) -> @signal.NodeHandle {
  let row = ui.surface(
    sc,
    parent,
    key~,
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(30)),
      direction: Row,
      gap: 6,
      align_items: Center,
      pad_l: 6,
      pad_r: 6,
    },
    paint=p => p.control_style(Ghost, disabled=!enabled()).paint(5),
  )
  let swatch = ui.surface(
    sc,
    row,
    layout=@engine.LayoutStyle::default().with_w(Pt(12)).with_h(Pt(12)),
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: if visible() && enabled() {
        color()
      } else {
        p.border
      },
      radius: @nb.Corners::all(3),
    },
  )
  let label = ui.text(sc, row, () => name, size=12, color=p => {
    if !enabled() {
      p.text_disabled
    } else if visible() {
      p.text_primary
    } else {
      p.text_muted
    }
  })
  if toggle is Some(change) {
    let d = ui.driver
    d.set_ax_hidden(label, true) |> ignore
    d.set_ax_hidden(swatch, true) |> ignore
    d.set_ax_label(row, name) |> ignore
    sc.effect(() => d.set_ax_role(row, Some(ToggleButton(visible()))) |> ignore)
    row.bind_control_flags(() => {
      if enabled() {
        @engine.ctrl_focusable
      } else {
        @engine.ctrl_disabled
      }
    })
    row.bind_style_deltas(() => {
      ui.palette.get().control_style(Ghost, disabled=!enabled()).deltas(0)
    })
    let activate = () => if enabled() { change(!visible()) }
    d.on_action(row, activate, keys=() => {
      [(@engine.chord_key(0U, @engine.vk_return), activate)]
    })
    |> ignore
  }
  row
}
