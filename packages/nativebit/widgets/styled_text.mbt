///|
/// A single line in an allocated width. The accessible name keeps the full text.
pub fn Ui::ellipsized_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  content : () -> String,
  side : @signal.EllipsisSide,
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.text(
    sc,
    parent,
    () => "",
    size~,
    color~,
    key~,
    layout~,
    format~,
  )
  self.driver.bind_ellipsis(
    node,
    content,
    side,
    inset=layout.pad_l + layout.pad_r,
  )
  node
}

///|
/// A text leaf with non-overlapping UTF-16 runs. Mount each inline control
/// on the U+FFFC occupied by its corresponding TextRun::inline_box.
pub fn Ui::styled_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  content : () -> String,
  runs~ : () -> Array[@engine.TextRun],
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool = true,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.text(
    sc,
    parent,
    content,
    size~,
    color~,
    key~,
    layout~,
    wrap~,
    format~,
  )
  node.bind_text_runs(runs)
  node
}

///|
pub fn Ui::inline_control(
  self : Ui,
  sc : @signal.Scope,
  text : @signal.NodeHandle,
  at : () -> Int32,
) -> @signal.NodeHandle {
  let holder = self.driver.inline_box_place(sc, text, at)
  text.append(holder) |> ignore
  holder
}
