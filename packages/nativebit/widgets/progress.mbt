///|
fn progress_ratio(value : Float) -> Float {
  if value.is_nan() {
    0
  } else {
    value.clamp(min=0, max=1)
  }
}

///|
fn Ui::progress_state(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  label : String,
  value : () -> Float,
  indeterminate : () -> Bool,
  motion : @signal.WorkbenchExt?,
) -> () -> Float? {
  let ratio = sc.memo(() => {
    if indeterminate() {
      None
    } else {
      Some(progress_ratio(value()))
    }
  })
  self.driver.set_ax_label(node, label) |> ignore
  sc.effect(() => {
    let r = ratio.get()
    self.driver.set_ax_role(node, Some(ProgressBar(r))) |> ignore
    self.driver.set_ax_value(
      node,
      match r {
        None => ""
        Some(v) => "\{(v * 100.0).round().to_int()}%"
      },
    )
    |> ignore
  })
  if motion is Some(ext) {
    sc.effect(() => {
      ext.loop_fill_phase(
        node,
        from=0,
        to=1,
        period_ms=if indeterminate() { 1100UL } else { 0UL },
      )
      |> ignore
    })
  }
  () => ratio.get()
}

///|
/// A passive progress bar. Values clamp to [0,1], with NaN at zero.
/// In an auto-sized column, use layout=s => s.with_w(Auto) to stretch.
/// While indeterminate, the bar ignores value and reports no percent.
pub fn Ui::progress(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Float,
  indeterminate~ : () -> Bool = () => false,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let bar = self.add_box(
    sc,
    parent,
    key,
    layout=layout({
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(8.0)),
      direction: Row,
      overflow: Clip,
    }),
  )
  let ratio = self.progress_state(sc, bar, label, value, indeterminate, motion)
  bar.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      fill: if ratio() is None {
        self.gradient(
          Linear(if self.driver.direction(sc) is Rtl { 270 } else { 90 }, [
            { offset: -0.85, color: p.bg_hover, },
            { offset: -0.55, color: p.accent, },
            { offset: -0.4, color: p.accent, },
            { offset: -0.15, color: p.bg_hover, },
            { offset: 0.15, color: p.bg_hover, },
            { offset: 0.45, color: p.accent, },
            { offset: 0.6, color: p.accent, },
            { offset: 0.85, color: p.bg_hover, },
          ]),
        )
      } else {
        @engine.BoxFill::none()
      },
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  self.scene().set_control_flags(bar.id(), @engine.ctrl_clip_rounded) |> ignore
  let fill = self.add_box(sc, bar, part_key(key, 0x46494C4CUL))
  fill.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: ratio().unwrap_or(0),
  })
  fill.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().accent, })
  })
  let rest = self.add_box(sc, bar, part_key(key, 0x52455354UL))
  rest.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0 - ratio().unwrap_or(0),
  })
  bar
}

///|
fn ring_size(pt : Float) -> Float {
  if pt.is_finite() && pt > 0 {
    pt.clamp(min=4, max=4096)
  } else {
    24
  }
}

///|
fn Ui::paint_ring(
  self : Ui,
  node : @signal.NodeHandle,
  size : Float,
  ratio : () -> Float?,
  colors~ : (Palette) -> (@nb.Color, @nb.Color) = p => (p.accent, p.bg_hover),
) -> Unit {
  node.bind_paint(() => {
    let (ink, track) = colors(self.palette.get())
    let stops : Array[@nb.Stop] = match ratio() {
      None =>
        [
          { offset: 0, color: track, },
          { offset: 0.18, color: track, },
          { offset: 0.78, color: ink, },
          { offset: 0.92, color: ink, },
          { offset: 1, color: track, },
        ]
      Some(r) =>
        [
          { offset: 0, color: ink, },
          { offset: r.to_double(), color: ink, },
          { offset: r.to_double(), color: track, },
          { offset: 1, color: track, },
        ]
    }
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(size * 0.5),
      border_color: track,
      fill: self
      .gradient(Conic(center_x=0.5, center_y=0.5, from=0, stops))
      .on_border(),
    })
  })
}

///|
fn ring_layout(size : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size)),
    flex_shrink: 0,
    border_width: (size * 0.1).clamp(min=1, max=8),
    align_items: Center,
    justify_content: Center,
    overflow: Clip,
  }
}

///|
/// A named unknown progress indicator. Omit label or pass an empty name for decoration.
pub fn Ui::spinner(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key~ : UInt64 = 0UL,
  size_pt~ : Float = 24,
  label~ : String = "",
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let node = self.new_spinner(sc, key, ring_size(size_pt), label, motion)
  parent.append(node) |> ignore
  node
}

///|
fn Ui::new_spinner(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  size : Float,
  label : String,
  motion : @signal.WorkbenchExt?,
  colors? : (Palette) -> (@nb.Color, @nb.Color),
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout=ring_layout(size))
  self.paint_ring(node, size, () => None, colors?)
  if label == "" {
    self.driver.set_ax_hidden(node, true) |> ignore
  } else {
    self.driver.set_ax_label(node, label) |> ignore
    self.driver.set_ax_role(node, Some(ProgressBar(None))) |> ignore
  }
  if motion is Some(ext) {
    ext.loop_fill_phase(node, from=0, to=1, period_ms=1100UL) |> ignore
  }
  node
}

///|
/// The same range and accessibility as progress. Optional center text is decorative.
pub fn Ui::progress_circle(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Float,
  size_pt~ : Float = 56,
  text? : () -> String,
  indeterminate~ : () -> Bool = () => false,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let size = ring_size(size_pt)
  let node = self.add_box(sc, parent, key, layout=ring_layout(size))
  let ratio = self.progress_state(sc, node, label, value, indeterminate, motion)
  self.paint_ring(node, size, ratio)
  if text is Some(content) {
    let caption = self.add_text(
      sc,
      node,
      part_key(key, 0x54455854UL),
      content,
      size=m => m.font_size_pt.min(size * 0.25),
      color=p => p.text_primary,
    )
    self.driver.set_ax_hidden(caption, true) |> ignore
  }
  node
}
