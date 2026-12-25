///|
/// Controlled slider: the value lives in the caller's Signal and every change comes
/// back through `on_change` (live while dragging, settled after a release or key step) and
/// `on_commit` (settled only).
///
/// - Pointer: pressing anywhere jumps to that point and drags from there; a release commits and
///   a cancel (Esc, window focus loss) reverts to the value before the press.
/// - Keyboard: Left/Down and Right/Up step by one `step` (1% of the range when `step <= 0`),
///   PageDown/PageUp by `page_steps` steps, Home/End jump to the ends. Keys are ignored during a
///   drag.
/// - Values snap to `min + k * step` and stay within `[min, max]`.
/// - AX: an adjustable slider with separate name and formatted value.

///|
#derive(Eq, Debug)
pub(all) struct SliderModel {
  value : Double
  /// Value when the current drag started; `None` when no drag is active.
  drag_origin : Double?
}

///|
pub fn SliderModel::new(value : Double) -> SliderModel {
  { value, drag_origin: None, }
}

///|
#derive(Eq, Debug)
pub(all) enum SliderEvent {
  /// Pointer position as a fraction `0.0..=1.0` of the track.
  DragStart(Double)
  DragMove(Double)
  DragEnd(Double)
  DragCancel
  Step(Int32)
  Page(Int32)
  /// `false` jumps to `min`, `true` to the highest value (see the grid rule above).
  Edge(Bool)
}

///|
#derive(Eq, Debug)
pub(all) enum SliderOutcome {
  Idle
  /// Live value change during a drag or a drag revert.
  Changed(Double)
  /// Settled value after a drag release or a keyboard step.
  Committed(Double)
}

