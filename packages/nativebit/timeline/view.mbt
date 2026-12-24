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
  icon : Symbol?
  option : (UInt64, Bool, Bool)?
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
  icon? : Symbol,
  option? : (UInt64, Bool, Bool),
) -> Mark {
  { x, y, w, h, bg, fg, label, ax, icon, option, }
}

///|
fn Editor::layer(
  self : Editor,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  draw : (Document, Mapping, @widgets.Palette) -> Array[Mark],
) -> Unit {
  let ui = self.ui
  let starts = sc.memo(() => {
    let offsets = [0]
    for l in (self.source)().lanes {
      offsets.push(offsets.last().unwrap() + l.items.length())
    }
    offsets
  })
  let slots : Map[UInt64, @signal.Signal[Mark?]] = Map([])
  let ids : Map[UInt64, UInt64] = Map([])
  let mut next = 1UL
  let mut current : Map[UInt64, Mark] = Map([])
  @signal.for_each_in(
    sc,
    parent,
    () => {
      let marks = draw((self.source)(), self.view.get(), ui.palette.get())
      let order = []
      current = Map([])
      for i, mark in marks {
        let id = match mark.option {
          Some((key, _, _)) => {
            if !ids.contains(key) {
              ids[key] = next
              next += 2UL
            }
            ids[key]
          }
          None => i.to_uint64() * 2UL
        }
        current[id] = mark
        order.push(id)
        if slots.get(id) is Some(s) {
          s.set_if_changed(Some(mark)) |> ignore
        }
      }
      order
    },
    (sc, id) => {
      let s = sc.signal(Some(current[id]))
      slots[id] = s
      let node = ui.new_box(sc, 0UL)
      let clip = current[id].option
      sc.on_cleanup(() => {
        slots.remove(id)
        if clip is Some((k, _, _)) {
          ids.remove(k)
        }
      })
      if clip is Some((k, _, _)) {
        ui.driver.on_action(node, () => {
          if (self.source)().clip(k) is Some(c) {
            self.go(c, false)
          }
        })
        |> ignore
      }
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
      if clip is Some(_) || current[id].icon is Some(_) {
        symbol(
          ui,
          sc,
          node,
          () => s.get().unwrap().icon,
          () => s.get().unwrap().fg,
          () => (s.get().unwrap().h - 14) / 2,
        )
      }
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
          Some(b) => {
            let pad = if b.icon is Some(_) { 26.0 } else { 8.0 }
            place(pad, (b.h - 16) / 2, b.w - pad - 8, 16)
          }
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
        ui.driver.set_ax_role(
          node,
          Some(
            match s.get() {
              Some({ option: Some((key, sel, active)), .. }) => {
                let d = (self.source)()
                match d.clip(key) {
                  None => StaticText
                  Some(c) => {
                    let row = d.rows[c.track]
                    let items = d.lanes[row].items
                    let i = lower(items.length(), i => order(items[i], c) >= 0)
                    let prefix = starts.get()
                    OptionItem(
                      sel,
                      active,
                      @signal.AxPosition::new(
                        prefix[row] + i + 1,
                        prefix.last().unwrap(),
                      ).unwrap(),
                    )
                  }
                }
              }
              _ => StaticText
            },
          ),
        )
        |> ignore
        ui.driver.set_ax_label(node, ax) |> ignore
      })
      node
    },
  )
}

///|
fn track_label(t : Track, w : Words) -> String {
  t.name +
  (if t.locked { " · " + w.locked } else { "" }) +
  (if t.muted { " · " + w.muted } else { "" })
}

///|
fn Editor::describe(self : Editor, d : Document, c : Clip) -> String {
  let t = track_label(d.lanes[d.rows[c.track]].track, self.words)
  let start = (self.format)(c.start)
  let length = (self.format)(c.length)
  "\{c.name}, \{t}, \{self.words.start} \{start}, \{self.words.length} \{length}" +
  (if c.locked { ", " + self.words.locked } else { "" })
}

