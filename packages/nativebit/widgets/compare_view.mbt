///|
/// How `Ui::compare_view` shows its two contents.
#derive(Eq, Debug)
pub(all) enum CompareMode {
  /// Each content whole in its own half, at the same scale.
  SideBySide
  /// The second content clipped behind a line dragged across the first.
  Wipe
  /// The second content over the whole first, with the position as opacity.
  Overlay
}

///|
/// Clamp a compare position to `0.0..=1.0`; NaN gives 0.5, so a broken
/// caller still shows both contents.
fn compare_clamp(position : Double) -> Double {
  if position.is_nan() {
    0.5
  } else if position < 0.0 {
    0.0
  } else if position > 1.0 {
    1.0
  } else {
    position
  }
}

///|
/// The position for a pointer at `x` in a `width` wide view.
fn compare_position_at(x : Double, width : Double, rtl~ : Bool) -> Double {
  let w = if width.is_finite() && width > 0.0 { width } else { 0.0 }
  guard w > 0.0 else { return 0.5 }
  if rtl {
    compare_clamp((w - x) / w)
  } else {
    compare_clamp(x / w)
  }
}

///|
/// Move a position by `steps` keyboard steps: one step is a hundredth,
/// a page step a tenth. The result stays in `0.0..=1.0`.
fn compare_step(
  position : Double,
  steps : Int32,
  page~ : Bool = false,
) -> Double {
  let unit = if page { 0.1 } else { 0.01 }
  let next = compare_clamp(position) + steps.to_double() * unit
  compare_clamp((next * 1000000000.0).round() / 1000000000.0)
}

