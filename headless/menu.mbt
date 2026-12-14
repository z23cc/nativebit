///|
pub(all) enum MenuItemKind {
  Action
  Submenu(UInt64)
  Separator
}

///|
/// The information needed to wire a caller-defined row into the menu.
pub(all) struct MenuItem {
  id : UInt64
  label : String
  disabled : Bool
  kind : MenuItemKind
}

///|
pub(all) struct MenuLevel {
  menu_id : UInt64
  active : Int32
  parent_item_id : UInt64
}

///|
#derive(Eq, Debug)
pub(all) enum MenuEvent {
  SetActive(Int32, Int32)
  Activate(Int32, Int32)
  ActivateItem(UInt64, UInt64)
  OpenSub(Int32)
  Back(Int32)
  Dismiss(Int32, @element.DismissReason)
}

///|
fn[Item] menu_has_submenu(
  items : Array[Item],
  item_info : (Item) -> MenuItem,
  parent_item_id : UInt64,
  child_menu_id : UInt64,
) -> Bool {
  for item in items {
    let info = item_info(item)
    if info.id == parent_item_id {
      return !info.disabled && info.kind is Submenu(id) && id == child_menu_id
    }
  }
  false
}

///|
/// Count the open levels whose parent links are still valid.
pub fn[Level, Item] menu_live_count(
  levels : Array[Level],
  level_info : (Level) -> MenuLevel,
  get_items : (UInt64) -> Array[Item],
  item_info : (Item) -> MenuItem,
) -> Int32 {
  let mut live_count = levels.length().min(1)
  while live_count < levels.length() {
    let child = level_info(levels[live_count])
    if !menu_has_submenu(
        get_items(level_info(levels[live_count - 1]).menu_id),
        item_info,
        child.parent_item_id,
        child.menu_id,
      ) {
      break
    }
    live_count = live_count + 1
  }
  live_count
}

