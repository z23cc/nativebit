///|
/// What a menu row does: run a command, open a submenu, or separate groups of rows.
#derive(Eq, Debug)
pub(all) enum MenuItemKind {
  Action(UInt32)
  Submenu(UInt64)
  Separator
}

///|
#derive(Eq, Debug)
pub(all) enum MenuMark {
  Check(@signal.AxCheck)
  Radio(Bool)
}

///|
/// One row of a menu. `id` names the row inside its menu, also across reorders. `checked` is
/// `None` for a row that is not a setting; a menu with one that is keeps room for the mark.
#derive(Eq, Debug)
pub(all) struct MenuItem {
  id : UInt64
  label : String
  shortcut_label : String
  disabled : Bool
  checked : MenuMark?
  kind : MenuItemKind
}

///|
pub fn menu_action(
  id : UInt64,
  label : String,
  command : UInt32,
  shortcut_label~ : String = "",
  disabled~ : Bool = false,
  checked? : MenuMark,
) -> MenuItem {
  { id, label, shortcut_label, disabled, checked, kind: Action(command), }
}

///|
pub fn menu_submenu(
  id : UInt64,
  label : String,
  submenu_id : UInt64,
  disabled~ : Bool = false,
) -> MenuItem {
  {
    id,
    label,
    shortcut_label: "▸",
    disabled,
    checked: None,
    kind: Submenu(submenu_id),
  }
}

///|
pub fn menu_separator(id : UInt64) -> MenuItem {
  {
    id,
    label: "",
    shortcut_label: "",
    disabled: true,
    checked: None,
    kind: Separator,
  }
}

///|
/// The unmodified chord a label is typed ahead by, `0` when it does not start with an ASCII
/// letter or digit: chords know no other characters.
fn first_letter_chord(label : String) -> UInt32 {
  guard label.iter().next() is Some(ch) &&
    (ch is ('a'..<='z') || ch is ('A'..<='Z') || ch is ('0'..<='9')) else {
    return 0U
  }
  @engine.chord_char(0U, ch)
}

///|
/// The next index after `from` that answers `chord`, going round once; `-1` for none.
fn type_ahead_next(
  chords : Array[UInt32],
  from : Int32,
  chord : UInt32,
) -> Int32 {
  let n = chords.length()
  let start = if from < 0 || from >= n { n - 1 } else { from }
  for i in 1..<=n {
    let at = (start + i) % n
    if chords[at] == chord {
      return at
    }
  }
  -1
}

///|
/// One open level: the menu shown, its active row (`-1` for none) and the row of the level
/// above that opened it (`0` at the root).
#derive(Eq, Debug)
pub(all) struct MenuLevel {
  menu_id : UInt64
  active : Int32
  parent_item_id : UInt64
}

///|
/// A menu's state, owned by the caller: the open levels, root first. Closed when empty.
#derive(Eq, Debug)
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
/// Input to `menu_update`. Depths count from the root, `0`.
#derive(Eq, Debug)
pub(all) enum MenuEvent {
  /// Opens the root menu with this id, on its first selectable row.
  Open(UInt64)
  /// Proposes a row as active at a depth; separators and disabled rows are skipped.
  SetActive(Int32, Int32)
  /// Runs or opens the row at a depth.
  Activate(Int32, Int32)
  /// Runs or opens the row with this id in the open menu with this id (a pointer press).
  ActivateItem(UInt64, UInt64)
  /// Opens the submenu of the active row at a depth.
  OpenSub(Int32)
  /// Closes the levels from a depth down (never the root).
  Back(Int32)
  /// A layer asked level `depth` to close.
  Dismiss(Int32, @signal.DismissReason)
}

///|
#derive(Eq, Debug)
pub(all) enum MenuOutcome {
  Idle
  Picked(UInt32)
  Closed
}

