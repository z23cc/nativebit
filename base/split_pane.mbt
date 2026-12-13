///|
/// Controlled horizontal split pane: `start | divider | end`.
/// The app owns `SplitPaneModel` and feeds every `SplitPaneEvent` through `split_pane_update`
/// with the same bounds it passes to `split_pane_view`. `size_pt` is the start pane width.
///
/// - Pointer: dragging the divider resizes by the pointer's x delta since the drag started,
///   clamped to `[min_pt, max_pt]`. Releasing commits; a pointer cancel reverts.
/// - Keyboard on the focused divider: Left/Right step `step_pt`, PageDown/PageUp step `page_pt`,
///   Home/End jump to `min_pt`/`max_pt`. Esc during a drag is consumed by the runtime, which
///   cancels the drag (reverting the size); outside a drag Esc reaches enclosing layers.
/// - AX: there is no splitter role and no value channel outside ComboBox, so the divider is a
///   focusable `Group` whose label carries the size (for example "Resize, 240 pt").
/// - `disabled=true`: the divider is not focusable and binds neither keys nor drag; a drag in
///   flight is cancelled by the runtime.
/// - Pane content keeps its own height; give it `flex_grow(1.0)` to fill the pane.

///|
#derive(Eq, Debug)
pub(all) struct SplitPaneModel {
  size_pt : Float
  /// Size when the current drag started; `None` when no drag is active.
  drag_origin_pt : Float?
}

///|
pub fn SplitPaneModel::new(size_pt : Float) -> SplitPaneModel {
  { size_pt, drag_origin_pt: None, }
}

///|
#derive(Eq, Debug)
pub(all) enum SplitPaneEvent {
  DragStart
  /// Pointer x delta in points since `DragStart`.
  DragMove(Float)
  DragEnd(Float)
  DragCancel
  Step(Int32)
  Page(Int32)
  /// `false` jumps to `min_pt`, `true` to `max_pt`.
  Edge(Bool)
}

///|
#derive(Eq, Debug)
pub(all) enum SplitPaneOutcome {
  Idle
  /// Live size change during a drag or a drag revert.
  Changed(Float)
  /// Settled size after a drag release or a keyboard step.
  Committed(Float)
}

