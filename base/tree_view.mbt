///|
/// Controlled expandable tree (Phase 6.0) for small directory trees.
/// The app owns the preorder items (including each branch's expansion flag) and the selected
/// key; `TreeModel` only remembers the focused (active) row. `tree_update` reports
/// `Selected`/`Expand`/`Collapse` and the app applies them.
/// AX uses existing v3 semantics only: a `ListBox` of `ListOption(selected, active)` rows; each
/// branch row nests a `Button` named "Expand <label>" / "Collapse <label>". The wire allows the
/// expanded flag only on `ComboBox`, so expansion is conveyed by that button's name and depth is
/// not exported.

///|
#derive(Eq, Debug)
pub(all) enum TreeBranch {
  Leaf
  Collapsed
  Expanded
}

///|
/// One row of the flat preorder tree. `key` must be non-zero and unique; rows with key 0 are
/// inert. `depth` is clamped to `[0, previous depth + 1]`, the first row to 0. A `Collapsed`
/// row hides the following deeper rows; a `Collapsed` row with no children still emits
/// `Expand` so the app can load them lazily.
#derive(Eq, Debug)
pub(all) struct TreeItem {
  key : UInt64
  label : String
  depth : Int32
  branch : TreeBranch
  disabled : Bool
  icon : @engine.IconSource?
}

///|
pub fn TreeItem::new(
  key : UInt64,
  label : String,
  depth~ : Int32 = 0,
  branch~ : TreeBranch = Leaf,
  disabled~ : Bool = false,
  icon~ : @engine.IconSource? = None,
) -> TreeItem {
  { key, label, depth, branch, disabled, icon, }
}

///|
/// `active` is the focused row's key (0 = none). A stale or disabled key counts as none; a key
/// hidden under a collapsed ancestor resolves to its nearest visible ancestor.
#derive(Eq, Debug)
pub(all) struct TreeModel {
  active : UInt64
}

///|
pub fn TreeModel::new(active~ : UInt64 = 0UL) -> TreeModel {
  { active, }
}

///|
/// `SetActive(row)` / `Activate(row)` index the visible rows (from the runtime's
/// ActiveDescendant: Up/Down/PageUp/PageDown and Return). `Edge(last)` is Home/End. `Left`
/// collapses an expanded row, else moves to the nearest enabled ancestor; `Right` expands a
/// collapsed row, else moves to the first enabled visible descendant of an expanded one
/// (mirroring `Left`, a disabled child is skipped into its own subtree). `Confirm` is Space.
/// `Click(key)` is a row click or AX Press; `Toggle(key)` is the disclosure button.
#derive(Eq, Debug)
pub(all) enum TreeEvent {
  SetActive(Int32)
  Activate(Int32)
  Edge(Bool)
  Left
  Right
  Confirm
  Click(UInt64)
  Toggle(UInt64)
}

///|
#derive(Eq, Debug)
pub(all) enum TreeOutcome {
  Idle
  Selected(UInt64)
  Expand(UInt64)
  Collapse(UInt64)
}

///|
/// Normalized view of the items: clamped depths, the visible row indices in order, and each
/// item's visible position (-1 when hidden under a collapsed ancestor).
priv struct TreeLayout {
  depths : Array[Int32]
  visible : Array[Int32]
  pos : Array[Int32]
}

///|
fn tree_layout(items : Array[TreeItem]) -> TreeLayout {
  let n = items.length()
  let depths : Array[Int32] = Array::make(n, 0)
  let pos : Array[Int32] = Array::make(n, -1)
  let visible : Array[Int32] = []
  let mut prev = -1
  // Depth of the shallowest visible collapsed row whose subtree is being skipped (-1 = none).
  let mut hide = -1
  for i, item in items {
    let d = if item.depth < 0 {
      0
    } else if item.depth > prev + 1 {
      prev + 1
    } else {
      item.depth
    }
    depths[i] = d
    prev = d
    if hide >= 0 && d > hide {
      continue
    }
    hide = -1
    pos[i] = visible.length()
    visible.push(i)
    if item.branch is Collapsed {
      hide = d
    }
  }
  { depths, visible, pos, }
}

///|
fn tree_enabled(items : Array[TreeItem], i : Int32) -> Bool {
  i >= 0 && i < items.length() && !items[i].disabled && items[i].key != 0UL
}

///|
fn tree_find(items : Array[TreeItem], key : UInt64) -> Int32 {
  if key == 0UL {
    return -1
  }
  for i, item in items {
    if item.key == key {
      return i
    }
  }
  -1
}

