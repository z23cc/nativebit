///|
/// A gradient for `PaintStyle.fill`, `@engine.BoxFill::gradient` in a window that draws it: it
/// also gives the window the extension fills need (`SceneDriver::surface_ext`). Call it in the
/// paint closure, so the colours follow the theme.
pub fn Ui::gradient(self : Ui, gradient : @nb.Gradient) -> @engine.BoxFill {
  self.driver.surface_ext() |> ignore
  @engine.BoxFill::gradient(gradient)
}

///|
/// Slanted lines for `PaintStyle.fill`: `@engine.BoxFill::stripes`, with the extension as in
/// `Ui::gradient`.
pub fn Ui::stripes(
  self : Ui,
  width_pt : Float,
  gap_pt : Float,
  color : @nb.Color,
) -> @engine.BoxFill {
  self.driver.surface_ext() |> ignore
  @engine.BoxFill::stripes(width_pt, gap_pt, color)
}
