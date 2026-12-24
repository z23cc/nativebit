///|
/// Reader actions never edit the source. Task indices count task markers in document order.
struct TextViewOptions {
  on_task : ((Int32, Bool) -> Unit)?
  on_image : ((@markdown.Image) -> Unit)?
  link_menu : Bool
  wrap_code : Bool
  show_language : Bool
  code_actions : ((@signal.Scope, @signal.NodeHandle, () -> @markdown.CodeBlock) -> Unit)?
  table_actions : ((@signal.Scope, @signal.NodeHandle, () -> @markdown.Table) -> Unit)?
}

///|
pub fn TextViewOptions::new(
  on_task? : (Int32, Bool) -> Unit,
  on_image? : (@markdown.Image) -> Unit,
  link_menu~ : Bool = false,
  wrap_code~ : Bool = false,
  show_language~ : Bool = true,
  code_actions? : (@signal.Scope, @signal.NodeHandle, () -> @markdown.CodeBlock) -> Unit,
  table_actions? : (@signal.Scope, @signal.NodeHandle, () -> @markdown.Table) -> Unit,
) -> TextViewOptions {
  {
    on_task,
    on_image,
    link_menu,
    wrap_code,
    show_language,
    code_actions,
    table_actions,
  }
}

///|
fn TextViewBuild::link_menu(
  self : TextViewBuild,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  link : @markdown.Link,
) -> Unit {
  let ui = self.ui
  let d = ui.driver
  guard d.layer_scope(sc) is Some(layer) else { return }
  let model = layer.signal(MenuModel::closed())
  let at = layer.signal((0.0F, 0.0F))
  let id = ui.next_key()
  let items = (_ : UInt64) => {
    [
      menu_action(1UL, ui.word(OpenLink, "Open link"), 1U),
      menu_action(2UL, ui.word(CopyLink, "Copy link address"), 2U),
    ]
  }
  let press = () => if !d.is_disabled_within(node) { (self.on_link)(link) }
  let open = (x : Float, y : Float) => {
    guard !d.is_disabled_within(node) else { return }
    at.set((x, y))
    model.set(menu_update(model.peek(), Open(id), items).0)
  }
  ui.menu_layers(
    layer,
    model,
    items,
    cmd => if cmd == 1U { press() } else { d.request_copy(link.url, _ => ()) },
    None,
    () => 0UL,
    () => ViewportOffset(at.get().0, at.get().1),
    220,
    true,
  )
  d.on_context_menu(node, open) |> ignore
  let keyboard = () => {
    if ui.scene().window_rect(node.id()) is Some(r) {
      open(r.x, r.y + r.h)
    }
  }
  d.on_keys(node, () => {
    [
      (return_chord(), press),
      (@engine.chord_key(@engine.mod_shift, @engine.vk_f10), keyboard),
    ]
  })
  |> ignore
}