///|
/// Index of the parent row of `i` (the nearest earlier row with a smaller depth), or -1.
fn tree_parent(layout : TreeLayout, i : Int32) -> Int32 {
  let d = layout.depths[i]
  for j = i - 1; j >= 0; j = j - 1 {
    if layout.depths[j] < d {
      return j
    }
  }
  -1
}

///|
/// The effective active row as an item index, or -1. A hidden key resolves to its nearest
/// visible ancestor; a missing or disabled one falls back to `selected` when it is visible
/// and enabled.
fn tree_active(
  items : Array[TreeItem],
  layout : TreeLayout,
  active : UInt64,
  selected : UInt64,
) -> Int32 {
  let mut i = tree_find(items, active)
  while i >= 0 && layout.pos[i] < 0 {
    i = tree_parent(layout, i)
  }
  if tree_enabled(items, i) {
    return i
  }
  let s = tree_find(items, selected)
  if s >= 0 && layout.pos[s] >= 0 && tree_enabled(items, s) {
    s
  } else {
    -1
  }
}

///|
/// First enabled visible row in positions `[lo, hi)`, scanning backward when `backward`; -1 if
/// none.
fn tree_scan(
  items : Array[TreeItem],
  layout : TreeLayout,
  lo : Int32,
  hi : Int32,
  backward : Bool,
) -> Int32 {
  let lo = if lo < 0 { 0 } else { lo }
  let hi = if hi > layout.visible.length() {
    layout.visible.length()
  } else {
    hi
  }
  for k = 0; k < hi - lo; k = k + 1 {
    let p = if backward { hi - 1 - k } else { lo + k }
    if tree_enabled(items, layout.visible[p]) {
      return layout.visible[p]
    }
  }
  -1
}

///|
/// Moves from visible position `from` (-1 = none) toward `target`: the farthest enabled row
/// not past the target, else the nearest enabled row beyond it, else stays (-1 when `from` is
/// none and nothing is enabled).
fn tree_step(
  items : Array[TreeItem],
  layout : TreeLayout,
  from : Int32,
  target : Int32,
) -> Int32 {
  let n = layout.visible.length()
  if n == 0 {
    return -1
  }
  let target = target.clamp(min=0, max=n - 1)
  if from < 0 {
    let a = tree_scan(items, layout, target, n, false)
    return if a >= 0 { a } else { tree_scan(items, layout, 0, target, true) }
  }
  if target == from {
    return layout.visible[from]
  }
  let back = if target > from {
    tree_scan(items, layout, from + 1, target + 1, true)
  } else {
    tree_scan(items, layout, target, from, false)
  }
  if back >= 0 {
    return back
  }
  let beyond = if target > from {
    tree_scan(items, layout, target + 1, n, false)
  } else {
    tree_scan(items, layout, 0, target, true)
  }
  if beyond >= 0 {
    beyond
  } else {
    layout.visible[from]
  }
}

///|
fn tree_focus(items : Array[TreeItem], i : Int32) -> TreeModel {
  { active: if i >= 0 { items[i].key } else { 0UL }, }
}

///|
fn tree_select(items : Array[TreeItem], i : Int32) -> (TreeModel, TreeOutcome) {
  (tree_focus(items, i), Selected(items[i].key))
}

///|
fn tree_toggle(items : Array[TreeItem], i : Int32) -> (TreeModel, TreeOutcome) {
  match items[i].branch {
    Leaf => (tree_focus(items, i), Idle)
    Collapsed => (tree_focus(items, i), Expand(items[i].key))
    Expanded => (tree_focus(items, i), Collapse(items[i].key))
  }
}

