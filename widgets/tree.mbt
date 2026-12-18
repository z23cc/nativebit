///|
/// Controlled expandable tree for small directory trees. The caller owns the preorder items
/// (each branch's expansion flag included) and the selected key; the widget only remembers the
/// focused (active) row and reports `on_select`, `on_expand` and `on_collapse`.
///
/// AX uses a `ListBox` of `ListOption(selected, active)` rows; each branch row nests a `Button`
/// named "Expand <label>" / "Collapse <label>". The wire carries the expanded flag only on a
/// combo box, so expansion is conveyed by that button's name and depth is not exported. Rows have
/// no icon: the Signal frontend has no icon node yet.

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
}

///|
pub fn TreeItem::new(
  key : UInt64,
  label : String,
  depth~ : Int32 = 0,
  branch~ : TreeBranch = Leaf,
  disabled~ : Bool = false,
) -> TreeItem {
  { key, label, depth, branch, disabled, }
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
#derive(Eq)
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
let tree_disclosure_pt : Float = 16.0

///|
fn ignore_key(_ : UInt64) -> Unit {

}

///|
fn tree_row_key(item : TreeItem, index : Int32) -> UInt64 {
  if item.key == 0UL {
    0x8000_0000_0000_0000UL | index.reinterpret_as_uint().to_uint64()
  } else {
    item.key
  }
}

///|
pub fn Ui::tree(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : () -> Array[TreeItem],
  selected : () -> UInt64,
  on_select~ : (UInt64) -> Unit = ignore_key,
  on_expand~ : (UInt64) -> Unit = ignore_key,
  on_collapse~ : (UInt64) -> Unit = ignore_key,
  enabled~ : () -> Bool = always,
  width_pt~ : Float = 240.0,
  indent_pt~ : Float = 16.0,
  initial_active~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let active : @signal.Signal[UInt64] = sc.signal(initial_active)
  let layout = sc.memo(() => tree_layout(items()))
  // The effective active row, as an item index, or -1.
  let current = () => {
    if !enabled() {
      -1
    } else {
      tree_active(items(), layout.get(), active.get(), selected())
    }
  }
  let dispatch = (event : TreeEvent) => {
    guard enabled() else { return }
    let its = items()
    let (model, outcome) = tree_update(
      { active: active.peek(), },
      event,
      its,
      selected(),
    )
    active.set_if_changed(model.active) |> ignore
    match outcome {
      Idle => ()
      Selected(k) => on_select(k)
      Expand(k) => on_expand(k)
      Collapse(k) => on_collapse(k)
    }
  }
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width_pt)),
    direction: Column,
    flex_shrink: 0.0,
    border_width: 1.0,
    pad_l: 4.0,
    pad_r: 4.0,
    pad_t: 4.0,
    pad_b: 4.0,
  })
  root.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_surface,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  root.bind_control_flags(() => control_flags(enabled(), 0U))
  root.bind_style_deltas(() => {
    if enabled() {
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
    } else {
      []
    }
  })
  self.driver.set_ax_role(root, Some(ListBox)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let position = () => {
    let i = current()
    if i >= 0 {
      layout.get().pos[i]
    } else {
      -1
    }
  }
  let step_to = (delta : Int32) => dispatch(SetActive(position() + delta))
  let page = () => {
    let rect = self.driver.scene().abs_rect(root.id())
    let row_h = Float::from_double(self.metrics.peek().row_h_pt)
    match rect {
      Some(r) if row_h > 0.0 => (r.h / row_h).to_int().max(1)
      _ => 8
    }
  }
  self.driver.on_keys(
    root,
    () => {
      if enabled() {
        [
          (@engine.chord_key(0U, @engine.vk_up), () => step_to(-1)),
          (@engine.chord_key(0U, @engine.vk_down), () => step_to(1)),
          (@engine.chord_key(0U, @engine.vk_page_up), () => step_to(-page())),
          (@engine.chord_key(0U, @engine.vk_page_down), () => step_to(page())),
          (
            @engine.chord_key(0U, @engine.vk_return),
            () => dispatch(Activate(position())),
          ),
          (@engine.chord_key(0U, @engine.vk_home), () => dispatch(Edge(false))),
          (@engine.chord_key(0U, @engine.vk_end), () => dispatch(Edge(true))),
          (@engine.chord_key(0U, @engine.vk_left), () => dispatch(Left)),
          (@engine.chord_key(0U, @engine.vk_right), () => dispatch(Right)),
          (@engine.chord_key(0U, @engine.vk_space), () => dispatch(Confirm)),
        ]
      } else {
        []
      }
    },
    repeat=chord => {
      // Held arrows, pages, Home and End keep moving; Return and Space act once.
      chord != @engine.chord_key(0U, @engine.vk_return) &&
      chord != @engine.chord_key(0U, @engine.vk_space)
    },
  )
  |> ignore
  // The visible rows, in order, keyed by item key.
  let visible_keys = () => {
    let its = items()
    layout.get().visible.map(i => tree_row_key(its[i], i))
  }
  // The item index a row key stands for right now, or -1 while the row is leaving.
  let index_of = (k : UInt64) => {
    let its = items()
    for i in layout.get().visible {
      if tree_row_key(its[i], i) == k {
        return i
      }
    }
    -1
  }
  @signal.for_each_in(sc, root, visible_keys, (row_scope, k) => {
    let row = self.new_box(row_scope, part_key(key, k))
    // Reads of a row that is leaving fall back to a harmless default.
    let item = () => {
      let i = index_of(k)
      let its = items()
      if i >= 0 && i < its.length() {
        Some((i, its[i]))
      } else {
        None
      }
    }
    let on = () => {
      enabled() &&
      (
        (item() is Some((i, it)) && tree_enabled(items(), i) && it.key != 0UL) ||
        false
      )
    }
    let is_selected = () => {
      match item() {
        Some((_, it)) => it.key != 0UL && it.key == selected()
        None => false
      }
    }
    let is_active = () => {
      match item() {
        Some((i, _)) => i == current()
        None => false
      }
    }
    row.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default().with_h(
          Pt(Float::from_double(m.row_h_pt)),
        ),
        direction: Row,
        align_items: Center,
        flex_shrink: 0.0,
        border_width: 1.0,
        gap: m.padding_pt * 0.5,
        pad_l: m.padding_pt * 0.5,
        pad_r: m.padding_pt * 0.5,
      }
    })
    row.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: if is_selected() {
          p.bg_selected
        } else {
          @nb.Color::transparent()
        },
        border_color: if is_active() && on() {
          p.focus_ring
        } else {
          @nb.Color::transparent()
        },
        radius: @nb.Corners::all(4.0),
      })
    })
    row.bind_style_deltas(() => {
      if on() {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().bg(
              if is_selected() {
                self.palette.get().bg_selected
              } else {
                self.palette.get().bg_hover
              },
            ),
          },
        ]
      } else {
        []
      }
    })
    row.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
    let fg = (p : Palette) => {
      if is_selected() {
        @nb.Color::rgb(255, 255, 255)
      } else if on() {
        p.text_primary
      } else {
        p.text_disabled
      }
    }
    let indent = self.new_box(row_scope, 0UL)
    indent.bind_layout(() => {
      let depth = match item() {
        Some((i, _)) => layout.get().depths[i]
        None => 0
      }
      {
        ..@engine.LayoutStyle::default().with_w(
          Pt(indent_pt * Float::from_int(depth)),
        ),
        flex_shrink: 0.0,
      }
    })
    row.append(indent) |> ignore
    self.driver.set_ax_hidden(indent, true) |> ignore
    let disc = self.new_box(row_scope, part_key(key, k ^ 0x545245455F444953UL))
    disc.bind_layout(() => {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(tree_disclosure_pt))
      .with_h(Pt(tree_disclosure_pt)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
    })
    disc.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(4.0), })
    })
    let is_branch = () => {
      match item() {
        Some((_, it)) => !(it.branch is Leaf)
        None => false
      }
    }
    disc.bind_style_deltas(() => {
      if on() && is_branch() {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().bg(self.palette.get().bg_hover),
          },
        ]
      } else {
        []
      }
    })
    row.append(disc) |> ignore
    // A leaf keeps the disclosure slot as part of its row: a press there acts as one on the row,
    // as the Elm tree's inert placeholder does, instead of landing on a disabled button.
    disc.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
    let glyph = self.new_text(
      row_scope,
      0UL,
      () => {
        match item() {
          Some((_, { branch: Collapsed, .. })) => "▸"
          Some((_, { branch: Expanded, .. })) => "▾"
          _ => ""
        }
      },
      size=m => m.label_size_pt,
      color=p => if on() { p.text_muted } else { p.text_disabled },
      layout=@engine.LayoutStyle::default(),
    )
    disc.append(glyph) |> ignore
    self.driver.set_ax_hidden(glyph, true) |> ignore
    self.driver.on_action(disc, () => {
      match item() {
        Some((_, { branch: Leaf, key, .. })) => dispatch(Click(key))
        Some((_, it)) => dispatch(Toggle(it.key))
        None => ()
      }
    })
    |> ignore
    row_scope.effect(() => {
      self.driver.set_ax_hidden(disc, !is_branch()) |> ignore
      self.driver.set_ax_role(disc, Some(Button)) |> ignore
      let (verb, name) = match item() {
        Some((_, it)) =>
          (
            if it.branch is Collapsed {
              "Expand "
            } else {
              "Collapse "
            },
            it.label,
          )
        None => ("", "")
      }
      self.driver.set_ax_label(disc, verb + name) |> ignore
    })
    let text = self.new_text(
      row_scope,
      0UL,
      () => {
        match item() {
          Some((_, it)) => it.label
          None => ""
        }
      },
      size=m => m.font_size_pt,
      color=fg,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
      },
    )
    row.append(text) |> ignore
    self.driver.set_ax_hidden(text, true) |> ignore
    self.driver.on_action(row, () => {
      if item() is Some((_, it)) {
        dispatch(Click(it.key))
      }
    })
    |> ignore
    row_scope.effect(() => {
      self.driver.set_ax_role(
        row,
        Some(ListOption(is_selected(), is_active() && on())),
      )
      |> ignore
      self.driver.set_ax_label(
        row,
        match item() {
          Some((_, it)) => it.label
          None => ""
        },
      )
      |> ignore
    })
    row
  })
  root
}
