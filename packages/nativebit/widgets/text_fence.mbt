///|
/// Adds what stands for a code block to the parent it is given. The last argument reads how wide the
/// view is after a layout; what is wider scrolls sideways. The height may depend on the block, the
/// theme and that width only, so that a list can build the block again and find it as it was.
///
/// The selection takes it for one character, and a copy gives the source of the block.
pub type ShowFence = (Ui, @signal.Scope, @signal.NodeHandle, () -> Float) -> Unit

///|
/// The block as Markdown, between marks that are not in it.
fn TextFence::source(self : TextFence) -> String {
  let mut marks = "```"
  while self.block.code.contains(marks) {
    marks += "`"
  }
  "\{marks}\{self.block.language}\n\{self.block.code}\n\{marks}"
}

///|
fn TextViewBuild::fence(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  fence : TextFence,
) -> Unit {
  let scene = self.ui.scene()
  let (view, line) = self.wide_line(sc, parent)
  let sc = self.ui.driver.physical_scope(sc, view)
  let box = self.ui.add_box(sc, line, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    flex_shrink: 0.0,
  })
  (fence.show)(self.ui, sc, box, () => {
    scene.layout_rect(view.id()).map_or(0.0, rect => rect.w)
  })
  // One character as large as the box. Its own width is that of a letter of one point.
  let style = (w, h) => @engine.TextStyle::{
    font_size_pt: 1.0,
    color: @nb.Color::transparent(),
    wrap: false,
    format: @engine.TextFormat::new(line_height=h, letter_spacing=w),
  }
  let text = @signal.NodeHandle::text(
    sc,
    scene,
    0UL,
    object_character,
    style=style(1.0, 1.0),
    layout=@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
  )
  box.append(text) |> ignore
  self.ui.driver.set_ax_hidden(text, true) |> ignore
  let mut size : (Float, Float) = (0.0, 0.0)
  self.ui.driver.on_layout(box, _ => {
    guard scene.layout_rect(box.id()) is Some(rect) else { return false }
    let changed = size != (rect.w, rect.h)
    if changed {
      size = (rect.w, rect.h)
      scene.set_text_style(text.id(), style(rect.w, rect.h)) |> ignore
    }
    scene.set_layout_rect(text.id(), { ..rect, x: 0.0, y: 0.0, })
    changed
  })
  |> ignore
  self.add_leaf(sc, key, text)
}
