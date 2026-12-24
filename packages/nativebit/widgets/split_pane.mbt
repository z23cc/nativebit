///|
/// Controlled horizontal split pane: `start | divider | end`. The start pane's width lives in the
/// caller's Signal and every change comes back through `on_resize`.
///
/// - Pointer: dragging the divider resizes by the pointer's x delta since the press, clamped to
///   `[min_pt, max_pt]`; a release commits and a cancel (Esc, focus loss) reverts.
/// - Keyboard on the focused divider: Left/Right step `step_pt`, PageDown/PageUp `page_pt`,
///   Home/End jump to the ends. Keys are ignored during a drag.
/// - AX: the adjustable divider is a slider with a value in points.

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
/// The three parts of a split pane: add the pane contents to `start` and `end`.
pub struct SplitPane {
  root : @signal.NodeHandle
  start : @signal.NodeHandle
  divider : @signal.NodeHandle
  end : @signal.NodeHandle
}

///|
fn ignore_size(_ : Float) -> Unit {

}

///|
pub fn Ui::split_pane(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  size : () -> Float,
  on_resize : (Float) -> Unit,
  on_commit~ : (Float) -> Unit = ignore_size,
  min_pt~ : Float = 0.0,
  max_pt~ : Float,
  step_pt~ : Float = 8.0,
  page_pt~ : Float = 64.0,
  label? : String,
  haptics~ : Bool = false,
  enabled~ : () -> Bool = always,
  handle_pt~ : Float = 6.0,
) -> SplitPane {
  let origin : @signal.Signal[Float?] = sc.signal(None)
  let commit = (v : Float) => {
    on_resize(v)
    on_commit(v)
  }
  let apply = (event : SplitPaneEvent) => {
    let model : SplitPaneModel = {
      size_pt: size(),
      drag_origin_pt: origin.peek(),
    }
    let (next, outcome) = split_pane_update(
      model,
      event,
      min_pt~,
      max_pt~,
      step_pt~,
      page_pt~,
    )
    if haptics &&
      event is (DragMove(_) | DragEnd(_)) &&
      next.size_pt != model.size_pt &&
      (next.size_pt == min_pt || next.size_pt == max_pt) {
      self.driver.haptic(Alignment) |> ignore
    }
    origin.set_if_changed(next.drag_origin_pt) |> ignore
    match outcome {
      Idle => ()
      Changed(v) => on_resize(v)
      Committed(v) => commit(v)
    }
  }
  let dragging = () => origin.get() is Some(_) && enabled()
  let root = self.add_box(sc, parent, 0UL)
  root.bind_layout(() => { ..@engine.LayoutStyle::default(), direction: Row, })
  let start = self.add_box(sc, root, 0UL)
  start.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(
      Pt(split_clamp(size(), min_pt, max_pt)),
    ),
    direction: Column,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  let divider = self.add_box(sc, root, key)
  divider.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(handle_pt)),
    direction: Row,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  let line = self.add_box(sc, divider, 0UL)
  line.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(1.0)),
    flex_shrink: 0.0,
  })
  line.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if !enabled() {
        p.border
      } else if dragging() {
        p.accent
      } else {
        p.text_muted
      },
    })
  })
  self.driver.set_ax_hidden(line, true) |> ignore
  divider.bind_paint(() => {
    if dragging() {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().bg_active,
      })
    } else {
      None
    }
  })
  divider.bind_control_flags(() => control_flags(enabled(), 0U))
  divider.bind_style_deltas(() => {
    let p = self.palette.get()
    if !enabled() {
      []
    } else if dragging() {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=0.0),
        },
      ]
    } else {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=0.0),
        },
        {
          mask: @engine.StateMask::active(),
          patch: @engine.patch().bg(p.bg_active),
        },
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(p.bg_hover),
        },
      ]
    }
  })
  let end = self.add_box(sc, root, 0UL)
  end.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    overflow: Clip,
  })
  let span = max_pt - min_pt
  let fraction = (v : Float) => if span > 0.0 { v / span } else { 0.0 }
  self.bind_ax_label(sc, divider, () => {
    label.unwrap_or_else(() => self.word(Resize, "Resize"))
  })
  sc.effect(() => {
    let v = split_clamp(size(), min_pt, max_pt)
    self.driver.set_ax_role(divider, Some(Slider(fraction(v - min_pt))))
    |> ignore
    self.driver.set_ax_value(
      divider,
      self.word(Points((v + 0.5).to_int()), "\{(v + 0.5).to_int()} pt"),
    )
    |> ignore
  })
  self.driver.on_ax_step(
    divider,
    n => apply(Step(n)),
    small=fraction(step_pt),
    large=fraction(page_pt),
  )
  |> ignore
  self.driver.on_ax_set_range(divider, pos => {
    let v = split_clamp(min_pt + pos * span, min_pt, max_pt)
    if origin.peek() is None && v != size() {
      commit(v)
    }
  })
  |> ignore
  self.driver.on_keys(divider, () => {
    if enabled() {
      [
        (
          @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
          () => apply(Step(-1)),
        ),
        (
          @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
          () => apply(Step(1)),
        ),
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
  self.driver.bind_cursor(divider, _ => Some(ResizeColumn)) |> ignore
  self.driver.on_drag(divider, touch_x=true, ev => {
    let dx = self.inline_delta(sc, ev.x - ev.start_x)
    match ev.phase {
      Down => apply(DragStart)
      Move => apply(DragMove(dx))
      Up => apply(DragEnd(dx))
      Cancel => apply(DragCancel)
    }
  })
  |> ignore
  { root, start, divider, end, }
}