///|
fn slider_clamp(
  v : Double,
  min : Double,
  max : Double,
  step : Double,
) -> Double {
  let top = if max > min { max } else { min }
  // With a step, the top is the last grid value at or below `max`, so drags and End agree.
  // The epsilon keeps `1.0 / 0.1 == 9.999…` from losing the last grid point, and the cap
  // keeps `3 * 0.1 == 0.30000000000000004` from overshooting `max`.
  let hi = if step > 0.0 {
    let grid = min + ((top - min) / step + 1.0e-9).floor() * step
    if grid > top {
      top
    } else {
      grid
    }
  } else {
    top
  }
  let v = if v.is_nan() { min } else { v }
  let v = if step > 0.0 { min + ((v - min) / step).round() * step } else { v }
  if v < min {
    min
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn slider_from_fraction(
  f : Double,
  min : Double,
  max : Double,
  step : Double,
) -> Double {
  let f = if f.is_nan() || f < 0.0 { 0.0 } else if f > 1.0 { 1.0 } else { f }
  slider_clamp(min + f * (max - min), min, max, step)
}

///|
fn slider_settle(
  model : SliderModel,
  next : Double,
) -> (SliderModel, SliderOutcome) {
  if next == model.value {
    (model, Idle)
  } else {
    ({ ..model, value: next, }, Committed(next))
  }
}

///|
fn slider_live(
  model : SliderModel,
  next : Double,
) -> (SliderModel, SliderOutcome) {
  if next == model.value {
    (model, Idle)
  } else {
    ({ ..model, value: next, }, Changed(next))
  }
}

///|
/// Apply `event`. Keyboard events are ignored during a drag; drag events without a matching
/// `DragStart` (for example after a cancel) are ignored.
pub fn slider_update(
  model : SliderModel,
  event : SliderEvent,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  step~ : Double = 0.0,
  page_steps~ : Int32 = 10,
) -> (SliderModel, SliderOutcome) {
  let unit = if step > 0.0 { step } else { (max - min) / 100.0 }
  let from_fraction = fn(f) { slider_from_fraction(f, min, max, step) }
  let clamp = fn(v) { slider_clamp(v, min, max, step) }
  match (event, model.drag_origin) {
    (DragStart(f), _) => {
      // Revert target is the pre-press value; the press itself may jump.
      let next = from_fraction(f)
      let outcome : SliderOutcome = if next == model.value {
        Idle
      } else {
        Changed(next)
      }
      ({ value: next, drag_origin: Some(clamp(model.value)), }, outcome)
    }
    (DragMove(f), Some(_)) => slider_live(model, from_fraction(f))
    (DragEnd(f), Some(_)) => {
      let next = from_fraction(f)
      ({ value: next, drag_origin: None, }, Committed(next))
    }
    (DragCancel, Some(origin)) =>
      (
        { value: origin, drag_origin: None, },
        if origin == model.value {
          Idle
        } else {
          Changed(origin)
        },
      )
    (DragMove(_) | DragEnd(_) | DragCancel, None) => (model, Idle)
    (Step(_) | Page(_) | Edge(_), Some(_)) => (model, Idle)
    (Step(n), None) =>
      slider_settle(model, clamp(clamp(model.value) + n.to_double() * unit))
    (Page(n), None) =>
      slider_settle(
        model,
        clamp(clamp(model.value) + (n * page_steps).to_double() * unit),
      )
    (Edge(to_max), None) =>
      slider_settle(model, if to_max { clamp(max) } else { min })
  }
}

///|
let slider_thumb_pt : Float = 16.0

///|
let slider_track_h_pt : Float = 4.0

///|
fn track_axis(ev : @signal.DragEvent, vertical : Bool) -> (Float, Float) {
  if vertical {
    (ev.y - ev.rect.y, ev.rect.h)
  } else {
    (ev.x - ev.rect.x, ev.rect.w)
  }
}

///|
fn slider_fraction(ev : @signal.DragEvent, vertical : Bool) -> Double {
  let (offset, length) = track_axis(ev, vertical)
  let f = ((offset - slider_thumb_pt / 2.0) / (length - slider_thumb_pt).max(1)).to_double()
  if vertical {
    1.0 - f
  } else {
    f
  }
}

///|
fn slider_layout(
  vertical : Bool,
  length : Float,
  thickness : Float,
) -> @engine.LayoutStyle {
  let (width, height) = if vertical {
    (thickness, length)
  } else {
    (length, thickness)
  }
  {
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
    direction: if vertical {
      Column
    } else {
      Row
    },
    align_items: Center,
    flex_shrink: 0.0,
  }
}

///|
priv struct SliderScale {
  min : Double
  max : Double
  step : Double
  valid : Bool
  encode : (Double) -> Double
  decode : (Double) -> Double
}

///|
/// Reuse the linear grid and event model in normalized log space.
fn slider_scale(
  min : Double,
  max : Double,
  step : Double,
  logarithmic : Bool,
) -> SliderScale {
  let step = if step.is_finite() && step > 0 { step } else { 0.0 }
  if !min.is_finite() ||
    !max.is_finite() ||
    (if logarithmic {
      min <= 0 || max <= min || @math.ln(max) <= @math.ln(min)
    } else {
      !(max - min).is_finite()
    }) {
    return {
      min: 0,
      max: 0,
      step: 0,
      valid: false,
      encode: _ => 0,
      decode: _ => 0,
    }
  }
  if !logarithmic {
    return { min, max, step, valid: true, encode: v => v, decode: v => v, }
  }
  let base = @math.ln(min)
  let span = @math.ln(max) - base
  {
    min: 0,
    max: 1,
    step,
    valid: true,
    encode: v => {
      if v.is_nan() || v <= min {
        0
      } else if v >= max {
        1
      } else {
        (@math.ln(v) - base) / span
      }
    },
    decode: x => {
      if x <= 0 {
        min
      } else if x >= 1 {
        max
      } else {
        let v = @math.exp(base + x * span)
        // Remove log/exp roundoff at grid points without rounding the bounds.
        let factor = @math.pow(10.0, 11.0 - @math.log10(v).floor())
        let rounded = if factor.is_finite() {
          (v * factor).round() / factor
        } else {
          v
        }
        rounded.clamp(min~, max~)
      }
    },
  }
}

///|
fn slider_default_format(v : Double) -> String {
  let r = (v * 100.0).round() / 100.0
  if r == r.round() {
    r.to_int64().to_string()
  } else {
    r.to_string()
  }
}

///|
fn ignore_value(_ : Double) -> Unit {

}

///|
/// With stretch, take the remaining space along the slider's axis.
/// buffered gives the end of the secondary track as a fraction of its length.
pub fn Ui::slider(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Double,
  on_change : (Double) -> Unit,
  on_commit~ : (Double) -> Unit = ignore_value,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  step~ : Double = 0.0,
  page_steps~ : Int32 = 10,
  haptics~ : Bool = false,
  enabled~ : () -> Bool = always,
  vertical~ : Bool = false,
  logarithmic~ : Bool = false,
  width_pt~ : Float = 160.0,
  stretch~ : Bool = false,
  buffered? : () -> Double,
  format_value~ : (Double) -> String = slider_default_format,
  thumb? : (@signal.Scope, @signal.NodeHandle, Int32) -> Unit,
) -> @signal.NodeHandle {
  let scale = slider_scale(min, max, step, logarithmic)
  let (min, max, step) = (scale.min, scale.max, scale.step)
  let enabled = () => scale.valid && enabled()
  let value = () => (scale.encode)(value())
  let on_change = (x : Double) => on_change((scale.decode)(x))
  let on_commit = (x : Double) => on_commit((scale.decode)(x))
  let origin : @signal.Signal[Double?] = sc.signal(None)
  let commit = (v : Double) => {
    on_change(v)
    on_commit(v)
  }
  let apply = (event : SliderEvent) => {
    let model : SliderModel = { value: value(), drag_origin: origin.peek(), }
    let (next, outcome) = slider_update(
      model,
      event,
      min~,
      max~,
      step~,
      page_steps~,
    )
    if haptics &&
      step > 0 &&
      event is (DragStart(_) | DragMove(_) | DragEnd(_)) &&
      model.value != next.value {
      self.driver.haptic(LevelChange) |> ignore
    }
    origin.set_if_changed(next.drag_origin) |> ignore
    match outcome {
      Idle => ()
      Changed(v) => on_change(v)
      Committed(v) => commit(v)
    }
  }
  let dragging = () => origin.get() is Some(_) && enabled()
  let fraction = () => {
    let v = slider_clamp(value(), min, max, step)
    let range = max - min
    if range > 0.0 {
      Float::from_double((v - min) / range)
    } else {
      0.0
    }
  }
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let l = slider_layout(
      vertical,
      if stretch {
        0.0F
      } else {
        width_pt
      },
      self.metrics.get().control_h(),
    )
    if stretch {
      { ..l, flex_grow: 1, }
    } else {
      l
    }
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  node.bind_style_deltas(() => {
    if enabled() {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(
            2.0,
            self.palette.get().focus_ring,
            offset_pt=0.0,
          ),
        },
      ]
    } else {
      []
    }
  })
  let track = self.slider_track(sc, node, vertical)
  let filled = () => {
    track(p => if enabled() { p.accent } else { p.text_disabled }, fraction)
  }
  let empty = () => {
    guard buffered is Some(read) else {
      track(p => p.border, () => 1.0 - fraction())
      return
    }
    let end = () => {
      fraction().max(Float::from_double(slider_clamp(read(), 0, 1, 0)))
    }
    let rest = () => track(p => p.border, () => 1.0 - end())
    if vertical {
      rest()
    }
    track(p => p.text_muted, () => end() - fraction())
    if !vertical {
      rest()
    }
  }
  if vertical {
    empty()
  } else {
    filled()
  }
  let thumb_node = self.add_box(sc, node, 0UL)
  thumb_node.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(slider_thumb_pt))
    .with_h(Pt(slider_thumb_pt)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    border_width: if dragging() {
      3.0
    } else {
      2.0
    },
  })
  thumb_node.bind_paint(() => {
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
    let slot = self.add_box(sc, thumb_node, 0UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
    })
    self.driver.set_ax_hidden(slot, true) |> ignore
    build(sc, slot, 0)
  }
  if vertical {
    filled()
  } else {
    empty()
  }
  self.bind_ax_slider(
    sc,
    node,
    () => label,
    fraction,
    () => format_value((scale.decode)(slider_clamp(value(), min, max, step))),
    n => apply(Step(n)),
    pos => {
      let v = slider_from_fraction(pos.to_double(), min, max, step)
      if origin.peek() is None && v != value() {
        commit(v)
      }
    },
    step,
    max - min,
    page_steps,
  )
  self.driver.on_keys(node, () => {
    if enabled() {
      [
        (
          @engine.chord_key(0U, self.inline_arrow(sc, false, vertical)),
          () => apply(Step(-1)),
        ),
        (@engine.chord_key(0U, @engine.vk_down), () => apply(Step(-1))),
        (
          @engine.chord_key(0U, self.inline_arrow(sc, true, vertical)),
          () => apply(Step(1)),
        ),
        (@engine.chord_key(0U, @engine.vk_up), () => apply(Step(1))),
        (@engine.chord_key(0U, @engine.vk_page_down), () => apply(Page(-1))),
        (@engine.chord_key(0U, @engine.vk_page_up), () => apply(Page(1))),
        (@engine.chord_key(0U, @engine.vk_home), () => apply(Edge(false))),
        (@engine.chord_key(0U, @engine.vk_end), () => apply(Edge(true))),
      ]
    } else {
      []
    }
  })
  |> ignore
  self.driver.on_drag(node, touch_x=!vertical, touch_y=vertical, ev => {
    let fraction = () => {
      let f = slider_fraction(ev, vertical)
      if !vertical && self.driver.direction(sc) is Rtl {
        1.0 - f
      } else {
        f
      }
    }
    match ev.phase {
      Down => apply(DragStart(fraction()))
      Move => apply(DragMove(fraction()))
      Up => apply(DragEnd(fraction()))
      Cancel => apply(DragCancel)
    }
  })
  |> ignore
  node
}

