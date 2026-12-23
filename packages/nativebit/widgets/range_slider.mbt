///|
/// The values two thumbs can take: both on the grid `min + k * step` inside `[min, max]`, with
/// at least `distance` between them.
priv struct RangeSpec {
  min : Double
  max : Double
  step : Double
  distance : Double
}

///|
fn RangeSpec::snap(self : RangeSpec, v : Double) -> Double {
  slider_clamp(v, self.min, self.max, self.step)
}

///|
/// The pair as shown: on the grid and in order, whatever the caller's Signal holds.
fn RangeSpec::pair(
  self : RangeSpec,
  value : (Double, Double),
) -> (Double, Double) {
  let a = self.snap(value.0)
  let b = self.snap(value.1)
  if a <= b {
    (a, b)
  } else {
    (b, a)
  }
}

///|
/// Moves one thumb to `v`. It stops at the other thumb, less `distance`, and never pushes it.
/// Without room for the distance the thumb stays.
fn RangeSpec::moved(
  self : RangeSpec,
  pair : (Double, Double),
  high : Bool,
  v : Double,
) -> (Double, Double) {
  let (low_value, high_value) = pair
  if high {
    let least = low_value + self.distance
    // The first grid value at or above `least`; the epsilon is `slider_clamp`'s.
    let least = if self.step > 0.0 {
      self.min + ((least - self.min) / self.step - 1.0e-9).ceil() * self.step
    } else {
      least
    }
    if least > self.snap(self.max) + 1.0e-9 {
      return pair
    }
    let v = self.snap(v)
    (low_value, if v < least { self.snap(least) } else { v })
  } else {
    let most = high_value - self.distance
    if most < self.min {
      return pair
    }
    (slider_clamp(v, self.min, most, self.step), high_value)
  }
}

///|
/// One drag: the thumb it moves, how far from its centre a press on the thumb grabbed it (`None`
/// for a press on the track), and the value of that thumb a cancel puts back.
priv struct RangeDrag {
  high : Bool
  grab : Float?
  origin : Double
}

///|
fn ignore_range(_ : (Double, Double)) -> Unit {

}