///|
/// Pure transition. `selected` seeds the active row when the model has none; items may change
/// between frames. The returned model always names the effective active row (or 0).
/// Collapsing a row moves focus to it, so a collapsed ancestor of the focused row takes focus.
pub fn tree_update(
  model : TreeModel,
  event : TreeEvent,
  items : Array[TreeItem],
  selected : UInt64,
) -> (TreeModel, TreeOutcome) {
  let layout = tree_layout(items)
  let cur = tree_active(items, layout, model.active, selected)
  let cur_pos = if cur >= 0 { layout.pos[cur] } else { -1 }
  let stay : (TreeModel, TreeOutcome) = (tree_focus(items, cur), Idle)
  match event {
    SetActive(row) =>
      (tree_focus(items, tree_step(items, layout, cur_pos, row)), Idle)
    Activate(row) =>
      if row >= 0 &&
        row < layout.visible.length() &&
        tree_enabled(items, layout.visible[row]) {
        tree_select(items, layout.visible[row])
      } else {
        stay
      }
    Edge(last) => {
      let i = tree_scan(items, layout, 0, layout.visible.length(), last)
      if i >= 0 {
        (tree_focus(items, i), Idle)
      } else {
        stay
      }
    }
    Confirm => if cur >= 0 { tree_select(items, cur) } else { stay }
    Right =>
      if cur < 0 {
        stay
      } else {
        match items[cur].branch {
          Collapsed => tree_toggle(items, cur)
          Leaf => stay
          Expanded => {
            let d = layout.depths[cur]
            let mut end = cur + 1
            while end < items.length() && layout.depths[end] > d {
              end = end + 1
            }
            // Visible descendants occupy the positions right after `cur`.
            let last_pos = if end > cur + 1 {
              let mut p = -1
              for j = cur + 1; j < end; j = j + 1 {
                if layout.pos[j] >= 0 {
                  p = layout.pos[j]
                }
              }
              p
            } else {
              -1
            }
            let child = if last_pos >= 0 {
              tree_scan(items, layout, cur_pos + 1, last_pos + 1, false)
            } else {
              -1
            }
            if child >= 0 {
              (tree_focus(items, child), Idle)
            } else {
              stay
            }
          }
        }
      }
    Left =>
      if cur < 0 {
        stay
      } else if items[cur].branch is Expanded {
        tree_toggle(items, cur)
      } else {
        let mut p = tree_parent(layout, cur)
        while p >= 0 && !tree_enabled(items, p) {
          p = tree_parent(layout, p)
        }
        if p >= 0 {
          (tree_focus(items, p), Idle)
        } else {
          stay
        }
      }
    Click(key) => {
      let i = tree_find(items, key)
      if i >= 0 && layout.pos[i] >= 0 && tree_enabled(items, i) {
        tree_select(items, i)
      } else {
        stay
      }
    }
    Toggle(key) => {
      let i = tree_find(items, key)
      if i >= 0 &&
        layout.pos[i] >= 0 &&
        tree_enabled(items, i) &&
        !(items[i].branch is Leaf) {
        tree_toggle(items, i)
      } else {
        stay
      }
    }
  }
}

