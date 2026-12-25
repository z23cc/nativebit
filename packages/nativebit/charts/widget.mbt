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
  current : Selection?,
  delta : Int32,
  vertical : Bool,
) -> Selection? {
  let here = self.hits.iter().find_first(h => Some(h.selection()) == current)
  let mut best = @double.infinity
  let mut result = current
  for hit in self.hits {
    if Some(hit.selection()) == current {
      continue
    }
    if hit.target is (Sector(_, _, _, _) | Node | Region(_)) {
      let distance = match here {
        None => if delta > 0 { hit.row } else { -hit.row }
        Some(old) => (hit.row - old.row) * delta
      }
      if (here is None || distance > 0) && distance.to_double() < best {
        best = distance.to_double()
        result = Some(hit.selection())
      }
      continue
    }
    if hit.target is Tile && !vertical {
      // Horizontal navigation follows screen reading order, crossing empty rows.
      let distance = match here {
        None =>
          if delta > 0 {
            hit.y * 100000 + hit.x
          } else {
            -(hit.y * 100000 + hit.x)
          }
        Some(old) =>
          (hit.y - old.y) * delta.to_double() * 100000 +
          (hit.x - old.x) * delta.to_double()
      }
      if (here is None || distance > 0) && distance < best {
        best = distance
        result = Some(hit.selection())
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
      result = Some(hit.selection())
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
  pick : Selection,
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
    if hit.selection() != pick {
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
  let w = ((f.measure)(text, 12) + 14).min(b.w)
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
/// A chart keeps one selection and one overlay for its entire lifetime.
/// Pointer changes claim ownership. Only that owner may re-pick on model
/// changes, once per accepted frame to bound feedback from on_hover.
/// Keyboard picks persist while their target exists. Reconcile before
/// reading the tooltip, notify only transitions and clear once on removal.
priv struct Cursor {
  mut current : Selection?
  mut pointer_owned : Bool
  mut last : (Float, Float)?
  mut repicked : Int32
}

///|
fn Frame::rows(self : Frame) -> Array[Selection] {
  let rows = []
  let seen : Map[Int32, Bool] = Map([])
  for hit in self.hits {
    if !seen.contains(hit.row) {
      seen[hit.row] = true
      rows.push(hit.selection())
    }
  }
  rows.sort_by_key(s => s.row)
  rows
}

///|
fn interaction(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  model : @signal.Signal[(Plot, Frame)?],
  enabled : () -> Bool,
  on_hover : (Selection?) -> Unit,
  on_domain : (((Double, Double)?) -> Unit)?,
) -> Unit {
  let d = ui.driver
  node.bind_control_flags(() => {
    if !(model.get() is Some((_, f)) &&
      (!f.hits.is_empty() || (on_domain is Some(_) && f.view is Some(_)))) {
      0U
    } else if enabled() {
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
  let cursor : Cursor = {
    current: None,
    pointer_owned: false,
    last: None,
    repicked: -1,
  }
  let selectable = sc.memo(() => {
    match model.get() {
      Some((_, f)) => f.rows()
      None => []
    }
  })
  let request = sc.signal(0)
  let mut pending : Selection?? = None
  let select = (next : Selection?) => {
    cursor.pointer_owned = false
    pending = Some(next)
    request.set(request.peek() + 1)
  }
  let navigate = (delta : Int32, vertical : Bool) => {
    if enabled() && model.peek() is Some((_, f)) {
      select(f.step(cursor.current, delta, vertical))
    }
  }
  let range = (fraction : Float) => {
    if enabled() && model.peek() is Some((_, f)) {
      let rows = f.rows()
      if !rows.is_empty() {
        let index = (unit(fraction.to_double()) *
          (rows.length() - 1).to_double())
          .round()
          .to_int()
        select(rows.get(index))
      }
    }
  }
  let edge = (last : Bool) => range(if last { 1.0F } else { 0.0F })
  let extra = match on_domain {
    Some(change) => zoom_controls(ui, sc, node, model, enabled, change)
    None => []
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
    keys.append(extra)
    if cursor.current is Some(_) {
      keys.push((@engine.chord_key(0U, @engine.vk_escape), () => select(None)))
    }
    keys
  })
  |> ignore
  d.on_blur(node, () => select(None)) |> ignore
  d.on_ax_step(node, delta => navigate(delta, false)) |> ignore
  d.on_ax_set_range(node, range) |> ignore
  let empty = place(0, 0, 0, 0)
  let slots : @signal.Signal[Array[Overlay]] = sc.signal([])
  // One series needs at most a crosshair, two dot layers and a tooltip.
  for i in 0..<4 {
    let part = ui.surface(sc, node)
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
  let content = sc.signal("")
  let position = sc.signal(empty)
  let tip = ui.text(sc, node, () => content.get(), size=12, color=p => {
    p.bg_surface
  })
  tip.bind_layout(() => position.get())
  d.set_ax_hidden(tip, true) |> ignore
  sc.effect(() => {
    let state = model.get()
    request.get() |> ignore
    let key = pending.unwrap_or(cursor.current)
    pending = None
    let pos = pointer()
    let moved = pos != cursor.last
    if moved {
      cursor.last = pos
      cursor.pointer_owned = true
      cursor.repicked = -1
    }
    let mut next = None
    let boxes = []
    let mut value = ""
    let mut shown = ""
    let mut layout = empty
    if state is Some((p, f)) && !f.hits.is_empty() {
      if enabled() {
        let desired = if cursor.pointer_owned {
          if moved || cursor.repicked != d.accepted_frames() {
            if !moved {
              cursor.repicked = d.accepted_frames()
            }
            if pos is Some((x, y)) {
              f.nearest(x.to_double(), y.to_double())
            } else {
              None
            }
          } else {
            cursor.current
          }
        } else {
          key
        }
        if desired is Some(s) && f.hits.any(h => h.selection() == s) {
          next = desired
        }
      }
      let rows = selectable.get()
      let mut index = 0
      if next is Some(s) {
        index = rows.search_by(r => r.row == s.row).unwrap_or(0)
        value = sc.graph().untrack(() => (p.tooltip)(s))
        let text = fit_text(value, f.box.w - 14, 12, f.measure)
        let rect = hover_nodes(ui.palette.get(), boxes, f, s, text)
        if rect is Some(r) {
          layout = r
          shown = text
        }
      }
      let fraction = index.to_double() / (rows.length() - 1).max(1).to_double()
      d.set_ax_role(node, Some(Slider(Float::from_double(fraction)))) |> ignore
    } else {
      d.set_ax_role(node, Some(Image)) |> ignore
    }
    slots.set(boxes)
    position.set(layout)
    content.set_if_changed(shown) |> ignore
    if state is Some((p, f)) && f.view is Some(v) && on_domain is Some(_) {
      let fmt = p.format_x.unwrap_or(x => x.to_string())
      let text = (x : Double) => {
        if p.x.kind is Linear {
          fmt(x)
        } else {
          let i = x.round().to_int().clamp(min=0, max=(p.rows - 1).max(0))
          p.x.categories.get(i).unwrap_or_else(() => fmt(i.to_double()))
        }
      }
      value = text(v.lo) +
        " – " +
        text(v.hi) +
        (if value == "" { "" } else { " · " + value })
    }
    d.set_ax_value(node, value) |> ignore
    if cursor.current != next {
      cursor.current = next
      sc.graph().untrack(() => on_hover(next))
    }
  })
  sc.on_cleanup(() => {
    if cursor.current is Some(_) {
      cursor.current = None
      on_hover(None)
    }
  })
}

///|
/// The charts that have drawn in, as one opaque value the app makes
/// once and hands to every chart it mounts. A chart that a list mounts
/// again with the same key in the same scope does not play again; two
/// windows with two scopes share nothing.
struct AppearScope {
  seen : Map[String, Bool]
}

///|
pub fn AppearScope::new() -> AppearScope {
  { seen: Map([]), }
}

///|
fn AppearScope::played(self : AppearScope, key : String) -> Bool {
  self.seen.get(key) == Some(true)
}

///|
fn AppearScope::mark(self : AppearScope, key : String) -> Unit {
  self.seen[key] = true
}

///|
/// The draw-in progress after `elapsed_ms`: ease-out over 600 ms, done
/// at once under reduced motion. Negative elapsed counts as zero.
fn appear_progress(elapsed_ms : Int32, reduced_motion : Bool) -> Double {
  if reduced_motion || elapsed_ms >= 600 {
    1.0
  } else if elapsed_ms <= 0 {
    0.0
  } else {
    let x = elapsed_ms.to_double() / 600.0
    1.0 - (1.0 - x) * (1.0 - x) * (1.0 - x)
  }
}

///|
/// One appear timing for the whole chart: the timer only advances the
/// shared progress that `Frame::draw_at` reads, by the frame clock, so a
/// slow frame makes bigger steps, not a longer animation. Reduced
/// motion, and a key that already played in `scope`, finish at once.
fn appear(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  progress : @signal.Signal[Double],
  motion : @signal.WorkbenchExt,
  scope : AppearScope?,
  key : String?,
) -> Unit {
  let played = match (scope, key) {
    (Some(s), Some(k)) => s.played(k)
    _ => false
  }
  if played || motion.reduced_motion() {
    progress.set(1.0)
    match (scope, key) {
      (Some(s), Some(k)) => s.mark(k)
      _ => ()
    }
    return
  }
  let mut start : UInt64? = None
  let mut timer : @signal.Timer? = None
  let t = ui.driver.timer(sc, () => {
    let now = ui.driver.frame_ms()
    if start is None {
      start = Some(now)
    }
    let elapsed = (now - start.unwrap()).min(600UL).to_int()
    let v = appear_progress(elapsed, motion.reduced_motion())
    progress.set(v)
    if v >= 1.0 {
      match (scope, key) {
        (Some(s), Some(k)) => s.mark(k)
        _ => ()
      }
    } else if timer is Some(more) {
      more.start(16)
    }
  })
  timer = Some(t)
  t.start(16)
}

///|
/// Mount a reactive plot. Only data, theme and size feed the canvas. `alt` is the whole name a
/// screen reader says, in the app's language, next to the slider role of a chart with rows to pick,
/// so it should say that this is a chart.
pub fn chart(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  source : () -> Plot,
  alt~ : String,
  key~ : UInt64 = 0UL,
  height~ : Float = 180,
  layout? : @engine.LayoutStyle,
  enabled~ : () -> Bool = () => true,
  interactive~ : Bool = true,
  on_hover~ : (Selection?) -> Unit = _ => (),
  motion? : @signal.WorkbenchExt,
  appear_scope? : AppearScope,
  appear_key? : String,
  on_frame? : (Frame?) -> Unit,
  domain? : () -> (Double, Double)?,
  on_domain? : ((Double, Double)?) -> Unit,
) -> @signal.NodeHandle {
  let model : @signal.Signal[(Plot, Frame)?] = sc.signal(None)
  let progress : @signal.Signal[Double] = sc.signal(
    if motion is Some(_) {
      0.0
    } else {
      1.0
    },
  )
  let node = @graphics.drawing(
    ui,
    sc,
    parent,
    (c, _, _) => if model.get() is Some((_, f)) { f.draw_at(c, progress.get()) },
    alt~,
    key~,
    layout={
      ..layout.unwrap_or({
        ..@engine.LayoutStyle::default().with_h(Pt(height)),
        flex_shrink: 0,
      }),
      overflow: Clip,
      direction: Column,
    },
  )
  let sc = ui.driver.physical_scope(sc, node)
  let mut metrics : &@engine.TextLayoutPort? = None
  ui.driver
  .surface_ext()
  .attach(
    @signal.ExtPart::new(before_layout=shaper => metrics = Some(shaper)),
    owner=sc,
  )
  let measure = (text : String, size : Float) => {
    guard metrics is Some(port) else { return name_width(text) }
    let shape = port.shape_paragraph(text, size, -1)
    let width = shape.width_pt.to_double()
    port.release_shape(shape.shape_id)
    (width.ceil() + 2).max(13)
  }
  let read = ui.driver.watch_layout(node)
  let size = sc.memo(() => {
    let r = read()
    (r.w, r.h)
  })
  let labels : Array[@signal.Signal[Caption?]] = []
  let layer = ui.surface(sc, node, layout={
    ..place(0, 0, 0, 0),
    overflow: Visible,
  })
  let sync_labels = (items : Array[Caption]) => {
    while labels.length() < items.length() {
      let entry : @signal.Signal[Caption?] = sc.signal(None)
      labels.push(entry)
      let label = ui.text(
        sc,
        layer,
        () => if entry.get() is Some(c) { c.text } else { "" },
        size=11,
        color=p => {
          let ink = if entry.get() is Some(c) {
            c.ink.unwrap_or(p.text_primary)
          } else {
            p.text_primary
          }
          ink.with_opacity(Float::from_double(progress.get()))
        },
      )
      label.bind_layout(() => {
        if entry.get() is Some(c) {
          place(c.x, c.y, c.w, 16)
        } else {
          place(0, 0, 0, 0)
        }
      })
      ui.driver.set_ax_hidden(label, true) |> ignore
    }
    for i, entry in labels {
      entry.set(items.get(i))
    }
  }
  let data : @signal.Signal[Plot?] = sc.signal(None)
  if domain is Some(_) || on_domain is Some(_) {
    sc.effect(() => data.set(Some(source().indexed())))
  }
  sc.effect(() => {
    let (w, h) = size.get()

    guard w > 0 && h > 0 else {
      sync_labels([])
      model.set(None)
      if on_frame is Some(call) {
        sc.graph().untrack(() => call(None))
      }
      return
    }
    let p = data.get().unwrap_or_else(source)
    let domain = domain.bind(read => read())
    let f = p.frame(
      w.to_double(),
      h.to_double(),
      domain?,
      measure~,
      compact=!interactive &&
        p.format_x is None &&
        p.format_y is None &&
        p.format_y2 is None,
      dark=ui.palette.get().bg_surface.g() < 128,
      scale=match ui.driver.surface_host() {
        Some(host) => host.pixels().device_scale().to_double().max(1)
        None => 1
      },
    )
    f.text_color = ui.palette.get().text_primary
    model.set(Some((p, f)))
    if on_frame is Some(call) {
      sc.graph().untrack(() => call(Some(f)))
    }
    sync_labels(f.labels)
  })
  if interactive {
    interaction(ui, sc, node, model, enabled, on_hover, on_domain)
  }
  if motion is Some(ext) {
    appear(ui, sc, progress, ext, appear_scope, appear_key)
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
