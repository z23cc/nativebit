///|
/// A box whose texts select together. Put texts in `node`. `region` reads and sets the selection.
pub struct Selectable {
  node : @signal.NodeHandle
  region : @signal.TextRegion
}

///|
let selection_menu_id : UInt64 = 0x53454C4D454E55UL

///|
/// A box in which the user selects read-only text, across every `Ui::text` and `Ui::rich_text` in
/// it, in the order they were added.
///
/// A drag selects, a double click takes a word and a triple click a paragraph, up to the line breaks
/// that are in the text, and the drag goes on by them. Shift+click extends, and a drag past the edge
/// of a scroll area scrolls it. A press on a link follows the link, and a drag that starts on one
/// selects. With focus in the box the primary modifier with A selects everything and with C copies,
/// Shift+Left and Shift+Right extend by a character as a reader counts them, with Alt by word,
/// Shift+Up and Shift+Down by a line on screen, and Escape clears. In a layer that Escape closes, it
/// takes another press to close it.
///
/// Each text is a line of the copy. Controls and text fields in the box are left out, and
/// `SceneDriver::skip_selection` leaves out more. A window has one selection, and
/// `@signal.TextRegion` says how long it lasts.
///
/// `menu` opens a menu with Copy and Select all on a secondary press, under a layered root. A press
/// on a control or a field in the box is its own.
/// `on_copy` hears whether the host copied.
pub fn Ui::selectable(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  layout~ : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  },
  label~ : String = "",
  menu~ : Bool = true,
  copy_label? : String,
  select_all_label? : String,
  on_copy? : (@signal.ClipboardResult) -> Unit,
) -> Selectable {
  let node = self.add_box(sc, parent, key, layout~)
  let region = self.driver.text_region(
    node,
    color=() => self.palette.get().selection(),
    on_copy?,
  )
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  if !label.is_empty() {
    self.driver.set_ax_label(node, label) |> ignore
  }
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=2.0,
        ),
      },
    ]
  })
  if menu {
    self.selection_menu(sc, region, copy_label, select_all_label)
  }
  { node, region, }
}

///|
/// The menu of a region of selectable text.
fn Ui::selection_menu(
  self : Ui,
  sc : @signal.Scope,
  region : @signal.TextRegion,
  copy_label : String?,
  select_all_label : String?,
) -> Unit {
  let pm = self.driver.primary_mod()
  let keys = (c : Char) => chord_label(@engine.chord_char(pm, c), pm)
  self.context_menu(
    sc,
    region.node,
    selection_menu_id,
    sc.signal(MenuModel::closed()),
    _ => {
      [
        menu_action(
          1UL,
          copy_label.unwrap_or_else(() => self.word(Copy, "Copy")),
          1U,
          shortcut_label=keys('c'),
          disabled=!region.has_selection(),
        ),
        menu_action(
          2UL,
          select_all_label.unwrap_or_else(() => {
            self.word(SelectAll, "Select all")
          }),
          2U,
          shortcut_label=keys('a'),
        ),
      ]
    },
    command => if command == 1U { region.copy() } else { region.select_all() },
    on_open=() => region.take_focus(),
    accepts=(x, y) => region.takes_press(x, y),
  )
  |> ignore
}
