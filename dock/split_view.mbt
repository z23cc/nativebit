///|
fn part_key(key : UInt64, part : String, id : String) -> UInt64 {
  @element.hash_key_str("\{key}:dock:\{part}:\{id}")
}

///|
fn split_rects(
  bounds : @nb.Rect,
  axis : SplitAxis,
  ratio : Double,
) -> (@nb.Rect, @nb.Rect, @nb.Rect) {
  let ratio = Float::from_double(ratio)
  let { x, y, w, h, } = bounds
  match axis {
    Horizontal => {
      let handle = w.min(14.0)
      let first = (w - handle) * ratio
      (
        @nb.Rect::new(x, y, first, h),
        @nb.Rect::new(x + first, y, handle, h),
        @nb.Rect::new(x + first + handle, y, w - handle - first, h),
      )
    }
    Vertical => {
      let handle = h.min(14.0)
      let first = (h - handle) * ratio
      (
        @nb.Rect::new(x, y, w, first),
        @nb.Rect::new(x, y + first, w, handle),
        @nb.Rect::new(x, y + first + handle, w, h - handle - first),
      )
    }
  }
}

///|
fn resize_from_drag(
  ev : @element.DragEvent,
  bounds : @nb.Rect,
  axis : SplitAxis,
  ratio : Double,
) -> Double {
  let (origin, divider, span, thickness, delta) = match axis {
    Horizontal =>
      (bounds.x, ev.rect.x, bounds.w, ev.rect.w, ev.x_pt - ev.start_x_pt)
    Vertical =>
      (bounds.y, ev.rect.y, bounds.h, ev.rect.h, ev.y_pt - ev.start_y_pt)
  }
  guard span > thickness && !(ev.phase is Down) else { return ratio }
  let delta : Float = if ev.phase is Cancel { 0.0 } else { delta }
  let target = ((divider - origin + delta) / (span - thickness)).to_double()
  target.clamp(min=min_ratio, max=max_ratio)
}

///|
fn[Msg] sized_panel(
  panel : @element.Element[Msg],
  rect : @nb.Rect,
) -> @element.Element[Msg] {
  @element.div()
  .col()
  .w_pt(rect.w)
  .h_pt(rect.h)
  .flex_shrink(0.0)
  .overflow(Clip)
  .child(panel)
}

///|
/// Controlled two-pane view. Supply actual bounds in logical window points.
pub fn[Msg] split_view(
  axis : SplitAxis,
  ratio : Double,
  first : @element.Element[Msg],
  second : @element.Element[Msg],
  bounds : @nb.Rect,
  theme : @base.Theme,
  key : UInt64,
  on_resize : (Double) -> Msg,
  label~ : String = "Pane divider",
) -> @element.Element[Msg] {
  let bounds = bounds.sanitize()
  let ratio = if ratio.is_nan() {
    0.5
  } else {
    ratio.clamp(min=min_ratio, max=max_ratio)
  }
  let (a, divider, b) = split_rects(bounds, axis, ratio)
  let (less, more) = match axis {
    Horizontal => (@engine.vk_left, @engine.vk_right)
    Vertical => (@engine.vk_up, @engine.vk_down)
  }
  let keyboard = [
    (@engine.chord_key(0U, less), 1U),
    (@engine.chord_key(0U, more), 2U),
    (@engine.chord_key(0U, @engine.vk_home), 3U),
    (@engine.chord_key(0U, @engine.vk_end), 4U),
    (@engine.chord_key(0U, @engine.vk_return), 5U),
  ]
  let line = @element.div().bg(theme.text_muted).ax_hidden()
  let line = match axis {
    Horizontal => line.w_pt(2.0).h_pt(divider.h.min(28.0))
    Vertical => line.h_pt(2.0).w_pt(divider.w.min(28.0))
  }
  let percent = (ratio * 100.0 + 0.5).to_int()
  let length = match axis {
    Horizontal => divider.h
    Vertical => divider.w
  }
  let end = (length / 4.0).min(24.0)
  let center = length - 2.0 * end
  let grip = @element.div()
    .key(part_key(key, "handle", ""))
    .flex_shrink(0.0)
    .align_items(Center)
    .justify_content(Center)
    .ax(role=Group, label="\{label}, \{percent} percent")
    .focusable()
    .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
    .active_bg(theme.bg_active)
    .hover_bg(theme.bg_hover)
    .keymap(keyboard, command => {
      let next = match command {
        1U => ratio - 0.05
        2U => ratio + 0.05
        3U => min_ratio
        4U => max_ratio
        _ => 0.5
      }
      on_resize(next.clamp(min=min_ratio, max=max_ratio))
    })
    .on_drag(ev => on_resize(resize_from_drag(ev, bounds, axis, ratio)))
    .child(line)
  let nudge = fn(step : Double, glyph : String, direction : String) {
    let next = (ratio + step).clamp(min=min_ratio, max=max_ratio)
    let button = dock_button(
      glyph,
      "\{direction} first pane, \{label}",
      on_resize(next),
      theme,
      part_key(key, "nudge", direction),
      next == ratio,
    )
    match axis {
      Horizontal => button.w_pt(divider.w).h_pt(end)
      Vertical => button.w_pt(end).h_pt(divider.h)
    }
  }
  let handle = @element.div().w_pt(divider.w).h_pt(divider.h).flex_shrink(0.0)
  let (handle, grip) = match axis {
    Horizontal => (handle.col(), grip.w_pt(divider.w).h_pt(center))
    Vertical => (handle.row(), grip.w_pt(center).h_pt(divider.h))
  }
  let handle = handle.children([
    nudge(-0.05, "−", "Shrink"),
    grip,
    nudge(0.05, "+", "Grow"),
  ])
  let root = @element.div().key(key).w_pt(bounds.w).h_pt(bounds.h)
  let root = match axis {
    Horizontal => root.row()
    Vertical => root.col()
  }
  root.children([sized_panel(first, a), handle, sized_panel(second, b)])
}
