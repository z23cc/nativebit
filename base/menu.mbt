///|
/// Thin controlled Menu / Submenu / Popover primitive (`docs/phase2-batch2-spec.md` §2.5).
/// Zero closures in `Model`; `menu_view` returns `Array[OverlayEntry[Msg]]` composed into
/// `element::layer_stack`.
///
/// Key invariants:
/// - Root level (`d == 0`) sets `dismiss_on_outside = true`; child submenus (`d > 0`) set
///   `dismiss_on_outside = false` and `logical_parent_id = levels[d - 1].menu_id` so clicking
///   parent items acts directly, clicking outside ALL menus closes the entire chain once,
///   and Cancel (`Esc` / `Cmd+.`) closes strictly the topmost open level.
/// - Separators and disabled items occupy exact `theme.row_h_pt` and are skipped during AD navigation.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum MenuItemKind {
  Action(UInt32)
  Submenu(UInt64)
  Separator
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct MenuItem {
  id : UInt64
  label : String
  shortcut_label : String
  disabled : Bool
  kind : MenuItemKind
}

///|
pub fn menu_action(
  id : UInt64,
  label : String,
  command : UInt32,
  shortcut_label~ : String = "",
  disabled~ : Bool = false,
) -> MenuItem {
  { id, label, shortcut_label, disabled, kind: Action(command), }
}

///|
pub fn menu_submenu(
  id : UInt64,
  label : String,
  submenu_id : UInt64,
  disabled~ : Bool = false,
) -> MenuItem {
  { id, label, shortcut_label: "▸", disabled, kind: Submenu(submenu_id), }
}

