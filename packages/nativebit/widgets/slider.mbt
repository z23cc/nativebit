///|
/// Controlled horizontal slider: the value lives in the caller's Signal and every change comes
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
fn slider_fraction(ev : @signal.DragEvent) -> Double {
  let span = ev.rect.w - slider_thumb_pt
  if span <= 0.0 {
    return 0.0
  }
  ((ev.x - ev.rect.x - slider_thumb_pt / 2.0) / span).to_double()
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
  enabled~ : () -> Bool = always,
  width_pt~ : Float = 160.0,
  format_value~ : (Double) -> String = slider_default_format,
) -> @signal.NodeHandle {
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
    ..@engine.LayoutStyle::default()
    .with_w(Pt(width_pt))
    .with_h(Pt(self.metrics.get().control_h())),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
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
  track(p => if enabled() { p.accent } else { p.text_disabled }, fraction)
  let thumb = self.add_box(sc, node, 0UL)
  thumb.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(slider_thumb_pt))
    .with_h(Pt(slider_thumb_pt)),
    flex_shrink: 0.0,
    border_width: if dragging() {
      3.0
    } else {
      2.0
    },
  })
  thumb.bind_paint(() => {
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
  track(p => p.border, () => 1.0 - fraction())
  self.bind_ax_slider(
    sc,
    node,
    label,
    fraction,
    () => format_value(slider_clamp(value(), min, max, step)),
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
        (@engine.chord_key(0U, @engine.vk_left), () => apply(Step(-1))),
        (@engine.chord_key(0U, @engine.vk_down), () => apply(Step(-1))),
        (@engine.chord_key(0U, @engine.vk_right), () => apply(Step(1))),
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
  self.driver.on_drag(node, ev => {
    match ev.phase {
      Down => apply(DragStart(slider_fraction(ev)))
      Move => apply(DragMove(slider_fraction(ev)))
      Up => apply(DragEnd(slider_fraction(ev)))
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
  label : String,
  position : () -> Float,
  text : () -> String,
  by : (Int32) -> Unit,
  set : (Float) -> Unit,
  step : Double,
  span : Double,
  pages : Int32,
) -> Unit {
  self.driver.set_ax_label(node, label) |> ignore
  sc.effect(() => {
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
