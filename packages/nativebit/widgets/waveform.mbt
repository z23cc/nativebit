///|
fn waveform_clock(seconds : Double) -> String {
  let tenths = (seconds * 10).round().to_int64()
  let two = (n : Int64) => if n < 10 { "0\{n}" } else { "\{n}" }
  let (h, m) = (tenths / 36000, tenths / 600 % 60)
  let s = "\{two(tenths / 10 % 60)}.\{tenths % 10}"
  if h > 0 {
    "\{h}:\{two(m)}:\{s}"
  } else {
    "\{m}:\{s}"
  }
}

///|
/// The levels of a recording over time with the place it plays at. A click
/// goes there; with `on_select` a drag selects, without it a drag goes along.
/// Arrow keys move by a hundredth and Page Up and Down by a tenth of what is
/// visible, Home and End to the ends, with Shift they select, and Escape drops
/// the selection.
///
/// All times are in seconds. `peaks` answers the lowest and highest level from
/// -1 to 1 between two of them, as `@sound.Peaks::range` does. `view` is the
/// visible part, all of it without. `on_select` gets the earlier time first,
/// and `None` when nothing is selected any more.
pub fn Ui::waveform(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  length : () -> Double,
  peaks : (Double, Double) -> (Float, Float)?,
  position : () -> Double,
  on_seek : (Double) -> Unit,
  view? : () -> (Double, Double),
  selection~ : () -> (Double, Double)? = () => None,
  on_select? : ((Double, Double)?) -> Unit,
  enabled~ : () -> Bool = always,
  height_pt~ : Float = 64,
  format_value~ : (Double) -> String = waveform_clock,
) -> @signal.NodeHandle {
  let length = () => {
    let n = length()
    if n.is_finite() && n > 0 {
      n
    } else {
      0
    }
  }
  let within = (t : Double) => {
    if t.is_nan() {
      0.0
    } else {
      t.clamp(min=0, max=length())
    }
  }
  let position = () => within(position())
  let view = () => {
    let (from, to) = match view {
      Some(f) => f()
      None => (0.0, length())
    }
    let (from, to) = (within(from), within(to))
    if to > from {
      (from, to)
    } else {
      (0.0, length())
    }
  }
  let selection = () => {
    match selection() {
      Some((a, b)) => {
        let (a, b) = (within(a), within(b))
        if a == b {
          None
        } else {
          Some((a.min(b), a.max(b)))
        }
      }
      None => None
    }
  }
  let enabled = () => enabled() && length() > 0
  let rtl = () => self.driver.direction(sc) is Rtl
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(height_pt)),
    flex_shrink: 0,
    overflow: Clip,
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_input,
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2,
          self.palette.get().focus_ring,
          offset_pt=0,
        ),
      },
    ]
  })
  self.driver.bind_canvas(node, size => {
    let out = size.buffer()
    let p = self.palette.get()
    let color = if enabled() { p.accent } else { p.text_disabled }
    let (from, to) = view()
    let step = (to - from) / out.width_px.to_double()
    let rtl = rtl()
    let half = Float::from_int(out.height_px) / 2
    let y = (v : Float) => {
      let v : Float = if v.is_nan() { 0 } else { v.clamp(min=-1, max=1) }
      (half - v * half * 0.9).to_int()
    }
    for x in 0..<out.width_px {
      let at = from + x.to_double() * step
      if step > 0 && peaks(at, at + step) is Some((low, high)) {
        let top = y(high)
        // Silence shows as a line.
        let bottom = y(low).max(top + size.scale().ceil().to_int())
        let x = if rtl { out.width_px - 1 - x } else { x }
        for y in top..<bottom.min(out.height_px) {
          out.set(x, y, color)
        }
      }
    }
    out
  })
  let percent = (t : Double) => {
    let (a, b) = view()
    let part = (t - a) / (b - a).max(1.0e-9)
    Float::from_double(part.clamp(min=0, max=1) * 100)
  }
  let marked = self.add_box(sc, node, 0UL)
  marked.bind_layout(() => {
    let (a, b) = selection().unwrap_or((0, 0))
    @engine.LayoutStyle::default().with_absolute(
      top=Pt(0),
      bottom=Pt(0),
      start=Pct(percent(a)),
      end=Pct(100 - percent(b)),
    )
  })
  marked.bind_paint(() => {
    selection().map(_ => {
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().selection(),
    })
  })
  let head = self.add_box(sc, node, 0UL)
  head.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(2))
    .with_absolute(top=Pt(0), bottom=Pt(0), start=Pct(percent(position()))),
    margin_l: -1,
    margin_r: -1,
  })
  head.bind_paint(() => {
    let (a, b) = view()
    let at = position()
    guard at >= a && at <= b && b > a else { return None }
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if enabled() {
        p.text_primary
      } else {
        p.text_disabled
      },
    })
  })
  // The end of the selection that Shift leaves where it is.
  let anchor = Ref(None)
  let select = (from : Double, to : Double) => {
    if on_select is Some(f) {
      f(if from == to { None } else { Some((from.min(to), from.max(to))) })
    }
  }
  // That end and the one that moves.
  let ends = () => {
    let here = position()
    match (selection(), anchor.val) {
      (None, _) => (here, here)
      (Some((a, b)), Some(t)) if t == a => (a, b)
      (Some((a, b)), Some(t)) if t == b => (b, a)
      (Some((a, b)), _) =>
        if (here - a).abs() < (here - b).abs() {
          (b, a)
        } else {
          (a, b)
        }
    }
  }
  let go = (to : Double, grow : Bool) => {
    let to = within(to)
    if grow {
      let (from, _) = ends()
      anchor.val = Some(from)
      select(from, to)
    }
    on_seek(to)
  }
  let by = (parts : Double, grow : Bool) => {
    let (a, b) = view()
    let from = if grow { ends().1 } else { position() }
    go(from + (b - a) * parts / 100, grow)
  }
  self.driver.on_keys(node, () => {
    guard enabled() else { return [] }
    let back = self.inline_arrow(sc, false, false)
    let ahead = self.inline_arrow(sc, true, false)
    let keys : Array[(UInt32, () -> Unit)] = []
    let ways = if on_select is Some(_) {
      [(0U, false), (@engine.mod_shift, true)]
    } else {
      [(0U, false)]
    }
    for way in ways {
      let (mods, grow) = way
      let add = (vk, f) => keys.push((@engine.chord_key(mods, vk), f))
      add(back, () => by(-1, grow))
      add(ahead, () => by(1, grow))
      add(@engine.vk_page_up, () => by(-10, grow))
      add(@engine.vk_page_down, () => by(10, grow))
      add(@engine.vk_home, () => go(0, grow))
      add(@engine.vk_end, () => go(length(), grow))
    }
    if on_select is Some(f) && selection() is Some(_) {
      keys.push((@engine.chord_key(0U, @engine.vk_escape), () => f(None)))
    }
    keys
  })
  |> ignore
  self.bind_ax_slider(
    sc,
    node,
    () => label,
    () => {
      let n = length()
      if n > 0 {
        Float::from_double(position() / n)
      } else {
        0
      }
    },
    () => {
      let at = format_value(position())
      match selection() {
        Some((a, b)) => "\{at}, \{format_value(a)}–\{format_value(b)}"
        None => at
      }
    },
    // In parts of the whole, as the steps are declared, whatever is visible.
    n => if enabled() { go(position() + n.to_double() * length() / 100, false) },
    f => if enabled() { go(f.to_double() * length(), false) },
    0,
    1,
    10,
  )
  // Where a press began, what it found, and whether it became a drag.
  let press : Ref[(Double, Double, (Double, Double)?, Bool)?] = Ref(None)
  self.driver.on_drag(node, touch_x=true, ev => {
    let time = (x : Float) => {
      let f = (x - ev.rect.x).to_double() / ev.rect.w.max(1).to_double()
      let (a, b) = view()
      let f = f.clamp(min=0, max=1)
      within(a + (b - a) * (if rtl() { 1 - f } else { f }))
    }
    match (ev.phase, press.val) {
      (Down, _) => {
        press.val = Some((time(ev.x), position(), selection(), false))
        if on_select is None {
          on_seek(time(ev.x))
        }
      }
      (Move | Up, Some((from, held, old, moved))) => {
        let up = ev.phase is Up
        if on_select is Some(_) && (moved || (ev.x - ev.start_x).abs() > 4) {
          press.val = Some((from, held, old, true))
          anchor.val = Some(from)
          select(from, time(ev.x))
        } else if on_select is None || up {
          on_seek(time(ev.x))
        }
        if up {
          press.val = None
        }
      }
      (Cancel, Some((_, held, old, moved))) => {
        press.val = None
        match on_select {
          None => on_seek(held)
          Some(f) => if moved { f(old) }
        }
      }
      _ => ()
    }
  })
  |> ignore
  node
}
