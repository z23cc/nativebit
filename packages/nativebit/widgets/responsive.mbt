///|
/// Returns `true` while the driver's viewport width is strictly less than
/// `breakpoint`. Tracks viewport resizes via `watch_viewport()`.
pub fn Ui::is_compact(self : Ui, breakpoint : Float) -> Bool {
  let (w, _) = self.driver.watch_viewport()
  w < breakpoint
}

///|
/// Reactive flex container that switches between `Row` (viewport width
/// `>= breakpoint`) and `Column` (viewport width `< breakpoint`). Updates only
/// the container's `LayoutStyle` so mounted children keep their node identities
/// and focus across resizes.
pub fn Ui::responsive_stack(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  breakpoint~ : Float,
  gap~ : Float = 0.0,
  key~ : UInt64 = 0UL,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  let gap = @nb.sanitize_float(gap).max(0.0)
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let direction : @engine.FlexDirection = if self.is_compact(breakpoint) {
      Column
    } else {
      Row
    }
    layout({ ..@engine.LayoutStyle::default(), direction, gap, })
  })
  node
}

///|
/// Computes how many equal columns of at least `min_width` separated by `gap`
/// fit inside `available_width`, clamped to `[1, max_columns.max(1)]`.
pub fn adaptive_column_count(
  available_width : Float,
  min_width~ : Float,
  gap~ : Float = 0.0,
  max_columns~ : Int32 = 12,
) -> Int32 {
  let cap = max_columns.max(1)
  let width = @nb.sanitize_float(available_width)
  let min_w = @nb.sanitize_float(min_width)
  let g = @nb.sanitize_float(gap).max(0.0)
  if width <= 0.0 || min_w <= 0.0 {
    return 1
  }
  let step = min_w.to_double() + g.to_double()
  if step <= 0.0 {
    return 1
  }
  let raw = ((width.to_double() + g.to_double()) / step).floor()
  if raw <= 1.0 {
    1
  } else if raw >= cap.to_double() {
    cap
  } else {
    raw.to_int()
  }
}

///|
/// Reactive bounded column count using an explicit reactive `width` reader when
/// provided, or the watched viewport width (`watch_viewport().0`) otherwise.
/// Disposes automatically with `sc`.
pub fn Ui::adaptive_columns(
  self : Ui,
  sc : @signal.Scope,
  min_width~ : Float,
  gap~ : Float = 0.0,
  max_columns~ : Int32 = 12,
  width? : () -> Float,
) -> @signal.Memo[Int32] {
  sc.memo(() => {
    let avail = match width {
      Some(get) => get()
      None => self.driver.watch_viewport().0
    }
    adaptive_column_count(avail, min_width~, gap~, max_columns~)
  })
}
