///|
test "the active menu row keeps every text at 4.5:1, on strong and on pale fills" {
  let light = @widgets.Palette::light()
  let dark = @widgets.Palette::dark()
  let palettes = [
    light,
    dark,
    { ..light, bg_selected: @nb.Color::rgb(235, 238, 249), },
    { ..dark, bg_selected: dark.bg_active, },
  ]
  for palette in palettes {
    let f = layered_fx()
    f.ui.set_palette(palette)
    let items = (_ : UInt64) => {
      [
        @widgets.menu_action(
          1UL,
          "Wrap",
          1U,
          shortcut_label="⌘W",
          checked=Check(On),
        ),
        @widgets.menu_action(2UL, "Zoom", 2U),
      ]
    }
    let model = f.scope.signal(@widgets.MenuModel::closed())
    f.ui.button(f.scope, f.root, 50UL, () => "Menu", () => ()) |> ignore
    f.ui.menu(f.scope, model, items, _ => (), anchor_key=50UL)
    f.frame()
    model.set(@widgets.menu_update(model.peek(), Open(100UL), items).0)
    f.frame()
    f.press(@engine.vk_down) |> ignore
    f.press(@engine.vk_up) |> ignore
    f.frame()
    let scene = f.scene()
    let row = scene.find_unique_by_key(@widgets.menu_item_key(100UL, 1UL))
    let bg = scene.resolved_paint(row).unwrap().bg
    assert_eq(bg, palette.bg_selected)
    let texts : Array[String] = []
    fn visit(parent : @engine.StableId) -> Unit raise {
      for id in scene.children_ids(parent) {
        match scene.text_of(id) {
          Some((text, style)) => {
            texts.push(text)
            assert_contrast(style.color, bg, text)
          }
          None => visit(id)
        }
      }
    }
    visit(row)
    assert_eq(texts, ["✓", "Wrap", "⌘W"])
  }
}
