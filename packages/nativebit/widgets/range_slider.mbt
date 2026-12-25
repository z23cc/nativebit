///|
/// The values two thumbs can take: both on the grid `min + k * step` inside `[min, max]`, with
/// at least `distance` between them.
priv struct RangeSpec {
  min : Double
  max : Double
  step : Double
  distance : Double
  scale : SliderScale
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
  bounds : (Double, Double),
  high : Bool,
  v : Double,
) -> (Double, Double) {
  let (low_value, high_value) = pair
  let (lo, hi) = bounds
  if high {
    let least = lo + self.distance
    if least > (self.scale.decode)(self.max) {
      return pair
    }
    let least = (self.scale.encode)(least)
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
    let most = hi - self.distance
    if most < (self.scale.decode)(self.min) {
      return pair
    }
    let most = (self.scale.encode)(most)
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
  haptics~ : Bool = false,
  enabled~ : () -> Bool = always,
  vertical~ : Bool = false,
  logarithmic~ : Bool = false,
  width_pt~ : Float = 220.0,
  format_value~ : (Double) -> String = slider_default_format,
  thumb? : (@signal.Scope, @signal.NodeHandle, Int32) -> Unit,
) -> @signal.NodeHandle {
  let scale = slider_scale(min, max, step, logarithmic)
  let enabled = () => scale.valid && enabled()
  let original = value
  let bounds = () => {
    let (a, b) = original()
    let a = slider_clamp(a, min, max, 0.0)
    let b = slider_clamp(b, min, max, 0.0)
    (a.min(b), a.max(b))
  }
  let (min, max, step) = (scale.min, scale.max, scale.step)
  let value = () => {
    let p = original()
    ((scale.encode)(p.0), (scale.encode)(p.1))
  }
  // Only the moving thumb crosses back from log coordinates.
  let change = (p : (Double, Double), high : Bool) => {
    if !logarithmic {
      return on_change(p)
    }
    let (lo, hi) = bounds()
    on_change(
      if high {
        (lo, (scale.decode)(p.1))
      } else {
        ((scale.decode)(p.0), hi)
      },
    )
  }
  let on_commit = (p : (Double, Double)) => {
    on_commit(if logarithmic { original() } else { p })
  }
  let spec : RangeSpec = {
    scale,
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
  let moved = (now : (Double, Double), high : Bool, v : Double) => {
    spec.moved(now, if logarithmic { bounds() } else { now }, high, v)
  }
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
    slider_layout(vertical, width_pt, self.metrics.get().control_h())
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  self.driver.set_ax_label(node, label) |> ignore
  let track = self.slider_track(sc, node, vertical)
  let make_thumb = (high : Bool) => {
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
      direction: Row,
      align_items: Center,
      justify_content: Center,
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
    if thumb is Some(build) {
      let slot = self.add_box(sc, t, 0UL, layout={
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
        direction: Row,
        align_items: Center,
        justify_content: Center,
      })
      self.driver.set_ax_hidden(slot, true) |> ignore
      build(sc, slot, if high { 1 } else { 0 })
    }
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
    let move_to = (v : Double) => {
      if drag.peek() is None {
        let now = pair()
        let next = moved(now, high, v)
        if next != now {
          change(next, high)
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
      () => {
        if high {
          self.word(Maximum(label), "\{label} maximum")
        } else {
          self.word(Minimum(label), "\{label} minimum")
        }
      },
      () => fraction(of_pair(pair())),
      () => format_value((scale.decode)(of_pair(pair()))),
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
            (
              @engine.chord_key(0U, self.inline_arrow(sc, false, vertical)),
              by(-1),
            ),
            (@engine.chord_key(0U, @engine.vk_down), by(-1)),
            (
              @engine.chord_key(0U, self.inline_arrow(sc, true, vertical)),
              by(1),
            ),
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
  let first = () => fraction(pair().0)
  let last : () -> Float = () => 1.0 - fraction(pair().1)
  track(p => p.border, if vertical { last } else { first })
  let start_thumb = make_thumb(vertical)
  track(p => if enabled() { p.accent } else { p.text_disabled }, () => {
    let (a, b) = pair()
    fraction(b) - fraction(a)
  })
  let end_thumb = make_thumb(!vertical)
  let (low_thumb, high_thumb) = if vertical {
    (end_thumb, start_thumb)
  } else {
    (start_thumb, end_thumb)
  }
  track(p => p.border, if vertical { first } else { last })
  // The thumbs sit side by side at equal values, so each runs along its own span: the lower one
  // leaves a thumb's width free on the right, the upper one on the left.
  let offset = (ev : @signal.DragEvent) => {
    let (x, length) = track_axis(ev, vertical)
    if vertical || self.driver.direction(sc) is Rtl {
      length - x
    } else {
      x
    }
  }
  let span = (ev : @signal.DragEvent) => {
    track_axis(ev, vertical).1 - slider_thumb_pt * 2.0
  }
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
      let next = moved(now, d.high, v)
      if next != now {
        if haptics && step > 0 {
          self.driver.haptic(LevelChange) |> ignore
        }
        change(next, d.high)
      }
    }
  }
  let follow = (ev : @signal.DragEvent, d : RangeDrag) => {
    let width = span(ev)
    guard width > 0.0 else { return }
    // A thumb still where it was grabbed keeps its exact value, not the one its pixel rounds to.
    if d.grab is Some(_) &&
      (if vertical { ev.y == ev.start_y } else { ev.x == ev.start_x }) {
      move_to(d, d.origin)
    } else {
      let x = offset(ev) - d.grab.unwrap_or(0.0) - inset(d.high)
      let f = (x / width).to_double()
      move_to(d, slider_from_fraction(f, min, spec.max, step))
    }
  }
  self.driver.on_drag(node, touch_x=!vertical, touch_y=vertical, ev => {
    match (ev.phase, drag.peek()) {
      (Down, _) => {
        let now = pair()
        let away = (high : Bool) => {
          let v = if high { now.1 } else { now.0 }
          offset(ev) - inset(high) - fraction(v) * span(ev)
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