///|
/// Two contents of the same size with a divider between them.
///
/// In `SideBySide` each builder fills its own half, so both contents are
/// whole at the same scale. In `Wipe` both builders fill the whole view
/// and the second is clipped to the end side of the line (the start side
/// in right-to-left), registered with the first. In `Overlay` both fill
/// the whole view and the position is the second's opacity.
///
/// The divider is a slider for keyboard, pointer and assistive
/// technology in every mode: arrows step by a hundredth, Page Up and
/// Page Down by a tenth, Home and End go to the ends. `label` names it;
/// an empty label uses the `Compare` word. Returns the view node.
pub fn Ui::compare_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  first : (@signal.Scope, @signal.NodeHandle) -> Unit,
  second : (@signal.Scope, @signal.NodeHandle) -> Unit,
  position : () -> Double,
  on_position : (Double) -> Unit,
  mode~ : () -> CompareMode = () => SideBySide,
  label~ : String = "",
  enabled~ : () -> Bool = always,
  layout~ : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_h(Pt(200.0)),
    align_self: Stretch,
  },
) -> @signal.NodeHandle {
  let root = self.add_box(sc, parent, key, layout={
    ..layout,
    direction: Column,
    align_items: Start,
    justify_content: Start,
    pad_t: 0.0,
    pad_r: 0.0,
    pad_b: 0.0,
    pad_l: 0.0,
    gap: 0.0,
    overflow: Clip,
  })
  let window_rect = self.driver.watch_window_rect(root)
  let rtl = () => self.driver.direction(sc) is Rtl
  let fraction = () => Float::from_double(compare_clamp(position()))
  let base = @engine.LayoutStyle::default().with_h(Pct(100))
  let left = self.add_box(sc, root, part_key(key, 0x46495253UL))
  left.bind_layout(() => {
    let width = if mode() is SideBySide { fraction() * 100 } else { 100.0F }
    {
      ..base.with_w(Pct(width)).with_absolute(start=Pt(0), top=Pt(0)),
      overflow: Clip,
    }
  })
  first(sc, left)
  let right = self.add_box(sc, root, part_key(key, 0x5345434EUL))
  let remaining = () => if mode() is Overlay { 1.0F } else { 1 - fraction() }
  right.bind_layout(() => {
    ..base.with_w(Pct(remaining() * 100)).with_absolute(end=Pt(0), top=Pt(0)),
    overflow: Clip,
  })
  right.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if mode() is Overlay {
        fraction()
      } else {
        1.0F
      },
    })
  })
  // RTL scroll containers start at the right edge. Keep the clip in
  // physical coordinates and restore the reading direction for its content.
  let clip_scope = self.driver.physical_scope(sc, right)
  let inner = self.add_box(sc, right, 0UL)
  if !physical_equal(clip_scope, sc) {
    self.driver.bind_direction(
      clip_scope.child(),
      () => self.driver.direction(sc),
      root=inner,
    )
  }
  inner.bind_layout(() => {
    let width = if mode() is Wipe && remaining() > 0 {
      100.0F / remaining()
    } else {
      100.0F
    }
    let l = base.with_w(Pct(width))
    if rtl() {
      l.with_absolute(left=Pt(0), top=Pt(0))
    } else {
      l.with_absolute(right=Pt(0), top=Pt(0))
    }
  })
  second(sc, inner)
  let line = (parent : @signal.NodeHandle, layout : () -> @engine.LayoutStyle) => {
    let n = self.add_box(sc, parent, 0UL)
    n.bind_layout(layout)
    n.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().accent,
        radius: @nb.Corners::all(5),
      })
    })
  }
  line(root, () => {
    @engine.LayoutStyle::default()
    .with_h(Pt(if mode() is Overlay { 2 } else { 0 }))
    .with_absolute(start=Pt(0), end=Pt(0), bottom=Pt(9))
  })
  let anchor = self.add_box(sc, root, 0UL)
  anchor.bind_layout(() => {
    base.with_w(Pt(0)).with_absolute(start=Pct(100 * fraction()), top=Pt(0))
  })
  let handle = self.add_box(sc, anchor, part_key(key, 0x48444C45UL))
  handle.bind_layout(() => {
    let h : @engine.Dim = if mode() is Overlay { Pt(20) } else { Pct(100) }
    {
      ..base.with_w(Pt(20)).with_h(h).with_absolute(left=Pt(-10), bottom=Pt(0)),
      align_items: Center,
      justify_content: Center,
    }
  })
  line(handle, () => {
    base
    .with_w(Pt(if mode() is Overlay { 0 } else { 2 }))
    .with_absolute(left=Pt(9), top=Pt(0))
  })
  line(handle, () => {
    if mode() is Overlay {
      base.with_w(Pt(14)).with_h(Pt(14))
    } else {
      base.with_w(Pt(10)).with_h(Pt(28))
    }
  })
  handle.bind_control_flags(() => control_flags(enabled(), 0U))
  self.bind_focus_ring(handle)
  let set = (next : Double) => if enabled() { on_position(compare_clamp(next)) }
  self.bind_ax_slider(
    sc,
    handle,
    () => self.fallback(label, Compare, "Compare"),
    () => Float::from_double(compare_clamp(position())),
    () => (compare_clamp(position()) * 100.0).round().to_int().to_string() + "%",
    n => set(compare_step(position(), n)),
    pos => set(pos.to_double()),
    0.01,
    1.0,
    10,
  )
  self.driver.on_keys(handle, () => {
    if enabled() {
      [
        (
          @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
          () => set(compare_step(position(), -1)),
        ),
        (
          @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
          () => set(compare_step(position(), 1)),
        ),
        (
          @engine.chord_key(
            @engine.mod_shift,
            self.inline_arrow(sc, false, false),
          ),
          () => set(compare_step(position(), -10)),
        ),
        (
          @engine.chord_key(
            @engine.mod_shift,
            self.inline_arrow(sc, true, false),
          ),
          () => set(compare_step(position(), 10)),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_down),
          () => set(compare_step(position(), -1, page=true)),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_up),
          () => set(compare_step(position(), 1, page=true)),
        ),
        (@engine.chord_key(0U, @engine.vk_home), () => set(0.0)),
        (@engine.chord_key(0U, @engine.vk_end), () => set(1.0)),
      ]
    } else {
      []
    }
  })
  |> ignore
  self.driver.on_drag(handle, ev => {
    guard enabled() else { return }
    match ev.phase {
      Down | Move | Up => {
        let rect = window_rect()
        set(
          compare_position_at(
            ev.x.to_double() - rect.x.to_double(),
            rect.w.to_double(),
            rtl=rtl(),
          ),
        )
      }
      Cancel => ()
    }
  })
  |> ignore
  root
}