///|
/// The scene key of a row that opens no submenu, scoped by its menu.
pub fn menu_item_key(menu_id : UInt64, item_id : UInt64) -> UInt64 {
  let mixed = ((menu_id ^ 0x4D454E555F49544DUL) * 0x100000001b3UL) ^ item_id
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// The scene key of an enabled row that opens `sub_menu_id`, and the anchor of that submenu.
/// Disabling the row, removing it or pointing it elsewhere changes the key, so the open
/// submenu loses its anchor and closes.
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
/// The scene key of a row: the submenu anchor key for an enabled submenu row.
fn menu_row_key(menu_id : UInt64, item : MenuItem) -> UInt64 {
  match item.kind {
    Submenu(sub) if !item.disabled =>
      menu_submenu_anchor_key(menu_id, item.id, sub)
    _ => menu_item_key(menu_id, item.id)
  }
}

///|
fn menu_selectable(item : MenuItem) -> Bool {
  !item.disabled && !(item.kind is Separator)
}

///|
fn menu_first_selectable(items : Array[MenuItem]) -> Int32 {
  for i, item in items {
    if menu_selectable(item) {
      return i
    }
  }
  -1
}

///|
/// The row that becomes active when `proposed` is asked for from `prev`.
fn menu_next_active(
  items : Array[MenuItem],
  prev : Int32,
  proposed : Int32,
) -> Int32 {
  let n = items.length()
  if n == 0 {
    return -1
  }
  let target = proposed.clamp(min=0, max=n - 1)
  if menu_selectable(items[target]) {
    return target
  }
  // Home and End onto a separator or a disabled row land on the nearest selectable edge row.
  if target == 0 && prev > 1 {
    let first = menu_first_selectable(items)
    if first >= 0 {
      return first
    }
  }
  if target == n - 1 && prev >= 0 && n - 1 - prev > 1 {
    for i = n - 1; i >= 0; i = i - 1 {
      if menu_selectable(items[i]) {
        return i
      }
    }
  }
  let step = if target >= prev { 1 } else { -1 }
  for i = target + step; i >= 0 && i < n; i = i + step {
    if menu_selectable(items[i]) {
      return i
    }
  }
  // Nothing past the edge: stay put, or search the other way.
  if prev >= 0 && prev < n && menu_selectable(items[prev]) {
    return prev
  }
  for i = target - step; i >= 0 && i < n; i = i - step {
    if menu_selectable(items[i]) {
      return i
    }
  }
  -1
}

///|
/// How many levels, from the root, are still opened by an enabled row of the level above
/// that points at them.
pub fn menu_live_count(
  levels : Array[MenuLevel],
  items : (UInt64) -> Array[MenuItem],
) -> Int32 {
  let mut live = levels.length().min(1)
  while live < levels.length() {
    let child = levels[live]
    let parent = items(levels[live - 1].menu_id)
    let ok = parent
      .iter()
      .any(item => {
        item.id == child.parent_item_id &&
        !item.disabled &&
        item.kind is Submenu(sub) &&
        sub == child.menu_id
      })
    if !ok {
      break
    }
    live = live + 1
  }
  live
}

///|
fn menu_prefix(levels : Array[MenuLevel], count : Int32) -> Array[MenuLevel] {
  levels[0:count.clamp(min=0, max=levels.length())].to_owned()
}

///|
/// Truncates a submenu tail whose opening row was removed, disabled or pointed elsewhere.
pub fn menu_reconcile(
  model : MenuModel,
  items : (UInt64) -> Array[MenuItem],
) -> (MenuModel, MenuOutcome) {
  let live = menu_live_count(model.levels, items)
  if live == model.levels.length() {
    (model, Idle)
  } else if live == 0 {
    (MenuModel::closed(), Closed)
  } else {
    ({ levels: menu_prefix(model.levels, live), }, Idle)
  }
}

///|
/// The pure state change of a nested menu; `model` is never changed in place.
pub fn menu_update(
  model : MenuModel,
  ev : MenuEvent,
  items : (UInt64) -> Array[MenuItem],
) -> (MenuModel, MenuOutcome) {
  let live = menu_live_count(model.levels, items)
  let m : MenuModel = if live == model.levels.length() {
    model
  } else {
    { levels: menu_prefix(model.levels, live), }
  }
  let depth_ok = (d : Int32) => d >= 0 && d < m.levels.length()
  match ev {
    Open(root) =>
      (
        {
          levels: [
            {
              menu_id: root,
              active: menu_first_selectable(items(root)),
              parent_item_id: 0UL,
            },
          ],
        },
        Idle,
      )
    SetActive(d, row) => {
      guard depth_ok(d) else { return (m, Idle) }
      let lvl = m.levels[d]
      let next = menu_next_active(items(lvl.menu_id), lvl.active, row)
      if next == lvl.active {
        return (m, Idle)
      }
      let levels = m.levels.copy()
      levels[d] = { ..lvl, active: next, }
      ({ levels, }, Idle)
    }
    Activate(d, row) => {
      guard depth_ok(d) else { return (m, Idle) }
      let lvl = m.levels[d]
      let rows = items(lvl.menu_id)
      guard row >= 0 && row < rows.length() && menu_selectable(rows[row]) else {
        return (m, Idle)
      }
      match rows[row].kind {
        Action(cmd) => (MenuModel::closed(), Picked(cmd))
        Submenu(sub) => {
          let levels = menu_prefix(m.levels, d + 1)
          levels[d] = { ..lvl, active: row, }
          // A submenu that points back at an open level opens nothing.
          if levels.iter().any(l => l.menu_id == sub) {
            return ({ levels, }, Idle)
          }
          levels.push({
            menu_id: sub,
            active: menu_first_selectable(items(sub)),
            parent_item_id: rows[row].id,
          })
          ({ levels, }, Idle)
        }
        Separator => (m, Idle)
      }
    }
    ActivateItem(menu_id, item_id) => {
      let d = match m.levels.search_by(l => l.menu_id == menu_id) {
        Some(d) => d
        None => return (m, Idle)
      }
      match items(menu_id).search_by(item => item.id == item_id) {
        Some(row) => menu_update(m, Activate(d, row), items)
        None => (m, Idle)
      }
    }
    OpenSub(d) => {
      guard depth_ok(d) else { return (m, Idle) }
      let lvl = m.levels[d]
      let rows = items(lvl.menu_id)
      guard lvl.active >= 0 &&
        lvl.active < rows.length() &&
        menu_selectable(rows[lvl.active]) &&
        rows[lvl.active].kind is Submenu(_) else {
        return (m, Idle)
      }
      menu_update(m, Activate(d, lvl.active), items)
    }
    Back(d) => {
      guard d > 0 && d < m.levels.length() else { return (m, Idle) }
      ({ levels: menu_prefix(m.levels, d), }, Idle)
    }
    Dismiss(d, reason) => {
      guard !m.levels.is_empty() else { return (m, Idle) }
      // An outside press closes the whole chain; Cancel the level it reached (the topmost
      // when the depth is gone); a lost anchor the level that lost it.
      let cut = match reason {
        OutsideClick => 0
        Cancel => if depth_ok(d) { d } else { m.levels.length() - 1 }
        AnchorLost => {
          guard depth_ok(d) else { return (m, Idle) }
          d
        }
      }
      if cut == 0 {
        (MenuModel::closed(), Closed)
      } else {
        ({ levels: menu_prefix(m.levels, cut), }, Idle)
      }
    }
  }
}

///|
fn choice_keys(
  chords : Array[UInt32],
  current : () -> Int32,
  activate : (Int32) -> Unit,
) -> Array[(UInt32, () -> Unit)] {
  let keys : Array[(UInt32, () -> Unit)] = []
  for chord in chords {
    if chord != 0U && !keys.iter().any(k => k.0 == chord) {
      keys.push(
        (chord, () => activate(type_ahead_next(chords, current(), chord))),
      )
    }
  }
  keys
}