///|
fn tree_part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let mixed = (key ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// Deterministic element key for the row `item_key` of the tree keyed `key`.
fn tree_row_key(key : UInt64, item_key : UInt64) -> UInt64 {
  let mixed = ((key ^ 0x545245455F524F57UL) * 0x100000001b3UL) ^ item_key
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
let tree_disclosure_pt : Float = 16.0

///|
let tree_cmd_home : UInt32 = 1U

///|
let tree_cmd_end : UInt32 = 2U

///|
let tree_cmd_left : UInt32 = 3U

///|
let tree_cmd_right : UInt32 = 4U

///|
let tree_cmd_space : UInt32 = 5U

///|
/// Up/Down/PageUp/PageDown and Return go through ActiveDescendant (L2.5, with key repeat);
/// these L3 bindings cover the rest.
let tree_bindings : Array[(UInt32, UInt32)] = [
  (@engine.chord_key(0U, @engine.vk_home), tree_cmd_home),
  (@engine.chord_key(0U, @engine.vk_end), tree_cmd_end),
  (@engine.chord_key(0U, @engine.vk_left), tree_cmd_left),
  (@engine.chord_key(0U, @engine.vk_right), tree_cmd_right),
  (@engine.chord_key(0U, @engine.vk_space), tree_cmd_space),
]

///|
fn tree_command(cmd : UInt32) -> TreeEvent {
  if cmd == tree_cmd_home {
    Edge(false)
  } else if cmd == tree_cmd_end {
    Edge(true)
  } else if cmd == tree_cmd_left {
    Left
  } else if cmd == tree_cmd_right {
    Right
  } else {
    Confirm
  }
}

///|
fn[Msg] tree_disclosure(
  item : TreeItem,
  part_key : UInt64,
  enabled : Bool,
  msg : Msg,
  theme : Theme,
) -> @element.Element[Msg] {
  let base = @element.div()
    .w_pt(tree_disclosure_pt)
    .h_pt(tree_disclosure_pt)
    .flex_shrink(0.0)
  let (glyph, verb) = match item.branch {
    Leaf => return base.ax_hidden()
    Collapsed => ("▸", "Expand ")
    Expanded => ("▾", "Collapse ")
  }
  let el = base
    .key(part_key)
    .ax(role=Button, label=verb + item.label)
    .row()
    .align_items(Center)
    .justify_content(Center)
    .radius(4.0)
    .child(
      @element.text(
        glyph,
        size_pt=theme.label_size_pt,
        color=if enabled { theme.text_muted } else { theme.text_disabled },
        wrap=false,
      ).ax_hidden(),
    )
  if enabled {
    el.hover_bg(theme.bg_hover).on_click(msg)
  } else {
    el.disabled()
  }
}

///|
fn[Msg] tree_row(
  item : TreeItem,
  depth : Int32,
  key : UInt64,
  selected : Bool,
  active : Bool,
  enabled : Bool,
  lift : (TreeEvent) -> Msg,
  theme : Theme,
  indent_pt : Float,
) -> @element.Element[Msg] {
  let theme = if selected {
    let fg = @nb.Color::rgb(255, 255, 255)
    {
      ..theme,
      text_primary: fg,
      text_muted: fg,
      text_disabled: fg,
      bg_hover: theme.bg_selected,
    }
  } else {
    theme
  }
  let fg = if enabled { theme.text_primary } else { theme.text_disabled }
  let kids : Array[@element.Element[Msg]] = []
  if depth > 0 {
    kids.push(
      @element.div()
      .w_pt(indent_pt * Float::from_int(depth))
      .flex_shrink(0.0)
      .ax_hidden(),
    )
  }
  kids.push(
    tree_disclosure(
      item,
      tree_part_key(tree_row_key(key, item.key), 0x545245455F444953UL),
      enabled,
      lift(Toggle(item.key)),
      theme,
    ),
  )
  if item.icon is Some(src) {
    kids.push(
      @element.icon(src, size_pt=theme.font_size_pt + 2.0, color=fg).ax_hidden(),
    )
  }
  kids.push(
    @element.text(item.label, size_pt=theme.font_size_pt, color=fg, wrap=false)
    .flex_grow(1.0)
    .flex_shrink(1.0)
    .overflow(Clip)
    .ax_hidden(),
  )
  let el = @element.div()
    .key(tree_row_key(key, item.key))
    .ax(role=ListOption(selected, active), label=item.label)
    .row()
    .h_pt(Float::from_double(theme.row_h_pt))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt * 0.5, 0.0)
    .gap(theme.padding_pt * 0.5)
    .align_items(Center)
    .radius(4.0)
    .children(kids)
  let el = if selected { el.bg(theme.bg_selected) } else { el }
  if !enabled {
    return el.disabled()
  }
  // The focused row keeps a ring distinct from the selection fill.
  let el = if active { el.border(1.0, theme.focus_ring) } else { el }
  el.hover_bg(theme.bg_hover).on_click(lift(Click(item.key)))
}

///|
/// Controlled tree with a single Tab stop. `label` is the AX name of the `ListBox`.
///
/// - Keyboard (on the focused tree): Up/Down/PageUp/PageDown emit `SetActive(row)`, Return
///   `Activate(row)`, Home/End `Edge`, Left/Right `Left`/`Right`, Space `Confirm`.
/// - Pointer / AX: a row click or Press emits `Click(key)`; the disclosure button emits
///   `Toggle(key)`.
/// - Rows are `theme.row_h_pt` tall and indented by `indent_pt` per depth. Descendants of a
///   `Collapsed` row are not rendered. The active row is not scrolled into view.
/// - `disabled=true`: nothing is focusable or clickable.
pub fn[Msg] tree_view(
  model : TreeModel,
  lift : (TreeEvent) -> Msg,
  label : String,
  items : Array[TreeItem],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
  width_pt~ : Float = 240.0,
  indent_pt~ : Float = 16.0,
) -> @element.Element[Msg] {
  let layout = tree_layout(items)
  let active = if disabled {
    -1
  } else {
    tree_active(items, layout, model.active, selected)
  }
  let sel = tree_find(items, selected)
  let rows = layout.visible.map(i => {
    tree_row(
      items[i],
      layout.depths[i],
      key,
      i == sel,
      i == active,
      !disabled && tree_enabled(items, i),
      lift,
      theme,
      indent_pt,
    )
  })
  let root = @element.div()
    .key(key)
    .ax(role=ListBox, label~)
    .col()
    .w_pt(width_pt)
    .flex_shrink(0.0)
    .padding(4.0)
    .radius(theme.radius_pt)
    .bg(theme.bg_surface)
    .border(1.0, theme.border)
    .children(rows)
  if disabled {
    return root.disabled()
  }
  root
  .focusable()
  .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
  .active_descendant(
    0UL,
    layout.visible.length(),
    if active >= 0 {
      layout.pos[active]
    } else {
      -1
    },
    theme.row_h_pt,
    fn(r) { lift(SetActive(r)) },
    on_activate=fn(r) { lift(Activate(r)) },
  )
  .keymap(tree_bindings, fn(cmd) { lift(tree_command(cmd)) })
}
