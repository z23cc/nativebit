///|
/// A determinate progress bar. `value` is clamped to `[0, 1]` and a NaN reads as 0. Its passive
/// AX progress bar carries the name and the nearest whole percent.
pub fn Ui::progress(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Float,
) -> @signal.NodeHandle {
  let ratio = sc.memo(() => {
    let v = value()
    let r : Float = if v.is_nan() {
      0.0
    } else {
      v.clamp(min=(0.0 : Float), max=(1.0 : Float))
    }
    r
  })
  let bar = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(8.0)),
    direction: Row,
    overflow: Clip,
  })
  bar.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_input,
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  self.scene().set_control_flags(bar.id(), @engine.ctrl_clip_rounded) |> ignore
  let fill = self.add_box(sc, bar, part_key(key, 0x46494C4CUL))
  fill.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: ratio.get(),
  })
  fill.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().accent, })
  })
  let rest = self.add_box(sc, bar, part_key(key, 0x52455354UL))
  rest.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0 - ratio.get(),
  })
  self.driver.set_ax_label(bar, label) |> ignore
  sc.effect(() => {
    let position = ratio.get()
    self.driver.set_ax_role(bar, Some(ProgressBar(Some(position)))) |> ignore
    self.driver.set_ax_value(bar, "\{(position * 100.0).round().to_int()}%")
    |> ignore
  })
  bar
}