///|
fn split_clamp(v : Float, min_pt : Float, max_pt : Float) -> Float {
  let hi = if max_pt > min_pt { max_pt } else { min_pt }
  if v != v || v < min_pt {
    min_pt
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn split_settle(
  model : SplitPaneModel,
  next : Float,
) -> (SplitPaneModel, SplitPaneOutcome) {
  if next == model.size_pt {
    (model, Idle)
  } else {
    ({ ..model, size_pt: next, }, Committed(next))
  }
}

///|
/// Apply `event`. Keyboard events are ignored during a drag; drag events without a matching
/// `DragStart` (for example after a cancel) are ignored.
pub fn split_pane_update(
  model : SplitPaneModel,
  event : SplitPaneEvent,
  min_pt~ : Float = 0.0,
  max_pt~ : Float,
  step_pt~ : Float = 8.0,
  page_pt~ : Float = 64.0,
) -> (SplitPaneModel, SplitPaneOutcome) {
  let clamp = fn(v : Float) { split_clamp(v, min_pt, max_pt) }
  match (event, model.drag_origin_pt) {
    (DragStart, _) => {
      let origin = clamp(model.size_pt)
      let next = { size_pt: origin, drag_origin_pt: Some(origin), }
      (next, if origin == model.size_pt { Idle } else { Changed(origin) })
    }
    (DragMove(dx), Some(origin)) => {
      let next = clamp(origin + dx)
      if next == model.size_pt {
        (model, Idle)
      } else {
        ({ ..model, size_pt: next, }, Changed(next))
      }
    }
    (DragEnd(dx), Some(origin)) => {
      let next = clamp(origin + dx)
      ({ size_pt: next, drag_origin_pt: None, }, Committed(next))
    }
    (DragCancel, Some(origin)) =>
      (
        { size_pt: origin, drag_origin_pt: None, },
        if origin == model.size_pt {
          Idle
        } else {
          Changed(origin)
        },
      )
    (DragMove(_) | DragEnd(_) | DragCancel, None) => (model, Idle)
    (Step(_) | Page(_) | Edge(_), Some(_)) => (model, Idle)
    (Step(n), None) =>
      split_settle(model, clamp(model.size_pt + Float::from_int(n) * step_pt))
    (Page(n), None) =>
      split_settle(model, clamp(model.size_pt + Float::from_int(n) * page_pt))
    (Edge(to_max), None) =>
      split_settle(model, if to_max { clamp(max_pt) } else { min_pt })
  }
}

///|
let split_cmd_left : UInt32 = 1U

///|
let split_cmd_right : UInt32 = 2U

///|
let split_cmd_page_down : UInt32 = 3U

///|
let split_cmd_page_up : UInt32 = 4U

///|
let split_cmd_home : UInt32 = 5U

///|
let split_cmd_end : UInt32 = 6U

///|
fn split_bindings() -> Array[(UInt32, UInt32)] {
  [
    (@engine.chord_key(0U, @engine.vk_left), split_cmd_left),
    (@engine.chord_key(0U, @engine.vk_right), split_cmd_right),
    (@engine.chord_key(0U, @engine.vk_page_down), split_cmd_page_down),
    (@engine.chord_key(0U, @engine.vk_page_up), split_cmd_page_up),
    (@engine.chord_key(0U, @engine.vk_home), split_cmd_home),
    (@engine.chord_key(0U, @engine.vk_end), split_cmd_end),
  ]
}

///|
fn split_command(cmd : UInt32) -> SplitPaneEvent {
  if cmd == split_cmd_left {
    Step(-1)
  } else if cmd == split_cmd_right {
    Step(1)
  } else if cmd == split_cmd_page_down {
    Page(-1)
  } else if cmd == split_cmd_page_up {
    Page(1)
  } else if cmd == split_cmd_home {
    Edge(false)
  } else {
    Edge(true)
  }
}

///|
fn split_drag_event(ev : @element.DragEvent) -> SplitPaneEvent {
  let dx = ev.x_pt - ev.start_x_pt
  match ev.phase {
    Down => DragStart
    Move => DragMove(dx)
    Up => DragEnd(dx)
    Cancel => DragCancel
  }
}

///|
fn split_part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let mixed = (key ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// Render the split pane. `key` must be non-zero and unique within the view; the divider owns
/// `key` itself so focus survives re-renders.
pub fn[Msg] split_pane_view(
  model : SplitPaneModel,
  lift : (SplitPaneEvent) -> Msg,
  start : @element.Element[Msg],
  end : @element.Element[Msg],
  theme : Theme,
  key : UInt64,
  min_pt~ : Float = 0.0,
  max_pt~ : Float,
  label~ : String = "Resize",
  disabled~ : Bool = false,
  handle_pt~ : Float = 6.0,
) -> @element.Element[Msg] {
  let size = split_clamp(model.size_pt, min_pt, max_pt)
  let dragging = model.drag_origin_pt is Some(_) && !disabled
  let line = if disabled {
    theme.border
  } else if dragging {
    theme.accent
  } else {
    theme.text_muted
  }
  let handle = @element.div()
    .key(key)
    .ax(role=Group, label="\{label}, \{(size + 0.5).to_int()} pt")
    .row()
    .w_pt(handle_pt)
    .flex_shrink(0.0)
    .justify_content(Center)
    .child(@element.div().w_pt(1.0).bg(line).ax_hidden())
  let handle = if disabled {
    handle.disabled()
  } else {
    let h = handle
      .focusable()
      .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
      .keymap(split_bindings(), fn(cmd) { lift(split_command(cmd)) })
      .on_drag(fn(ev) { lift(split_drag_event(ev)) })
    if dragging {
      h.bg(theme.bg_active)
    } else {
      // State patches resolve first-match per property, so Active must precede Hover.
      h.active_bg(theme.bg_active).hover_bg(theme.bg_hover)
    }
  }
  @element.div()
  .key(split_part_key(key, 0x53504C5F524F4F54UL))
  .row()
  .children([
    @element.div()
    .key(split_part_key(key, 0x53504C5F53544152UL))
    .col()
    .w_pt(size)
    .flex_shrink(0.0)
    .overflow(Clip)
    .child(start),
    handle,
    @element.div()
    .key(split_part_key(key, 0x53504C5F454E4421UL))
    .col()
    .flex_grow(1.0)
    .flex_shrink(1.0)
    .overflow(Clip)
    .child(end),
  ])
}