///|
pub fn menu_separator(id : UInt64) -> MenuItem {
  { id, label: "", shortcut_label: "", disabled: true, kind: Separator, }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct MenuLevel {
  menu_id : UInt64
  active : Int32
  parent_item_id : UInt64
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
/// `AnchorLost` in the same frame to permanently truncate `MenuModel.levels`.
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
/// Synchronously reconcile `MenuModel` against updated menu items, permanently truncating
/// any submenu tail whose triggering parent item was deleted, disabled, or retargeted.
pub fn menu_reconcile(
  model : MenuModel,
  get_items : (UInt64) -> Array[MenuItem],
) -> (MenuModel, MenuOutcome) {
  let live_levels = prune_invalid_levels(model.levels, get_items)
  if live_levels.length() == model.levels.length() {
    (model, Idle)
  } else if live_levels.is_empty() {
    ({ levels: [], }, Closed)
  } else {
    ({ levels: live_levels, }, Idle)
  }
}

///|
fn is_valid_submenu_link(
  parent_items : Array[MenuItem],
  parent_item_id : UInt64,
  child_menu_id : UInt64,
) -> Bool {
  for it in parent_items {
    if it.id == parent_item_id {
      if !is_menu_item_selectable(it) {
        return false
      }
      match it.kind {
        Submenu(sub_id) => return sub_id == child_menu_id
        _ => return false
      }
    }
  }
  false
}

///|
/// Truncate any submenu tail whose triggering parent item was deleted, disabled, or changed
/// away from pointing to that child submenu.
fn prune_invalid_levels(
  levels : Array[MenuLevel],
  get_items : (UInt64) -> Array[MenuItem],
) -> Array[MenuLevel] {
  if levels.length() <= 1 {
    return levels
  }
  let mut valid_len = 1
  while valid_len < levels.length() {
    let parent_lvl = levels[valid_len - 1]
    let child_lvl = levels[valid_len]
    let parent_items = get_items(parent_lvl.menu_id)
    if !is_valid_submenu_link(
        parent_items,
        child_lvl.parent_item_id,
        child_lvl.menu_id,
      ) {
      break
    }
    valid_len = valid_len + 1
  }
  if valid_len == levels.length() {
    levels
  } else {
    copy_levels_prefix(levels, valid_len)
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct MenuModel {
  levels : Array[MenuLevel]
}

///|
pub fn MenuModel::closed() -> MenuModel {
  { levels: [], }
}

///|
pub fn MenuModel::is_open(self : MenuModel) -> Bool {
  !self.levels.is_empty()
}

///|
#derive(Eq, Debug)
pub(all) enum MenuEvent {
  Open(UInt64)
  SetActive(Int32, Int32)
  Activate(Int32, Int32)
  ActivateItem(UInt64, UInt64)
  OpenSub(Int32)
  Back(Int32)
  Dismiss(Int32, @element.DismissReason)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum MenuOutcome {
  Idle
  Picked(UInt32)
  Closed
}

///|
fn is_menu_item_selectable(item : MenuItem) -> Bool {
  !item.disabled && !(item.kind is Separator)
}

///|
fn first_selectable_menu_item(items : Array[MenuItem]) -> Int32 {
  for i = 0; i < items.length(); i = i + 1 {
    if is_menu_item_selectable(items[i]) {
      return i
    }
  }
  -1
}

///|
fn resolve_next_menu_active(
  items : Array[MenuItem],
  prev_active : Int32,
  proposed : Int32,
) -> Int32 {
  let n = items.length()
  if n == 0 {
    return -1
  }
  let target = proposed.clamp(min=0, max=n - 1)
  if is_menu_item_selectable(items[target]) {
    return target
  }
  // Home/End jump onto a leading/trailing separator or disabled item: land on the nearest edge selectable item.
  if target == 0 && prev_active > 1 {
    let first = first_selectable_menu_item(items)
    if first >= 0 {
      return first
    }
  }
  if target == n - 1 && prev_active >= 0 && n - 1 - prev_active > 1 {
    let mut back = n - 1
    while back >= 0 {
      if is_menu_item_selectable(items[back]) {
        return back
      }
      back = back - 1
    }
  }
  let step = if target >= prev_active { 1 } else { -1 }
  let mut idx = target + step
  while idx >= 0 && idx < n {
    if is_menu_item_selectable(items[idx]) {
      return idx
    }
    idx = idx + step
  }
  // If edge only has separators/disabled items, stay on previous selectable item (or search opposite).
  if prev_active >= 0 &&
    prev_active < n &&
    is_menu_item_selectable(items[prev_active]) {
    return prev_active
  }
  let mut back = target - step
  while back >= 0 && back < n {
    if is_menu_item_selectable(items[back]) {
      return back
    }
    back = back - step
  }
  -1
}

///|
fn copy_levels_prefix(
  levels : Array[MenuLevel],
  count : Int32,
) -> Array[MenuLevel] {
  let limit = if count < 0 {
    0
  } else if count > levels.length() {
    levels.length()
  } else {
    count
  }
  let out : Array[MenuLevel] = Array(capacity=limit)
  for i = 0; i < limit; i = i + 1 {
    out.push(levels[i])
  }
  out
}

///|
/// Pure state transition for nested menus (never mutates `model.levels` in place).
pub fn menu_update(
  model : MenuModel,
  ev : MenuEvent,
  get_items : (UInt64) -> Array[MenuItem],
) -> (MenuModel, MenuOutcome) {
  let live_levels = prune_invalid_levels(model.levels, get_items)
  let base_model : MenuModel = if live_levels.length() == model.levels.length() {
    model
  } else {
    { levels: live_levels, }
  }
  match ev {
    Open(root_id) => {
      let items = get_items(root_id)
      let first = first_selectable_menu_item(items)
      (
        { levels: [{ menu_id: root_id, active: first, parent_item_id: 0UL, }], },
        Idle,
      )
    }
    SetActive(depth, proposed_row) => {
      if depth < 0 || depth >= base_model.levels.length() {
        return (base_model, Idle)
      }
      let lvl = base_model.levels[depth]
      let items = get_items(lvl.menu_id)
      let next_active = resolve_next_menu_active(
        items,
        lvl.active,
        proposed_row,
      )
      if next_active == lvl.active {
        return (base_model, Idle)
      }
      let next_levels = copy_levels_prefix(
        base_model.levels,
        base_model.levels.length(),
      )
      next_levels[depth] = { ..lvl, active: next_active, }
      ({ levels: next_levels, }, Idle)
    }
    Activate(depth, row) => {
      if depth < 0 || depth >= base_model.levels.length() {
        return (base_model, Idle)
      }
      let lvl = base_model.levels[depth]
      let items = get_items(lvl.menu_id)
      if row < 0 ||
        row >= items.length() ||
        !is_menu_item_selectable(items[row]) {
        return (base_model, Idle)
      }
      match items[row].kind {
        Action(cmd) => ({ levels: [], }, Picked(cmd))
        Submenu(sub_id) => {
          let next_levels = copy_levels_prefix(base_model.levels, depth + 1)
          next_levels[depth] = { ..lvl, active: row, }
          // Prevent self-cycle if a submenu points to an already open ancestor
          for existing in next_levels {
            if existing.menu_id == sub_id {
              return ({ levels: next_levels, }, Idle)
            }
          }
          let sub_items = get_items(sub_id)
          next_levels.push({
            menu_id: sub_id,
            active: first_selectable_menu_item(sub_items),
            parent_item_id: items[row].id,
          })
          ({ levels: next_levels, }, Idle)
        }
        Separator => (base_model, Idle)
      }
    }
    ActivateItem(menu_id, item_id) => {
      let mut found_depth = -1
      for d = 0; d < base_model.levels.length(); d = d + 1 {
        if base_model.levels[d].menu_id == menu_id {
          found_depth = d
          break
        }
      }
      if found_depth < 0 {
        return (base_model, Idle)
      }
      let items = get_items(menu_id)
      let mut found_row = -1
      for i = 0; i < items.length(); i = i + 1 {
        if items[i].id == item_id {
          found_row = i
          break
        }
      }
      if found_row < 0 || !is_menu_item_selectable(items[found_row]) {
        return (base_model, Idle)
      }
      menu_update(base_model, Activate(found_depth, found_row), get_items)
    }
    OpenSub(depth) => {
      if depth < 0 || depth >= base_model.levels.length() {
        return (base_model, Idle)
      }
      let lvl = base_model.levels[depth]
      let items = get_items(lvl.menu_id)
      if lvl.active < 0 ||
        lvl.active >= items.length() ||
        !is_menu_item_selectable(items[lvl.active]) {
        return (base_model, Idle)
      }
      match items[lvl.active].kind {
        Submenu(_) =>
          menu_update(base_model, Activate(depth, lvl.active), get_items)
        _ => (base_model, Idle)
      }
    }
    Back(depth) => {
      if depth <= 0 || depth >= base_model.levels.length() {
        return (base_model, Idle)
      }
      let next_levels = copy_levels_prefix(base_model.levels, depth)
      ({ levels: next_levels, }, Idle)
    }
    Dismiss(depth, reason) =>
      match reason {
        OutsideClick =>
          if base_model.levels.is_empty() {
            (base_model, Idle)
          } else {
            ({ levels: [], }, Closed)
          }
        Cancel => {
          if base_model.levels.is_empty() {
            return (base_model, Idle)
          }
          let cut = if depth >= 0 && depth < base_model.levels.length() {
            depth
          } else {
            base_model.levels.length() - 1
          }
          let next_levels = copy_levels_prefix(base_model.levels, cut)
          if next_levels.is_empty() {
            ({ levels: [], }, Closed)
          } else {
            ({ levels: next_levels, }, Idle)
          }
        }
        AnchorLost => {
          if depth < 0 || depth >= base_model.levels.length() {
            return (base_model, Idle)
          }
          let next_levels = copy_levels_prefix(base_model.levels, depth)
          if next_levels.is_empty() {
            ({ levels: [], }, Closed)
          } else {
            ({ levels: next_levels, }, Idle)
          }
        }
      }
  }
}

///|
let menu_cmd_right : UInt32 = 1U

///|
let menu_cmd_left : UInt32 = 2U

///|
/// Render all open menu levels as ordered `OverlayEntry`s for `element::layer_stack`.
pub fn[Msg] menu_view(
  model : MenuModel,
  lift : (MenuEvent) -> Msg,
  theme : Theme,
  root_anchor_key : UInt64,
  get_items : (UInt64) -> Array[MenuItem],
  width_pt~ : Float = 220.0,
  root_placement~ : @engine.Placement = BottomStart,
  topmost~ : Bool = false,
) -> Array[@element.OverlayEntry[Msg]] {
  let out : Array[@element.OverlayEntry[Msg]] = []
  if model.levels.is_empty() {
    return out
  }
  let row_h_f = Float::from_double(theme.row_h_pt)
  let right_chord = @engine.chord_key(0U, @engine.vk_right)
  let left_chord = @engine.chord_key(0U, @engine.vk_left)
  let root_nav_bindings : Array[(UInt32, UInt32)] = [
    (right_chord, menu_cmd_right),
  ]
  let sub_nav_bindings : Array[(UInt32, UInt32)] = [
    (right_chord, menu_cmd_right),
    (left_chord, menu_cmd_left),
  ]

  let valid_levels = prune_invalid_levels(model.levels, get_items)
  for depth = 0; depth < valid_levels.length(); depth = depth + 1 {
    let lvl = valid_levels[depth]
    let items = get_items(lvl.menu_id)
    let eff_active = if items.is_empty() || lvl.active < 0 {
      -1
    } else if lvl.active >= items.length() {
      items.length() - 1
    } else {
      lvl.active
    }
    let d = depth
    let row_els : Array[@element.Element[Msg]] = Array(capacity=items.length())
    for i = 0; i < items.length(); i = i + 1 {
      let item = items[i]
      let row_idx = i
      let row_k = match item.kind {
        Submenu(sub_id) if !item.disabled =>
          menu_submenu_anchor_key(lvl.menu_id, item.id, sub_id)
        _ => menu_item_key(lvl.menu_id, item.id)
      }
      if item.kind is Separator {
        row_els.push(
          @element.div()
          .key(row_k)
          .w(Pct(100.0))
          .h_pt(row_h_f)
          .flex_shrink(0.0)
          .align_items(Center)
          .justify_content(Center)
          .child(@element.div().w(Pct(100.0)).h_pt(1.0).bg(theme.border)),
        )
      } else {
        let is_active = row_idx == eff_active
        let row_bg = if is_active && !item.disabled {
          theme.bg_selected
        } else {
          theme.bg_elevated
        }
        let fg = if item.disabled {
          theme.text_disabled
        } else {
          theme.text_primary
        }
        let sub_fg = if item.disabled {
          theme.text_disabled
        } else if is_active {
          theme.text_primary
        } else {
          theme.text_muted
        }
        let row_kids : Array[@element.Element[Msg]] = [
          @element.text(
            item.label,
            size_pt=theme.font_size_pt,
            color=fg,
            wrap=false,
          )
          .flex_grow(1.0)
          .overflow(Clip),
        ]
        if item.shortcut_label.length() > 0 {
          row_kids.push(
            @element.text(
              item.shortcut_label,
              size_pt=theme.label_size_pt,
              color=sub_fg,
              wrap=false,
            ).flex_shrink(0.0),
          )
        }
        let mut row_el = @element.div()
          .key(row_k)
          .ax(role=MenuItem, label=item.label)
          .row()
          .w(Pct(100.0))
          .h_pt(row_h_f)
          .flex_shrink(0.0)
          .padding(6.0)
          .gap(8.0)
          .align_items(Center)
          .radius(4.0)
          .bg(row_bg)
          .children(row_kids)
        if item.disabled {
          row_el = row_el.disabled()
        } else {
          if !is_active {
            row_el = row_el.hover_bg(theme.bg_hover)
          }
          row_el = row_el.on_click(lift(ActivateItem(lvl.menu_id, item.id)))
        }
        row_els.push(row_el)
      }
    }

    let list_h = Float::from_double(items.length().to_double() * theme.row_h_pt)
    let panel = @element.div()
      .key(lvl.menu_id ^ 0x4D454E555F424F58UL)
      .ax(role=Menu)
      .col()
      .w_pt(width_pt)
      .h_pt(list_h + 10.0)
      .padding(4.0)
      .radius(theme.radius_pt)
      .bg(theme.bg_elevated)
      .border(1.0, theme.border)
      .overflow(Clip)
      .focusable()
      .focus_outline(2.0, theme.focus_ring, offset_pt=1.0)
      .active_descendant(
        0UL,
        items.length(),
        eff_active,
        theme.row_h_pt,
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
    let parent_id = if is_root { 0UL } else { valid_levels[depth - 1].menu_id }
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
  // If external data removed/disabled/retargeted the parent submenu trigger without calling
  // `menu_reconcile`, emit a non-interactive 0x0 sentinel carrying the missing submenu anchor
  // key so `place_overlays_with_anchor_lost` immediately fires `Dismiss(cut, AnchorLost)` in
  // the same frame, permanently truncating `MenuModel.levels` before `Accepted` (preventing
  // zombie resurrection if the parent item is later restored).
  if valid_levels.length() < model.levels.length() && valid_levels.length() > 0 {
    let cut = valid_levels.length()
    let orphaned = model.levels[cut]
    let parent_id = valid_levels[cut - 1].menu_id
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
