///|
fn place(x : Double, y : Double, w : Double, h : Double) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(Float::from_double(w.max(0))))
    .with_h(Pt(Float::from_double(h.max(0)))),
    direction: Column,
    align_items: Start,
    flex_shrink: 0,
    margin_l: Float::from_double(x),
    margin_t: Float::from_double(y),
    margin_b: -Float::from_double(y + h),
    overflow: Clip,
  }
}

///|
#derive(Eq)
priv struct Mark {
  x : Double
  y : Double
  w : Double
  h : Double
  bg : @nb.Color
  fg : @nb.Color
  label : String
  ax : String
}

///|
fn bar(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  bg : @nb.Color,
  label~ : String = "",
  fg~ : @nb.Color = @nb.Color::rgb(255, 255, 255),
  ax~ : String = "",
) -> Mark {
  { x, y, w, h, bg, fg, label, ax, }
}

///|
fn Editor::layer(
  self : Editor,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  draw : (Document, Mapping, @widgets.Palette) -> Array[Mark],
) -> Unit {
  let ui = self.ui
  let slots : Array[@signal.Signal[Mark?]] = []
  sc.effect(() => {
    let marks = draw((self.source)(), self.view.get(), ui.palette.get())
    while slots.length() < marks.length() {
      let s : @signal.Signal[Mark?] = sc.signal(None)
      slots.push(s)
      let node = ui.surface(sc, parent)
      node.bind_layout(() => {
        match s.get() {
          Some(b) => place(b.x, b.y, b.w, b.h)
          None => place(0, 0, 0, 0)
        }
      })
      node.bind_paint(() => {
        match s.get() {
          Some(b) =>
            Some({
              ..@engine.PaintStyle::default(),
              bg: b.bg,
              radius: @nb.Corners::all(if b.w > 10 && b.h > 30 { 4 } else { 0 }),
            })
          None => None
        }
      })
      let label = ui.text(
        sc,
        node,
        () => {
          match s.get() {
            Some(b) => b.label
            None => ""
          }
        },
        size=12,
        color=p => {
          match s.get() {
            Some(b) => b.fg
            None => p.text_primary
          }
        },
        wrap=false,
        format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
      )
      label.bind_layout(() => {
        match s.get() {
          Some(b) => place(6, (b.h - 16) / 2, b.w - 12, 16)
          None => place(0, 0, 0, 0)
        }
      })
      ui.driver.set_ax_hidden(label, true) |> ignore
      sc.effect(() => {
        let ax = match s.get() {
          Some(b) => b.ax
          None => ""
        }
        ui.driver.set_ax_hidden(node, ax == "") |> ignore
        ui.driver.set_ax_role(node, Some(StaticText)) |> ignore
        ui.driver.set_ax_label(node, ax) |> ignore
      })
    }
    for i, s in slots {
      s.set_if_changed(marks.get(i)) |> ignore
    }
  })
}

///|
fn track_label(t : Track) -> String {
  t.name +
  (if t.locked { " · Locked" } else { "" }) +
  (if t.muted { " · Muted" } else { "" })
}

///|
fn Editor::describe(self : Editor, d : Document, c : Clip) -> String {
  let t = track_label(d.lanes[d.rows[c.track]].track)
  let start = (self.format)(c.start)
  let length = (self.format)(c.length)
  "\{c.name}, \{t}, start \{start}, length \{length}" +
  (if c.locked { ", locked" } else { "" })
}

