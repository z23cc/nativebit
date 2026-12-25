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
/// The divider position in pixels for `position` in a `width` wide view.
/// In right-to-left the position is measured from the right edge.
fn compare_divider_x(position : Double, width : Double, rtl~ : Bool) -> Double {
  let w = if width.is_finite() && width > 0.0 { width } else { 0.0 }
  let at = compare_clamp(position) * w
  if rtl { w - at } else { at }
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
fn compare_step(position : Double, steps : Int32, page~ : Bool = false) -> Double {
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
  let laid_out = self.driver.watch_layout(root)
  let window_rect = self.driver.watch_window_rect(root)
  let size = () => {
    let r = laid_out()
    (r.w, r.h)
  }
  let rtl = () => self.driver.direction(sc) is Rtl
  let at = () => compare_divider_x(position(), size().0.to_double(), rtl=false)
  let place = (
    salt : UInt64,
    build : (@signal.Scope, @signal.NodeHandle) -> Unit,
    geometry : () -> (Float, Float, Float, Float, Float, Float),
    opacity : () -> Float,
  ) => {
    let outer = self.add_box(sc, root, part_key(key, salt))
    outer.bind_layout(() => {
      let (x, y, w, h, _, _) = geometry()
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
        flex_shrink: 0.0,
        margin_l: x,
        margin_t: y,
        margin_b: -(y + h),
        overflow: Clip,
      }
    })
    outer.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), opacity: opacity(), })
    })
    let inner = self.add_box(sc, outer, 0UL)
    inner.bind_layout(() => {
      let (_, _, _, h, inner_w, shift) = geometry()
      {
        ..@engine.LayoutStyle::default()
          .with_w(Pt(inner_w))
          .with_h(Pt(h)),
        flex_shrink: 0.0,
        margin_l: shift,
        overflow: Clip,
      }
    })
    build(sc, inner)
    outer
  }
  place(
    0x46495253UL,
    first,
    () => {
      let (w, h) = size()
      match mode() {
        SideBySide =>
          (0.0, 0.0, Float::from_double(at()), h, Float::from_double(at()), 0.0)
        Wipe | Overlay => (0.0, 0.0, w, h, w, 0.0)
      }
    },
    () => 1.0,
  )
  |> ignore
  place(
    0x5345434EUL,
    second,
    () => {
      let (w, h) = size()
      match mode() {
        SideBySide =>
          (
            Float::from_double(at()),
            0.0,
            w - Float::from_double(at()),
            h,
            w - Float::from_double(at()),
            0.0,
          )
        Wipe =>
          (
            Float::from_double(at()),
            0.0,
            w - Float::from_double(at()),
            h,
            w,
            -Float::from_double(at()),
          )
        Overlay => (0.0, 0.0, w, h, w, 0.0)
      }
    },
    () => {
      match mode() {
        Overlay => Float::from_double(compare_clamp(position()))
        _ => 1.0
      }
    },
  )
  |> ignore
  let grip = self.add_box(sc, root, part_key(key, 0x47524950UL))
  grip.bind_layout(() => {
    let (w, h) = size()
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      flex_shrink: 0.0,
      margin_t: 0.0,
      margin_b: -h,
      direction: Row,
      align_items: Center,
    }
  })
  let before_grip = self.add_box(sc, grip, 0UL)
  before_grip.bind_layout(() => {
    {
      ..@engine.LayoutStyle::default().with_h(Pt(1.0)),
      flex_grow: Float::from_double(compare_clamp(position())),
      flex_shrink: 1.0,
    }
  })
  let handle = self.add_box(sc, grip, part_key(key, 0x48444C45UL))
  handle.bind_layout(() => {
    let (_, h) = size()
    {
      ..@engine.LayoutStyle::default()
        .with_w(Pt(12.0))
        .with_h(Pt(h)),
      flex_shrink: 0.0,
      direction: Row,
      align_items: Center,
      justify_content: Center,
    }
  })
  let after_grip = self.add_box(sc, grip, 0UL)
  after_grip.bind_layout(() => {
    {
      ..@engine.LayoutStyle::default().with_h(Pt(1.0)),
      flex_grow: Float::from_double(1.0 - compare_clamp(position())),
      flex_shrink: 1.0,
    }
  })
  handle.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().accent,
      radius: @nb.Corners::all(2.0),
    })
  })
  handle.bind_control_flags(() => control_flags(enabled(), 0U))
  self.bind_focus_ring(handle)
  let set = (next : Double) => {
    if enabled() {
      on_position(compare_clamp(next))
    }
  }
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
            size().0.to_double(),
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
