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
  @headless.menu_item_key(menu_id, item_id)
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
  @headless.menu_submenu_anchor_key(menu_id, item_id, sub_menu_id)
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
/// Truncate any submenu tail whose triggering parent item was deleted, disabled, or changed
/// away from pointing to that child submenu.
fn prune_invalid_levels(
  levels : Array[MenuLevel],
  get_items : (UInt64) -> Array[MenuItem],
) -> Array[MenuLevel] {
  let valid_len = @headless.menu_live_count(
    levels, menu_level_info, get_items, menu_item_info,
  )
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
fn menu_level_info(lvl : MenuLevel) -> @headless.MenuLevel {
  {
    menu_id: lvl.menu_id,
    active: lvl.active,
    parent_item_id: lvl.parent_item_id,
  }
}

///|
fn menu_item_info(item : MenuItem) -> @headless.MenuItem {
  let kind : @headless.MenuItemKind = match item.kind {
    Action(_) => Action
    Submenu(id) => Submenu(id)
    Separator => Separator
  }
  { id: item.id, label: item.label, disabled: item.disabled, kind, }
}

///|
fn[Msg] menu_row_skin(
  item : MenuItem,
  is_active : Bool,
  theme : Theme,
  row_h_f : Float,
) -> @element.Element[Msg] {
  if item.kind is Separator {
    return @element.div()
      .w(Pct(100.0))
      .h_pt(row_h_f)
      .flex_shrink(0.0)
      .align_items(Center)
      .justify_content(Center)
      .child(@element.div().w(Pct(100.0)).h_pt(1.0).bg(theme.border))
  }
  let row_bg = if is_active && !item.disabled {
    theme.bg_selected
  } else {
    theme.bg_elevated
  }
  let fg = if item.disabled { theme.text_disabled } else { theme.text_primary }
  let sub_fg = if item.disabled {
    theme.text_disabled
  } else if is_active {
    theme.text_primary
  } else {
    theme.text_muted
  }
  let row_kids : Array[@element.Element[Msg]] = [
    @element.text(item.label, size_pt=theme.font_size_pt, color=fg, wrap=false)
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
  let row = @element.div()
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
  if !item.disabled && !is_active {
    row.hover_bg(theme.bg_hover)
  } else {
    row
  }
}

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
  let row_h_f = Float::from_double(theme.row_h_pt)
  @headless.menu_view(
    model.levels.map(menu_level_info),
    fn(event) {
      lift(
        match event {
          SetActive(d, row) => SetActive(d, row)
          Activate(d, row) => Activate(d, row)
          ActivateItem(menu_id, item_id) => ActivateItem(menu_id, item_id)
          OpenSub(d) => OpenSub(d)
          Back(d) => Back(d)
          Dismiss(d, reason) => Dismiss(d, reason)
        },
      )
    },
    root_anchor_key,
    get_items,
    menu_item_info,
    (item, active) => menu_row_skin(item, active, theme, row_h_f),
    fn(count) {
      let list_h = Float::from_double(count.to_double() * theme.row_h_pt)
      @element.div()
      .col()
      .w_pt(width_pt)
      .h_pt(list_h + 10.0)
      .padding(4.0)
      .radius(theme.radius_pt)
      .bg(theme.bg_elevated)
      .border(1.0, theme.border)
      .overflow(Clip)
      .focus_outline(2.0, theme.focus_ring, offset_pt=1.0)
    },
    row_h_pt=theme.row_h_pt,
    root_placement~,
    topmost~,
  )
}