///|
fn clip_colors(
  p : @widgets.Palette,
  t : Track,
  locked : Bool,
  selected : Bool,
) -> (@nb.Color, @nb.Color) {
  let style = p.control_style(if selected { Solid } else { Soft })
  let bg = if locked || t.locked {
    p.border
  } else if t.muted {
    p.bg_hover
  } else {
    style.background.unwrap_or(p.bg_selected)
  }
  let fg = if @widgets.contrast_ratio(bg, style.foreground) >= 4.5 {
    style.foreground
  } else if @widgets.contrast_ratio(bg, p.text_primary) >= 4.5 {
    p.text_primary
  } else if @widgets.contrast_ratio(bg, @nb.Color::rgb(0, 0, 0)) >= 4.5 {
    @nb.Color::rgb(0, 0, 0)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  (bg, fg)
}

///|
fn Mapping::visible(
  self : Mapping,
  l : Lane,
  shift : Int64,
  from : Int32,
  visit : (Clip, Double, Double) -> Unit,
) -> Unit {
  let left = self.origin - shift
  let mut i = l.next(l.first(left).max(from), left)
  while i < l.items.length() {
    let c = l.items[i]
    let x = self.x(c.start + shift)
    if x >= self.width {
      break
    }
    let end = self.x(c.end() + shift)
    if end > 0 {
      visit(c, x.max(0), (end.min(self.width) - x.max(0)).max(1))
    }
    i = l.next(i + 1, left)
    // Skip a run contained in the same pixel. Picking still uses exact intervals.
    if !l.track.overlap &&
      end - x < 1 &&
      i < l.items.length() &&
      self.x(l.items[i].end() + shift) <= x.floor() + 1 {
      i = lower(l.items.length(), j => {
        self.x(l.items[j].end() + shift) > x.floor() + 1
      })
    }
  }
}

///|
fn Editor::lanes(
  self : Editor,
  d : Document,
  m : Mapping,
  p : @widgets.Palette,
) -> Array[Mark] {
  let out = []
  let chosen = Map([])
  for k in (self.selection)() {
    chosen[k] = true
  }
  let focus = self.focus.get()
  let edge = self.edge.get()
  let emit = (c : Clip, x : Double, w : Double) => {
    let r = d.rows[c.track]
    let t = d.lanes[r].track
    let selected = chosen.get(c.key) == Some(true)
    let active = focus == Some(c.key)
    let (bg, fg) = clip_colors(p, t, c.locked, selected)
    let y = m.y(r) + 4
    let label = if w < 18 {
      ""
    } else if c.locked {
      "L · " + c.name
    } else {
      c.name
    }
    let ax = self.describe(d, c) + (if selected { ", selected" } else { "" })
    out.push(bar(x, y, w, Row - 8, bg, label~, fg~, ax~))
    if selected || active {
      out.push(bar(x, y, w, 3, if active { p.focus_ring } else { p.accent }))
    }
    if active && edge is Some(a) {
      out.push(bar(if a == Left { x } else { x + w - 4 }, y, 4, Row - 8, fg))
    }
  }
  for r in m.row(0).max(0)..<(m.row(m.height) + 1).min(d.lanes.length()) {
    let l = d.lanes[r]
    out.push(bar(0, m.y(r) + Row - 1, m.width, 1, p.border))
    m.visible(l, 0L, 0, (c, x, w) => {
      if !chosen.contains(c.key) && focus != Some(c.key) {
        emit(c, x, w)
      }
    })
  }
  if focus is Some(k) && !chosen.contains(k) {
    chosen[k] = false
  }
  for k, _ in chosen {
    if d.clip(k) is Some(c) {
      let y = m.y(d.rows[c.track])
      let x = m.x(c.start).max(0)
      let end = m.x(c.end()).min(m.width)
      if y < m.height && y > -Row && end > x {
        emit(c, x, (end - x).max(2))
      }
    }
  }
  out
}

///|
fn Editor::ruler(
  self : Editor,
  d : Document,
  m : Mapping,
  p : @widgets.Palette,
) -> Array[Mark] {
  let out = []
  let mut step = 1L
  while step.to_double() * m.scale < 112 && step < Limit / 2 {
    step = step * 2L
  }
  let mut tick = m.origin / step * step
  while m.x(tick) < m.width && tick <= Limit {
    let x = m.x(tick)
    out.push(bar(x, 0, 1, Ruler, p.border))
    out.push(
      bar(
        x + 1,
        0,
        110,
        Ruler,
        p.bg_input,
        label=(self.format)(tick),
        fg=p.text_primary,
      ),
    )
    tick = tick + step
  }
  let mut i = lower(d.markers.length(), i => d.markers[i].frame >= m.origin)
  while i < d.markers.length() {
    let marker = d.markers[i]
    let x = m.x(marker.frame)
    if x >= m.width {
      break
    }
    let name = marker.name + " " + (self.format)(marker.frame)
    out.push(bar(x, 0, 3, Ruler, p.warning, ax=name))
    out.push(
      bar(x + 3, 0, 88, 14, p.bg_input, label=marker.name, fg=p.text_primary),
    )
    i = i + 1
  }
  out
}

///|
fn Editor::overlay(
  self : Editor,
  d : Document,
  m : Mapping,
  p : @widgets.Palette,
) -> Array[Mark] {
  let out = []
  guard self.drag.get() is Some(g) && g.moved else { return out }
  match g.op {
    Scrub => ()
    Box(_) => {
      let x = m.x(g.frame)
      let y = g.y0 - m.scroll
      out.push(
        bar(
          x.min(g.x),
          y.min(g.y),
          (x - g.x).abs(),
          (y - g.y).abs(),
          @nb.Color::rgba(60, 130, 240, 70),
        ),
      )
    }
    Grab(_, _) => {
      let (plan, guide) = self.evaluate(g) catch {
        _ => {
          out.push(bar(g.x, 0, 2, m.height, p.border_error))
          return out
        }
      }
      let ghost = (c : Clip, x, w) => {
        out.push(bar(x, m.y(d.rows[c.track]) + 8, w, Row - 16, p.focus_ring))
      }
      for change in plan.changes {
        let c = change.after
        ghost(c, m.x(c.start), c.length.to_double() * m.scale)
      }
      if plan.suffix is Some((l, i, shift)) {
        m.visible(l, shift, i, ghost)
      }
      if guide is Some(f) {
        out.push(bar(m.x(f), 0, 1, m.height, p.warning))
      }
    }
  }
  out
}
