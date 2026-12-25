///|
/// How `Ui::compare_view` shows its two contents.
#derive(Eq, Debug)
pub(all) enum CompareMode {
  /// Each content clipped to its side of the divider.
  SideBySide
  /// The second content clipped behind a line dragged across the first.
  Wipe
  /// The second content over the whole first, with the position as opacity.
  Overlay
}

///|
/// Clamp a compare position to `0.0..=1.0`; NaN gives 0.5, so a broken
/// caller still shows both contents.
pub fn compare_clamp(position : Double) -> Double {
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
pub fn compare_divider_x(
  position : Double,
  width : Double,
  rtl~ : Bool,
) -> Double {
  let w = if width.is_finite() && width > 0.0 { width } else { 0.0 }
  let at = compare_clamp(position) * w
  if rtl {
    w - at
  } else {
    at
  }
}

///|
/// The position for a pointer at `x` in a `width` wide view.
pub fn compare_position_at(x : Double, width : Double, rtl~ : Bool) -> Double {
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
pub fn compare_step(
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
/// `first` and `second` each fill the whole view; the mode decides what
/// the position does: in `SideBySide` and `Wipe` the second content is
/// clipped to the end side of the divider (the start side in right-to-left),
/// in `Overlay` the position is its opacity. The contents are the same
/// size in every mode, so a picture pair stays registered while the line
/// moves.
///
/// The divider is a slider for keyboard and assistive technology: arrows
/// step by a hundredth, Page Up and Page Down by a tenth, Home and End go
/// to the ends. `label` names it. Returns the view node.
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
  label~ : String = "Compare",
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
  let size = () => {
    let r = laid_out()
    (r.w, r.h)
  }
  let rtl = () => self.driver.direction(sc) is Rtl
  let at = () => compare_divider_x(position(), size().0.to_double(), rtl=rtl())
  let layer = (
    salt : UInt64,
    build : (@signal.Scope, @signal.NodeHandle) -> Unit,
    place : () -> (Float, Float, Float, Float),
    shift : () -> Float,
    opacity : () -> Float,
  ) => {
    let outer = self.add_box(sc, root, part_key(key, salt))
    outer.bind_layout(() => {
      let (x, y, w, h) = place()
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
        flex_shrink: 0.0,
        margin_l: x,
        margin_t: y,
        margin_b: -(y + h),
        overflow: Clip,
      }
    })
    if opacity() < 1.0 {
      outer.bind_paint(() => {
        Some({ ..@engine.PaintStyle::default(), opacity: opacity(), })
      })
    }
    let inner = self.add_box(sc, outer, 0UL)
    inner.bind_layout(() => {
      let (w, h) = size()
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
        flex_shrink: 0.0,
        margin_l: shift(),
        overflow: Clip,
      }
    })
    build(sc, inner)
    outer
  }
  layer(0x46495253UL, first, () => (0.0, 0.0, size().0, size().1), () => 0.0, () => {
    1.0
  })
  |> ignore
  layer(
    0x5345434EUL,
    second,
    () => {
      let (w, h) = size()
      match mode() {
        Overlay => (0.0, 0.0, w, h)
        SideBySide | Wipe =>
          if rtl() {
            (0.0, 0.0, Float::from_double(at()), h)
          } else {
            (Float::from_double(at()), 0.0, w - Float::from_double(at()), h)
          }
      }
    },
    () => {
      match mode() {
        Overlay => 0.0
        SideBySide | Wipe => if rtl() { 0.0 } else { -Float::from_double(at()) }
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
  let handle = self.add_box(sc, root, part_key(key, 0x48444C45UL))
  handle.bind_layout(() => {
    let (_, h) = size()
    let x : Float = match mode() {
      Overlay => 0.0
      _ => Float::from_double(at())
    }
    {
      ..@engine.LayoutStyle::default().with_w(Pt(12.0)).with_h(Pt(h)),
      flex_shrink: 0.0,
      margin_l: x - 6.0,
      margin_t: 0.0,
      margin_b: -h,
      direction: Row,
      align_items: Center,
      justify_content: Center,
    }
  })
  handle.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().accent,
      radius: @nb.Corners::all(2.0),
    })
  })
  handle.bind_control_flags(() => {
    control_flags(enabled() && !(mode() is Overlay), 0U)
  })
  self.bind_focus_ring(handle)
  let set = (next : Double) => if enabled() { on_position(compare_clamp(next)) }
  self.bind_ax_slider(
    sc,
    handle,
    () => label,
    () => Float::from_double(compare_clamp(position())),
    () => (compare_clamp(position()) * 100.0).round().to_int().to_string() + "%",
    n => set(compare_step(position(), n)),
    pos => set(pos.to_double()),
    0.01,
    1.0,
    10,
  )
  self.driver.on_keys(handle, () => {
    if enabled() && !(mode() is Overlay) {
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
    guard enabled() && !(mode() is Overlay) else { return }
    match ev.phase {
      Down | Move | Up => {
        // `ev.rect` is the handle, whose left edge sits 6 pt before the line.
        let origin = ev.rect.x.to_double() - (at() - 6.0)
        set(
          compare_position_at(
            ev.x.to_double() - origin,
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