///|
fn tint(bg : @nb.Color, ink : @nb.Color, n : Int32) -> @nb.Color {
  let mix = (a, b) => (a * (100 - n) + b * n) / 100
  @nb.Color::rgb(
    mix(bg.r(), ink.r()),
    mix(bg.g(), ink.g()),
    mix(bg.b(), ink.b()),
  )
}

///|
fn ink(bg : @nb.Color, p : @widgets.Palette) -> @nb.Color {
  let black = @nb.Color::rgb(0, 0, 0)
  if @widgets.contrast_ratio(bg, p.text_primary) >= 4.5 {
    p.text_primary
  } else if @widgets.contrast_ratio(bg, black) >= 4.5 {
    black
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
}

///|
fn Color::resolve(self : Color, p : @widgets.Palette) -> @nb.Color {
  match self {
    Semantic(t) => p.tone(t)
    Custom(c) => @nb.Color::rgb(c.r(), c.g(), c.b())
  }
}

///|
fn clip_colors(
  p : @widgets.Palette,
  color : Color,
  muted : Bool,
  selected : Bool,
  hover : Bool,
) -> (@nb.Color, @nb.Color) {
  let bg = tint(
    p.bg_elevated,
    color.resolve(p),
    if selected {
      78
    } else if muted {
      16
    } else if hover {
      52
    } else {
      35
    },
  )
  (bg, ink(bg, p))
}

///|
fn Mapping::bucket(self : Mapping, f : Int64) -> Double {
  ((self.x(f).max(0) * self.density).floor() + 1) / self.density
}

///|
fn Mapping::span(self : Mapping, a : Int64, b : Int64) -> (Double, Double)? {
  let left = (a - self.origin).to_double().max(0)
  let right = (b - self.origin).to_double().min(self.width / self.scale)
  if right <= left {
    None
  } else {
    Some(
      (left * self.scale, ((right - left) * self.scale).max(1 / self.density)),
    )
  }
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
    let first = l.items[i]
    if self.x(first.start + shift) >= self.width {
      break
    }
    let limit = if first.start + shift < self.origin {
      0.0
    } else {
      self.bucket(first.start + shift)
    }
    let j = if i + 1 < l.items.length() &&
      self.x(l.items[i + 1].start + shift) < limit {
      lower(l.items.length(), j => self.x(l.items[j].start + shift) >= limit)
    } else {
      i + 1
    }
    let last = l.latest(i, j)
    let c = if j == i + 1 || !l.track.overlap {
      l.items[j - 1]
    } else {
      l.items[i + lower(j - i, k => l.latest(i, i + k + 1) >= last)]
    }
    if self.span(first.start + shift, last + shift) is Some((x, w)) {
      visit(c, x, w)
    }
    i = l.next(j, left)
  }
}