///|
/// A slider with two thumbs. `value` holds the lower and the upper value; every change comes back
/// as the next pair through `on_change`, live while dragging.
///
/// - The thumbs never cross and keep at least `min_distance` between them: a thumb that reaches
///   the other one stops there.
/// - A press on the track moves the nearest thumb there and drags it; a press on a thumb drags it
///   from where it was grabbed. A cancel (Esc, Tab, window focus loss) puts that thumb back. The
///   other value of a pair is always the caller's current one, also when that changed meanwhile.
/// - `on_commit` means that the user has finished: a drag was released, or a key moved a thumb. It
///   gets `value` as it is after `on_change`, so a caller that ignored the change hears its own
///   pair.
/// - Each thumb is a Tab stop. Left/Down and Right/Up move it by one `step` (1% of the range when
///   `step <= 0`), Page Down and Page Up by `page_steps` steps, Home and End as far as it goes.
///   Keys are ignored during a drag.
/// - AX: a named group with one slider per thumb.
pub fn Ui::range_slider(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> (Double, Double),
  on_change : ((Double, Double)) -> Unit,
  on_commit~ : ((Double, Double)) -> Unit = ignore_range,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  step~ : Double = 0.0,
  min_distance~ : Double = 0.0,
  page_steps~ : Int32 = 10,
  enabled~ : () -> Bool = always,
  width_pt~ : Float = 220.0,
  format_value~ : (Double) -> String = slider_default_format,
) -> @signal.NodeHandle {
  let spec : RangeSpec = {
    min,
    max: if max > min {
      max
    } else {
      min
    },
    step,
    distance: if min_distance > 0.0 {
      min_distance
    } else {
      0.0
    },
  }
  let pair = () => spec.pair(value())
  let drag : @signal.Signal[RangeDrag?] = sc.signal(None)
  let unit = if step > 0.0 { step } else { (spec.max - min) / 100.0 }
  let fraction = (v : Double) => {
    let range = spec.max - min
    if range > 0.0 {
      Float::from_double((v - min) / range)
    } else {
      0.0
    }
  }
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(width_pt))
    .with_h(Pt(self.metrics.get().control_h())),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  self.driver.set_ax_label(node, label) |> ignore
  let track = (color : (Palette) -> @nb.Color, grow : () -> Float) => {
    let t = self.add_box(sc, node, 0UL)
    t.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(Pt(slider_track_h_pt)),
      flex_grow: grow(),
      flex_shrink: 1.0,
    })
    t.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: color(self.palette.get()),
        radius: @nb.Corners::all(slider_track_h_pt / 2.0),
      })
    })
  }
  let thumb = (high : Bool) => {
    let of_pair = (p : (Double, Double)) => if high { p.1 } else { p.0 }
    let t = self.add_box(
      sc,
      node,
      part_key(key, if high { 0x48494748UL } else { 0x4C4F5720UL }),
    )
    t.bind_layout(() => {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(slider_thumb_pt))
      .with_h(Pt(slider_thumb_pt)),
      flex_shrink: 0.0,
      border_width: if drag.get() is Some(d) && d.high == high && enabled() {
        3.0
      } else {
        2.0
      },
    })
    t.bind_paint(() => {
      let p = self.palette.get()
      let on = enabled()
      Some({
        ..@engine.PaintStyle::default(),
        bg: if on {
          p.bg_surface
        } else {
          p.bg_input
        },
        border_color: if on {
          p.accent
        } else {
          p.border
        },
        radius: @nb.Corners::all(slider_thumb_pt / 2.0),
      })
    })
    t.bind_control_flags(() => control_flags(enabled(), 0U))
    t.bind_style_deltas(() => {
      if enabled() {
        [
          {
            mask: @engine.StateMask::focus_visible(),
            patch: @engine.patch().outline(
              2.0,
              self.palette.get().focus_ring,
              offset_pt=2.0,
            ),
          },
        ]
      } else {
        []
      }
    })
    let part = if high { "maximum" } else { "minimum" }
    let move_to = (v : Double) => {
      if drag.peek() is None {
        let now = pair()
        let next = spec.moved(now, high, v)
        if next != now {
          on_change(next)
          on_commit(pair())
        }
      }
    }
    let by = (steps : Int32) => {
      () => move_to(of_pair(pair()) + steps.to_double() * unit)
    }
    self.bind_ax_slider(
      sc,
      t,
      "\{label} \{part}",
      () => fraction(of_pair(pair())),
      () => format_value(of_pair(pair())),
      n => by(n)(),
      pos => move_to(slider_from_fraction(pos.to_double(), min, spec.max, step)),
      step,
      spec.max - min,
      page_steps,
    )
    self.driver.on_keys(
      t,
      () => {
        if enabled() {
          [
            (@engine.chord_key(0U, @engine.vk_left), by(-1)),
            (@engine.chord_key(0U, @engine.vk_down), by(-1)),
            (@engine.chord_key(0U, @engine.vk_right), by(1)),
            (@engine.chord_key(0U, @engine.vk_up), by(1)),
            (@engine.chord_key(0U, @engine.vk_page_down), by(-page_steps)),
            (@engine.chord_key(0U, @engine.vk_page_up), by(page_steps)),
            (@engine.chord_key(0U, @engine.vk_home), () => move_to(min)),
            (@engine.chord_key(0U, @engine.vk_end), () => move_to(spec.max)),
          ]
        } else {
          []
        }
      },
      repeat=arrow_repeats,
    )
    |> ignore
    t
  }
  track(p => p.border, () => fraction(pair().0))
  let low_thumb = thumb(false)
  track(p => if enabled() { p.accent } else { p.text_disabled }, () => {
    let (a, b) = pair()
    fraction(b) - fraction(a)
  })
  let high_thumb = thumb(true)
  track(p => p.border, () => 1.0 - fraction(pair().1))
  // The thumbs sit side by side at equal values, so each runs along its own span: the lower one
  // leaves a thumb's width free on the right, the upper one on the left.
  let span = (ev : @signal.DragEvent) => ev.rect.w - slider_thumb_pt * 2.0
  let inset = (high : Bool) => {
    if high {
      slider_thumb_pt * 1.5
    } else {
      slider_thumb_pt * 0.5
    }
  }
  let move_to = (d : RangeDrag, v : Double) => {
    let now = pair()
    if v != (if d.high { now.1 } else { now.0 }) {
      let next = spec.moved(now, d.high, v)
      if next != now {
        on_change(next)
      }
    }
  }
  let follow = (ev : @signal.DragEvent, d : RangeDrag) => {
    let width = span(ev)
    guard width > 0.0 else { return }
    // A thumb still where it was grabbed keeps its exact value, not the one its pixel rounds to.
    if d.grab is Some(_) && ev.x == ev.start_x {
      move_to(d, d.origin)
    } else {
      let x = ev.x - d.grab.unwrap_or(0.0) - ev.rect.x - inset(d.high)
      let f = (x / width).to_double()
      move_to(d, slider_from_fraction(f, min, spec.max, step))
    }
  }
  self.driver.on_drag(node, ev => {
    match (ev.phase, drag.peek()) {
      (Down, _) => {
        let now = pair()
        let away = (high : Bool) => {
          let v = if high { now.1 } else { now.0 }
          ev.x - ev.rect.x - inset(high) - fraction(v) * span(ev)
        }
        let (low_away, high_away) = (away(false), away(true))
        let high = high_away.abs() < low_away.abs()
        let off = if high { high_away } else { low_away }
        let d : RangeDrag = {
          high,
          grab: if off.abs() <= slider_thumb_pt / 2.0 {
            Some(off)
          } else {
            None
          },
          origin: if high {
            now.1
          } else {
            now.0
          },
        }
        drag.set(Some(d))
        self.driver.focus_id((if high { high_thumb } else { low_thumb }).id())
        |> ignore
        follow(ev, d)
      }
      (Move, Some(d)) => follow(ev, d)
      (Up, Some(d)) => {
        follow(ev, d)
        drag.set(None)
        on_commit(pair())
      }
      (Cancel, Some(d)) => {
        drag.set(None)
        move_to(d, d.origin)
      }
      (_, None) => ()
    }
  })
  |> ignore
  node
}
