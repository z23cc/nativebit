///|
/// Controlled horizontal slider. The app owns `SliderModel` and feeds every `SliderEvent`
/// through `slider_update` with the same `min` / `max` / `step` it passes to `slider_view`.
///
/// - Pointer: pressing anywhere on the slider jumps to that point and drags from there;
///   releasing commits and a pointer cancel reverts to the value before the press.
/// - Keyboard on the focused slider: Left/Down and Right/Up step by one `step` (1% of the range
///   when `step <= 0`), PageDown/PageUp by `page_steps` steps, Home/End jump to the
///   lowest/highest value.
///   Esc during a drag is consumed by the runtime, which cancels the drag (reverting the
///   value); outside a drag Esc reaches enclosing layers.
/// - Values snap to `min + k * step` when `step > 0` and always stay within `[min, max]`; an
///   off-grid `max` is not reachable, so the highest value is the last grid point below it.
/// - AX: there is no slider role and no value channel outside ComboBox, so the slider is a
///   focusable `Group` whose label carries the value (for example "Volume, 42").
/// - `disabled=true`: not focusable and binds neither keys nor drag; a drag in flight is
///   cancelled by the runtime.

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
let slider_cmd_dec : UInt32 = 1U

///|
let slider_cmd_inc : UInt32 = 2U

///|
let slider_cmd_page_dec : UInt32 = 3U

///|
let slider_cmd_page_inc : UInt32 = 4U

///|
let slider_cmd_home : UInt32 = 5U

///|
let slider_cmd_end : UInt32 = 6U

///|
fn slider_bindings() -> Array[(UInt32, UInt32)] {
  [
    (@engine.chord_key(0U, @engine.vk_left), slider_cmd_dec),
    (@engine.chord_key(0U, @engine.vk_down), slider_cmd_dec),
    (@engine.chord_key(0U, @engine.vk_right), slider_cmd_inc),
    (@engine.chord_key(0U, @engine.vk_up), slider_cmd_inc),
    (@engine.chord_key(0U, @engine.vk_page_down), slider_cmd_page_dec),
    (@engine.chord_key(0U, @engine.vk_page_up), slider_cmd_page_inc),
    (@engine.chord_key(0U, @engine.vk_home), slider_cmd_home),
    (@engine.chord_key(0U, @engine.vk_end), slider_cmd_end),
  ]
}

///|
fn slider_command(cmd : UInt32) -> SliderEvent {
  if cmd == slider_cmd_dec {
    Step(-1)
  } else if cmd == slider_cmd_inc {
    Step(1)
  } else if cmd == slider_cmd_page_dec {
    Page(-1)
  } else if cmd == slider_cmd_page_inc {
    Page(1)
  } else if cmd == slider_cmd_home {
    Edge(false)
  } else {
    Edge(true)
  }
}

///|
let slider_thumb_pt : Float = 16.0

///|
let slider_track_h_pt : Float = 4.0

///|
/// Thumb centre travels across `rect.w - thumb`, so map the pointer onto that span.
fn slider_fraction(ev : @element.DragEvent) -> Double {
  let span = ev.rect.w - slider_thumb_pt
  if span <= 0.0 {
    return 0.0
  }
  let f = (ev.x_pt - ev.rect.x - slider_thumb_pt / 2.0) / span
  f.to_double()
}

///|
fn slider_drag_event(ev : @element.DragEvent) -> SliderEvent {
  match ev.phase {
    Down => DragStart(slider_fraction(ev))
    Move => DragMove(slider_fraction(ev))
    Up => DragEnd(slider_fraction(ev))
    Cancel => DragCancel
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
/// Render the slider. `key` must be non-zero and unique within the view.
pub fn[Msg] slider_view(
  model : SliderModel,
  lift : (SliderEvent) -> Msg,
  label : String,
  theme : Theme,
  key : UInt64,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  step~ : Double = 0.0,
  disabled~ : Bool = false,
  width_pt~ : Float = 160.0,
  format_value~ : (Double) -> String = slider_default_format,
) -> @element.Element[Msg] {
  let value = slider_clamp(model.value, min, max, step)
  let range = max - min
  let frac = if range > 0.0 { (value - min) / range } else { 0.0 }
  let frac = Float::from_double(frac)
  let dragging = model.drag_origin is Some(_) && !disabled
  let (fill, rest, thumb, thumb_border) = if disabled {
    (theme.text_disabled, theme.border, theme.bg_input, theme.border)
  } else {
    (theme.accent, theme.border, theme.bg_surface, theme.accent)
  }
  let track = fn(color : @nb.Color, grow : Float) -> @element.Element[Msg] {
    @element.div()
    .h_pt(slider_track_h_pt)
    .flex_grow(grow)
    .flex_shrink(1.0)
    .radius(slider_track_h_pt / 2.0)
    .bg(color)
  }
  let el = @element.div()
    .key(key)
    .ax(role=Group, label="\{label}, \{format_value(value)}")
    .row()
    .w_pt(width_pt)
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .align_items(Center)
    .radius(theme.radius_pt)
    .children([
      track(fill, frac),
      @element.div()
      .w_pt(slider_thumb_pt)
      .h_pt(slider_thumb_pt)
      .flex_shrink(0.0)
      .radius(slider_thumb_pt / 2.0)
      .bg(thumb)
      .border(if dragging { 3.0 } else { 2.0 }, thumb_border),
      track(rest, 1.0 - frac),
    ])
  if disabled {
    return el.disabled()
  }
  el
  .focusable()
  .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
  .keymap(slider_bindings(), fn(cmd) { lift(slider_command(cmd)) })
  .on_drag(fn(ev) { lift(slider_drag_event(ev)) })
}