///|
fn Editor::paint_clip(
  self : Editor,
  out : Array[Mark],
  d : Document,
  m : Mapping,
  p : @widgets.Palette,
  c : Clip,
  x : Double,
  width : Double,
  selected~ : Bool = false,
  active~ : Bool = false,
  hover~ : Bool = false,
  ghost~ : Bool = false,
  dim~ : Bool = false,
) -> Unit {
  let r = d.rows[c.track]
  let t = d.lanes[r].track
  let y = m.y(r) + 4
  let h = m.y(r + 1) - m.y(r) - 8
  let w = (width - 2).max(1)
  let locked = t.locked || c.locked
  let color = c.color.unwrap_or(t.color)
  let (fill, fg) = clip_colors(p, color, t.muted, selected || ghost, hover)
  let bg = if dim { tint(p.bg_surface, fill, 32) } else { fill }
  let fg = if dim { ink(bg, p) } else { fg }
  let edge = if active { self.edge() } else { None }
  let desc = self.describe(d, c) +
    (if selected { ", " + self.words.selected } else { "" }) +
    (match edge {
      Some(Left) => ", " + self.words.left
      Some(Right) => ", " + self.words.right
      _ => ""
    })
  let label = if dim || w < 34 { "" } else { c.name }
  out.push(
    bar(
      x,
      y,
      w,
      h,
      bg,
      label~,
      fg~,
      icon?=if w < 34 || dim {
        None
      } else if locked {
        Some(Lock)
      } else if t.muted {
        Some(Mute)
      } else {
        None
      },
      ax=if ghost { "" } else { desc },
      option?=if ghost { None } else { Some((c.key, selected, active)) },
    ),
  )
  if w < 18 {
    if w >= 5 && (selected || active || ghost) {
      out.push(bar(x, y + h - 3, w, 3, fg))
    }
    return
  }
  if (selected || active || ghost) && !dim {
    let ring = if active { p.focus_ring } else { fg }
    for yy in [y + 1, y + h - 3] {
      out.push(bar(x + 2, yy, w - 4, 2, ring))
    }
    for xx in [x, x + w - 2] {
      out.push(bar(xx, y + 2, 2, h - 4, ring))
    }
  } else if !dim {
    out.push(
      bar(
        x + 2,
        y + 3,
        3,
        h - 6,
        tint(bg, color.resolve(p), if t.muted { 32 } else { 78 }),
      ),
    )
  }
  if !locked && !dim && !ghost {
    for a in [Left, Right] {
      if hover || edge == Some(a) || selected {
        let size = if edge == Some(a) { 5.0 } else { 2.0 }
        out.push(
          bar(
            if a == Left {
              x + 3
            } else {
              x + w - 3 - size
            },
            y + h * 0.25,
            size,
            h * 0.5,
            fg,
          ),
        )
      }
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
  let chosen = (self.chosen)()
  let focus = self.resolved().map(v => v.0)
  let hover = (self.hover)()
  let seen = Map([])
  let drag = self.drag.get()
  let emit = (c : Clip, x : Double, w : Double) => {
    let active = focus == Some(c.key)
    let selected = chosen.get(c.key) == Some(true)
    if selected || active {
      seen[c.key] = true
    }
    let dim = match drag {
      Some({ op: Grab(cs, action), moved: true, .. }) =>
        if action is Move(_) {
          selected
        } else {
          cs[0].key == c.key ||
          ((self.ripple)() && c.track == cs[0].track && order(c, cs[0]) > 0)
        }
      _ => false
    }
    self.paint_clip(
      out,
      d,
      m,
      p,
      c,
      x,
      w,
      selected~,
      active~,
      hover=hover is Some((k, _)) && k == c.key,
      dim~,
    )
  }
  for r in m.row(0).max(0)..<(m.row(m.height) + 1).min(d.lanes.length()) {
    let l = d.lanes[r]
    out.push(bar(0, m.y(r + 1) - 1, m.width, 1, p.border))
    m.visible(l, 0L, 0, emit)
  }
  if focus is Some(k) && !seen.contains(k) && d.clip(k) is Some(c) {
    let r = d.rows[c.track]
    if m.y(r) < m.height &&
      m.y(r + 1) > 0 &&
      m.span(c.start, c.end()) is Some((x, w)) {
      emit(c, x, w.max(4))
    } else {
      out.push(
        bar(
          0,
          0,
          0,
          0,
          p.bg_surface,
          ax=self.describe(d, c) + ", " + self.words.selected,
          option=(k, true, true),
        ),
      )
    }
  }
  out
}

///|
fn ticks(rate : Int64, scale : Double) -> (Int64, Int64) {
  let steps = [1L]
  for f in [2L, 5L, 10L, 15L] {
    if f < rate && rate % f == 0L {
      steps.push(f)
    }
  }
  for s in [1L, 2L, 5L, 10L, 15L, 30L, 60L, 120L, 300L, 600L, 1800L, 3600L] {
    steps.push(rate * s)
  }
  let mut step = rate * 3600L
  while step < Limit / 10L {
    steps.push(step * 2L)
    steps.push(step * 5L)
    step = step * 10L
    steps.push(step)
  }
  let mut major = step
  for n in steps {
    if n.to_double() * scale >= 108 {
      major = n
      break
    }
  }
  for n in steps {
    if major % n == 0L && n.to_double() * scale >= 10 {
      return (major, n)
    }
  }
  (major, major)
}

///|
fn Editor::ruler(
  self : Editor,
  d : Document,
  m : Mapping,
  p : @widgets.Palette,
) -> Array[Mark] {
  let out = [bar(0, 0, m.width, Ruler, p.bg_input)]
  let (major, minor) = ticks(self.rate, m.scale)
  let mut tick = m.origin / minor * minor
  while m.x(tick) < m.width && tick <= Limit {
    let x = m.x(tick)
    let big = tick % major == 0L
    let h = if big { 13.0 } else { 6.0 }
    out.push(bar(x, Ruler - h, 1, h, p.text_muted))
    if big && x >= 0 && x + 88 <= m.width {
      out.push(
        bar(
          x,
          16,
          106,
          18,
          p.bg_input,
          label=(self.format)(tick),
          fg=p.text_muted,
        ),
      )
    }
    tick = tick + minor
  }
  let mut i = lower(d.markers.length(), i => d.markers[i].frame >= m.origin)
  while i < d.markers.length() {
    let marker = d.markers[i]
    let x = m.x(marker.frame)
    if x >= m.width {
      break
    }
    let bg = tint(p.bg_elevated, p.warning, 52)
    out.push(
      bar(
        x,
        0,
        2,
        16,
        p.warning,
        ax=marker.name + " " + (self.format)(marker.frame),
      ),
    )
    out.push(
      bar(
        x + 2,
        0,
        marker.name.length().to_double() * 7 + 18,
        16,
        bg,
        label=marker.name,
        fg=ink(bg, p),
      ),
    )
    i = lower(d.markers.length(), j => {
      m.x(d.markers[j].frame) >= m.bucket(marker.frame)
    })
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
  self.accepted()
  self.staged = Some((d, m, None))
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
          p.accent.with_opacity(0.25),
        ),
      )
    }
    Grab(_, action) => {
      let x = (g.x + 12).min(m.width - 96).max(0)
      let y = (g.y - 42).min(m.height - 24).max(0)
      let (plan, guide) = self.evaluate(g) catch {
        e => {
          self.staged = Some((d, m, Some(Err(e))))
          out.push(bar(g.x, 0, 2, m.height, p.border_error))
          out.push(
            bar(
              x,
              y,
              96,
              24,
              p.border_error,
              label=self.words.invalid,
              fg=ink(p.border_error, p),
            ),
          )
          return out
        }
      }
      self.staged = Some((d, m, Some(Ok(plan))))
      let ghost = (c : Clip, x, w) => {
        self.paint_clip(out, d, m, p, c, x, w, ghost=true)
      }
      if plan.batch is Some((group, by, delta)) {
        for r, l in group.lanes {
          let target = r + by
          if m.y(target) < m.height && m.y(target + 1) > 0 {
            m.visible(l, delta, 0, (c, x, w) => {
              ghost({ ..c, track: d.lanes[target].track.key, }, x, w)
            })
          }
        }
      } else {
        for change in plan.changes {
          let c = change.after
          let r = d.rows[c.track]
          if m.y(r) < m.height &&
            m.y(r + 1) > 0 &&
            m.span(c.start, c.end()) is Some((x, w)) {
            ghost(c, x, w)
          }
        }
      }
      if plan.suffix is Some((l, i, shift)) {
        m.visible(l, shift, i, ghost)
      }
      if guide is Some(f) {
        out.push(bar(m.x(f), 0, 2, m.height, p.warning))
      }
      if plan.changes.get(0) is Some(c) {
        let delta = match action {
          Move(_) => c.after.start - c.before.start
          Left => c.after.source_in - c.before.source_in
          Right => c.after.length - c.before.length
        }
        let text = (if delta > 0L { "+" } else { "" }) +
          "\{delta} \{self.words.frames}"
        out.push(bar(x, y, 96, 24, p.text_primary, label=text, fg=p.bg_surface))
      }
    }
  }
  out
}