///|
fn Ui::bind_ax_slider(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  label : () -> String,
  position : () -> Float,
  text : () -> String,
  by : (Int32) -> Unit,
  set : (Float) -> Unit,
  step : Double,
  span : Double,
  pages : Int32,
) -> Unit {
  sc.effect(() => {
    self.driver.set_ax_label(node, label()) |> ignore
    self.driver.set_ax_role(node, Some(Slider(position()))) |> ignore
    self.driver.set_ax_value(node, text()) |> ignore
  })
  let small = if span <= 0.0 {
    0.0
  } else if step > 0.0 {
    step / span
  } else {
    0.01
  }
  self.driver.on_ax_step(
    node,
    by,
    small=Float::from_double(small),
    large=Float::from_double(small * pages.to_double()),
  )
  |> ignore
  self.driver.on_ax_set_range(node, set) |> ignore
}

///|
fn Ui::slider_track(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  vertical : Bool,
) -> ((Palette) -> @nb.Color, () -> Float) -> Unit {
  (color : (Palette) -> @nb.Color, grow : () -> Float) => {
    let t = self.add_box(sc, node, 0UL)
    t.bind_layout(() => {
      ..(if vertical {
        @engine.LayoutStyle::default().with_w(Pt(slider_track_h_pt))
      } else {
        @engine.LayoutStyle::default().with_h(Pt(slider_track_h_pt))
      }),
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
}