///|
/// Deterministic scoped key for a non-submenu menu item row inside `menu_id`
/// (avoids global key collisions).
pub fn menu_item_key(menu_id : UInt64, item_id : UInt64) -> UInt64 {
  let mixed = ((menu_id ^ 0x4D454E555F49544DUL) * 0x100000001b3UL) ^ item_id
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// Deterministic scoped key for an enabled `Submenu(sub_menu_id)` row inside `menu_id`.
/// Uses a distinct salt from `menu_item_key` so disabling, deleting, or changing the item's
/// kind/target automatically invalidates the child submenu's `anchor_key` and triggers
/// `AnchorLost` for the invalid submenu.
pub fn menu_submenu_anchor_key(
  menu_id : UInt64,
  item_id : UInt64,
  sub_menu_id : UInt64,
) -> UInt64 {
  let h1 = ((menu_id ^ 0x5355425F414E4348UL) * 0x100000001b3UL) ^ item_id
  let mixed = (h1 * 0x100000001b3UL) ^ sub_menu_id
  if mixed == 0UL {
    2UL
  } else {
    mixed
  }
}

///|
let menu_cmd_right : UInt32 = 1U

///|
let menu_cmd_left : UInt32 = 2U

///|
/// Render caller-owned menu levels as overlays. Supply non-interactive skin
/// elements, with rows matching `row_h_pt` and the panel sized for its row count.
/// The caller handles the emitted events and feeds the updated levels back in.
pub fn[Item, Msg] menu_view(
  levels : Array[MenuLevel],
  lift : (MenuEvent) -> Msg,
  root_anchor_key : UInt64,
  get_items : (UInt64) -> Array[Item],
  item_info : (Item) -> MenuItem,
  row_skin : (Item, Bool) -> @element.Element[Msg],
  panel_skin : (Int32) -> @element.Element[Msg],
  row_h_pt~ : Double,
  root_placement~ : @engine.Placement = BottomStart,
  topmost~ : Bool = false,
) -> Array[@element.OverlayEntry[Msg]] {
  let out : Array[@element.OverlayEntry[Msg]] = []
  if levels.is_empty() {
    return out
  }
  let right_chord = @engine.chord_key(0U, @engine.vk_right)
  let left_chord = @engine.chord_key(0U, @engine.vk_left)
  let root_nav_bindings : Array[(UInt32, UInt32)] = [
    (right_chord, menu_cmd_right),
  ]
  let sub_nav_bindings : Array[(UInt32, UInt32)] = [
    (right_chord, menu_cmd_right),
    (left_chord, menu_cmd_left),
  ]

  let live_count = menu_live_count(levels, level => level, get_items, item_info)

  for depth = 0; depth < live_count; depth = depth + 1 {
    let lvl = levels[depth]
    let d = depth
    let items = get_items(lvl.menu_id)
    let eff_active = if items.is_empty() || lvl.active < 0 {
      -1
    } else if lvl.active >= items.length() {
      items.length() - 1
    } else {
      lvl.active
    }
    let row_els : Array[@element.Element[Msg]] = Array(capacity=items.length())
    for i = 0; i < items.length(); i = i + 1 {
      let item = items[i]
      let info = item_info(item)
      let row_k = match info.kind {
        Submenu(sub_id) if !info.disabled =>
          menu_submenu_anchor_key(lvl.menu_id, info.id, sub_id)
        _ => menu_item_key(lvl.menu_id, info.id)
      }
      let row = row_skin(item, i == eff_active).key(row_k)
      let row = if info.kind is Separator {
        row
      } else {
        let row = row.ax(role=MenuItem, label=info.label)
        if info.disabled {
          row.disabled()
        } else {
          row.on_click(lift(ActivateItem(lvl.menu_id, info.id)))
        }
      }
      row_els.push(row)
    }

    let panel = panel_skin(items.length())
      .key(lvl.menu_id ^ 0x4D454E555F424F58UL)
      .ax(role=Menu)
      .focusable()
      .active_descendant(
        0UL,
        items.length(),
        eff_active,
        row_h_pt,
        fn(r) { lift(SetActive(d, r)) },
        on_activate=fn(r) { lift(Activate(d, r)) },
      )
      .keymap(if depth == 0 { root_nav_bindings } else { sub_nav_bindings }, fn(
        cmd,
      ) {
        if cmd == menu_cmd_right {
          lift(OpenSub(d))
        } else {
          lift(Back(d))
        }
      })
      .children(row_els)

    let is_root = depth == 0
    let parent_id = if is_root { 0UL } else { levels[depth - 1].menu_id }
    let anchor_k = if is_root {
      root_anchor_key
    } else {
      menu_submenu_anchor_key(parent_id, lvl.parent_item_id, lvl.menu_id)
    }
    let pl : @engine.Placement = if is_root {
      root_placement
    } else {
      RightStart
    }
    out.push(
      @element.overlay_entry(
        lvl.menu_id,
        panel,
        modal=false,
        topmost~,
        dismiss_on_outside=is_root,
        autofocus=true,
        restore_focus=true,
        logical_parent_id=parent_id,
        anchor_key=anchor_k,
        placement=pl,
        gap_pt=4.0,
        margin_pt=8.0,
        on_dismiss=fn(reason) { lift(Dismiss(d, reason)) },
      ),
    )
  }
  // Let the overlay resolver emit AnchorLost for the first invalid submenu.
  if live_count < levels.length() {
    let cut = live_count
    let orphaned = levels[cut]
    let parent_id = levels[cut - 1].menu_id
    let missing_anchor = menu_submenu_anchor_key(
      parent_id,
      orphaned.parent_item_id,
      orphaned.menu_id,
    )
    let sentinel = @element.div()
      .key(orphaned.menu_id ^ 0x4F525048414E5F53UL)
      .w_pt(0.0)
      .h_pt(0.0)
    out.push(
      @element.overlay_entry(
        orphaned.menu_id,
        sentinel,
        modal=false,
        topmost~,
        dismiss_on_outside=false,
        autofocus=false,
        restore_focus=false,
        logical_parent_id=parent_id,
        anchor_key=missing_anchor,
        placement=RightStart,
        gap_pt=4.0,
        margin_pt=8.0,
        on_dismiss=fn(reason) { lift(Dismiss(cut, reason)) },
      ),
    )
  }
  out
}
