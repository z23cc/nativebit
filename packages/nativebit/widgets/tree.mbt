///|
/// Controlled expandable tree for small directory trees. The caller owns the preorder items
/// (each branch's expansion flag included) and the selected key; the widget only remembers the
/// focused (active) row and reports `on_select`, `on_expand` and `on_collapse`.
///
/// AX exposes one tree item per row. Branches answer expand and collapse on the row itself.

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
/// Normalized view of the items: clamped depths, the visible row indices in order, each item's
/// visible position (-1 when hidden under a collapsed ancestor), and the first item index for
/// each non-zero key for O(1) lookups.
#derive(Eq)
priv struct TreeLayout {
  siblings : Array[@signal.AxPosition?]
  depths : Array[Int32]
  visible : Array[Int32]
  pos : Array[Int32]
  index_by_key : Map[UInt64, Int32]
}

///|
fn tree_layout(items : Array[TreeItem]) -> TreeLayout {
  let n = items.length()
  let depths : Array[Int32] = Array::make(n, 0)
  let pos : Array[Int32] = Array::make(n, -1)
  let visible : Array[Int32] = []
  let index_by_key : Map[UInt64, Int32] = Map([])
  let mut prev = -1
  // Depth of the shallowest visible collapsed row whose subtree is being skipped (-1 = none).
  let mut hide = -1
  for i, item in items {
    if item.key != 0UL && !index_by_key.contains(item.key) {
      index_by_key[item.key] = i
    }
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
  let siblings = Array::make(n, None)
  let parents = Array::make(n + 1, n)
  let counts = Array::make(n + 1, 0)
  let ranks = Array::make(n, 0)
  for i in visible {
    let d = depths[i]
    let parent = parents[d]
    counts[parent] += 1
    ranks[i] = counts[parent]
    parents[d + 1] = i
  }
  for i in visible {
    let d = depths[i]
    siblings[i] = @signal.AxPosition::new(ranks[i], counts[parents[d]])
    parents[d + 1] = i
  }
  { siblings, depths, visible, pos, index_by_key, }
}

///|
fn tree_enabled(items : Array[TreeItem], i : Int32) -> Bool {
  i >= 0 && i < items.length() && !items[i].disabled && items[i].key != 0UL
}

///|
fn tree_find_in(layout : TreeLayout, key : UInt64) -> Int32 {
  if key == 0UL {
    return -1
  }
  layout.index_by_key.get(key).unwrap_or(-1)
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
  let mut i = tree_find_in(layout, active)
  while i >= 0 && layout.pos[i] < 0 {
    i = tree_parent(layout, i)
  }
  if tree_enabled(items, i) {
    return i
  }
  let s = tree_find_in(layout, selected)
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
  tree_update_with_layout(model, event, items, tree_layout(items), selected)
}

///|
fn tree_update_with_layout(
  model : TreeModel,
  event : TreeEvent,
  items : Array[TreeItem],
  layout : TreeLayout,
  selected : UInt64,
) -> (TreeModel, TreeOutcome) {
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
            // Stop at the first enabled visible descendant or the next sibling.
            let mut child = -1
            for pos = cur_pos + 1; pos < layout.visible.length(); pos = pos + 1 {
              let i = layout.visible[pos]
              if layout.depths[i] <= d {
                break
              }
              if tree_enabled(items, i) {
                child = i
                break
              }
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
      let i = tree_find_in(layout, key)
      if i >= 0 && layout.pos[i] >= 0 && tree_enabled(items, i) {
        tree_select(items, i)
      } else {
        stay
      }
    }
    Toggle(key) => {
      let i = tree_find_in(layout, key)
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
  options~ : TreeOptions = TreeOptions::new(),
  initial_active~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let active : @signal.Signal[UInt64] = sc.signal(initial_active)
  let layout = sc.memo(() => tree_layout(items()))
  // The effective active row, as an item index, or -1.
  let current = sc.memo(() => {
    if !enabled() {
      -1
    } else {
      tree_active(items(), layout.get(), active.get(), selected())
    }
  })
  let dispatch = (event : TreeEvent) => {
    guard enabled() else { return }
    let its = items()
    let (model, outcome) = tree_update_with_layout(
      { active: active.peek(), },
      event,
      its,
      layout.get(),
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
  self.bind_tree_root(root, label, enabled, 0U)
  let position = () => {
    let i = current.get()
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
          (
            @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
            () => dispatch(Left),
          ),
          (
            @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
            () => dispatch(Right),
          ),
          (
            @engine.chord_key(0U, @engine.vk_space),
            () => {
              if options.checks is Some(_) {
                if current.get() >= 0 {
                  options.toggle(
                    items(),
                    layout.get(),
                    items()[current.get()].key,
                  )
                }
              } else {
                dispatch(Confirm)
              }
            },
          ),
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
  self.tree_typing(root, items, () => layout.get(), position, dispatch)
  // The visible rows, in order, keyed by item key.
  let visible_keys = () => {
    let its = items()
    layout.get().visible.map(i => tree_row_key(its[i], i))
  }
  // The item index a row key stands for right now, or -1 while the row is leaving.
  let index_of = (k : UInt64) => {
    let lay = layout.get()
    let i = tree_find_in(lay, k)
    if i >= 0 && lay.pos[i] >= 0 {
      return i
    }
    if (k & 0x8000_0000_0000_0000UL) != 0UL {
      let its = items()
      let idx = (k & 0xFFFF_FFFFUL).to_int()
      if idx >= 0 &&
        idx < its.length() &&
        lay.pos[idx] >= 0 &&
        its[idx].key == 0UL {
        return idx
      }
    }
    -1
  }
  let rows : TreeRows = {
    items,
    layout,
    current,
    selected,
    enabled,
    indent_pt,
    options,
    dispatch,
  }
  @signal.for_each_in(sc, root, visible_keys, (row_scope, k) => {
    let row = self.new_box(row_scope, part_key(key, k))
    self.bind_tree_row(
      row_scope,
      row,
      rows,
      () => index_of(k),
      part_key(key, k ^ 0x545245455F444953UL),
    )
    row
  })
  root
}

///|
/// Controlled expandable tree over the fixed-height virtual list for large directory trees.
/// Only the visible window of rows (plus `overscan`) is ever mounted, and every mounted row
/// resolves its item, depth, selection and focus state in O(1) via the memoized `TreeLayout`.
///
/// Keyboard navigation reuses `tree_update` and the virtual list's cursor reveal: Up, Down,
/// PageUp and PageDown skip disabled rows and scroll the active row into view; Home, End, Left
/// and Right navigate/expand/collapse and reveal the target row; Space and Return select the
/// active row even when off-screen. Pointer and AX actions capture the item's key at press time
/// so row shifts between press and release never retarget another item.
pub fn Ui::tree_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : () -> Array[TreeItem],
  selected : () -> UInt64,
  viewport_h~ : Double,
  on_select~ : (UInt64) -> Unit = ignore_key,
  on_expand~ : (UInt64) -> Unit = ignore_key,
  on_collapse~ : (UInt64) -> Unit = ignore_key,
  enabled~ : () -> Bool = always,
  indent_pt~ : Float = 16.0,
  options~ : TreeOptions = TreeOptions::new(),
  initial_active~ : UInt64 = 0UL,
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> @signal.VirtualListHandle {
  let active_key : @signal.Signal[UInt64] = sc.signal(initial_active)
  let layout = sc.memo(() => tree_layout(items()))
  let current = sc.memo(() => {
    if !enabled() {
      -1
    } else {
      tree_active(items(), layout.get(), active_key.get(), selected())
    }
  })
  let active_pos = sc.memo(() => {
    let i = current.get()
    if i >= 0 {
      layout.get().pos[i]
    } else {
      -1
    }
  })
  let initial_pos = sc.graph().untrack(() => active_pos.get())
  let cursor_pos = sc.signal(initial_pos)
  let seen_cursor = Ref(initial_pos)
  let holder : Ref[@signal.VirtualListHandle?] = Ref(None)
  let set_cursor = (pos : Int32) => {
    seen_cursor.val = pos
    if holder.val is Some(l) {
      self.driver.set_list_cursor(l, pos)
    } else {
      cursor_pos.set_if_changed(pos) |> ignore
    }
  }
  let dispatch = (event : TreeEvent) => {
    guard enabled() else { return }
    let its = items()
    let lay = layout.get()
    let (model, outcome) = tree_update_with_layout(
      { active: active_key.peek(), },
      event,
      its,
      lay,
      selected(),
    )
    active_key.set_if_changed(model.active) |> ignore
    let resolved_idx = tree_active(its, lay, model.active, selected())
    let resolved_pos = if resolved_idx >= 0 {
      lay.pos[resolved_idx]
    } else {
      -1
    }
    set_cursor(resolved_pos)
    match outcome {
      Idle => ()
      Selected(k) => on_select(k)
      Expand(k) => on_expand(k)
      Collapse(k) => on_collapse(k)
    }
  }
  // Keep `active_key` and the virtual list's cursor position synchronized in one effect so
  // L1a moves (Up/Down/PageUp/PageDown) skip disabled rows while data changes (expand/collapse/
  // reorder/disable) keep the cursor following the active key.
  sc.effect(() => {
    let c = cursor_pos.get()
    let target_pos = active_pos.get()
    if c != seen_cursor.val {
      seen_cursor.val = c
      if !enabled() {
        return
      }
      let its = items()
      let lay = layout.get()
      let (model, _) = tree_update_with_layout(
        { active: active_key.peek(), },
        SetActive(c),
        its,
        lay,
        selected(),
      )
      active_key.set_if_changed(model.active) |> ignore
      let resolved_idx = tree_active(its, lay, model.active, selected())
      let resolved_pos = if resolved_idx >= 0 {
        lay.pos[resolved_idx]
      } else {
        -1
      }
      if resolved_pos != c {
        set_cursor(resolved_pos)
      }
    } else if target_pos != c {
      set_cursor(target_pos)
    }
  })
  let row_h = self.metrics.peek().row_h_pt
  let rh = Float::from_double(row_h)
  let total = () => layout.get().visible.length()
  let rows : TreeRows = {
    items,
    layout,
    current,
    selected,
    enabled,
    indent_pt,
    options,
    dispatch,
  }
  let list = @signal.mount_virtual_list(
    sc,
    parent,
    key,
    row_h~,
    viewport_h~,
    total,
    (row_scope, row, index) => {
      self.bind_tree_row(
        row_scope,
        row,
        rows,
        () => {
          let visible = layout.get().visible
          if index < visible.length() {
            visible[index]
          } else {
            -1
          }
        },
        0UL,
        fixed_h=rh,
      )
    },
    overscan~,
    stride~,
  )
  holder.val = Some(list)
  sc.on_cleanup(() => holder.val = None)
  list.keep_focus(self.driver)
  self.driver.track_virtual_list(list, cursor=cursor_pos)
  self.driver.on_row(list, row => dispatch(Activate(row))) |> ignore
  self.driver.on_keys(
    list.node(),
    () => {
      if enabled() {
        let keys = [
          (@engine.chord_key(0U, @engine.vk_home), () => dispatch(Edge(false))),
          (@engine.chord_key(0U, @engine.vk_end), () => dispatch(Edge(true))),
          (
            @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
            () => dispatch(Left),
          ),
          (
            @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
            () => dispatch(Right),
          ),
        ]
        if options.checks is Some(_) {
          keys.push(
            (
              @engine.chord_key(0U, @engine.vk_space),
              () => {
                if enabled() && current.get() >= 0 {
                  options.toggle(
                    items(),
                    layout.get(),
                    items()[current.get()].key,
                  )
                }
              },
            ),
          )
        }
        keys
      } else {
        []
      }
    },
    repeat=c => c != @engine.chord_key(0U, @engine.vk_space),
  )
  |> ignore
  self.tree_typing(
    list.node(),
    items,
    () => layout.get(),
    () => active_pos.get(),
    dispatch,
  )
  self.bind_tree_root(list.node(), label, enabled, @engine.ctrl_virtual_list)
  list
}

///|
fn Ui::bind_tree_root(
  self : Ui,
  root : @signal.NodeHandle,
  label : String,
  enabled : () -> Bool,
  flags : UInt32,
) -> Unit {
  root.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_surface,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  root.bind_control_flags(() => control_flags(enabled(), flags))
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
  self.driver.set_ax_role(root, Some(Tree)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
}

///|
priv struct TreeRows {
  items : () -> Array[TreeItem]
  layout : @signal.Memo[TreeLayout]
  current : @signal.Memo[Int32]
  selected : () -> UInt64
  enabled : () -> Bool
  indent_pt : Float
  options : TreeOptions
  dispatch : (TreeEvent) -> Unit
}

///|
/// Static rows follow their key. A virtual row follows its slot and must capture
/// the key on press so a later reorder cannot retarget the release.
fn Ui::bind_tree_row(
  self : Ui,
  row_scope : @signal.Scope,
  row : @signal.NodeHandle,
  rows : TreeRows,
  item_index : () -> Int32,
  disclosure_key : UInt64,
  fixed_h? : Float,
) -> Unit {
  let {
    items,
    layout,
    current,
    selected,
    enabled,
    indent_pt,
    options,
    dispatch,
  } = rows
  let row_item = () => {
    let i = item_index()
    let its = items()
    if i >= 0 && i < its.length() {
      Some((i, layout.get().depths[i], its[i]))
    } else {
      None
    }
  }
  let on = () => {
    enabled() && row_item() is Some((_, _, it)) && !it.disabled && it.key != 0UL
  }
  let is_selected = () => {
    match row_item() {
      Some((_, _, it)) => it.key != 0UL && it.key == selected()
      None => false
    }
  }
  let is_active = () => current.get() >= 0 && current.get() == item_index()
  let is_branch = () => {
    match row_item() {
      Some((_, _, it)) => !(it.branch is Leaf)
      None => false
    }
  }
  row.bind_layout(() => {
    let m = self.metrics.get()
    let rh = fixed_h.unwrap_or(Float::from_double(m.row_h_pt))
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(rh))
      .with_min_h(Pt(rh))
      .with_max_h(Pt(rh)),
      direction: Row,
      align_items: Center,
      flex_grow: 0.0,
      flex_shrink: 0.0,
      border_width: 1.0,
      overflow: Clip,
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
  let record_key = () => {
    match row_item() {
      Some((_, _, it)) if it.key != 0UL => Some(it.key)
      _ => None
    }
  }
  if fixed_h is Some(_) {
    self.driver.bind_record_key(row, record_key) |> ignore
  }
  let pressed_key = () => {
    if fixed_h is Some(_) && self.driver.input_record() is Some(k) {
      k
    } else {
      record_key().unwrap_or(0UL)
    }
  }
  let fg = (p : Palette) => {
    if is_selected() {
      p.text_selected()
    } else if on() {
      p.text_primary
    } else {
      p.text_disabled
    }
  }
  let indent = self.new_box(row_scope, 0UL)
  indent.bind_layout(() => {
    let depth = match row_item() {
      Some((_, d, _)) => d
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
  let disc = self.new_box(row_scope, disclosure_key)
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
  disc.bind_style_deltas(() => {
    if on() && is_branch() && !is_selected() {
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
  disc.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
  if fixed_h is Some(_) {
    self.driver.bind_record_key(disc, record_key) |> ignore
  }
  let glyph = self.new_text(
    row_scope,
    0UL,
    () => {
      match row_item() {
        Some((_, _, { branch: Collapsed, .. })) =>
          if self.driver.direction(row_scope) is Rtl {
            "◂"
          } else {
            "▸"
          }
        Some((_, _, { branch: Expanded, .. })) => "▾"
        _ => ""
      }
    },
    size=m => m.label_size_pt,
    color=p => if on() && !is_selected() { p.text_muted } else { fg(p) },
    layout=@engine.LayoutStyle::default(),
  )
  disc.append(glyph) |> ignore
  self.driver.set_ax_hidden(glyph, true) |> ignore
  self.driver.on_action(disc, () => {
    let k = pressed_key()
    if k != 0UL {
      let lay = layout.get()
      let its = items()
      let i = tree_find_in(lay, k)
      if i >= 0 && lay.pos[i] >= 0 {
        match its[i].branch {
          Leaf => dispatch(Click(k))
          Collapsed | Expanded => dispatch(Toggle(k))
        }
      }
    }
  })
  |> ignore
  self.driver.set_ax_hidden(disc, true) |> ignore
  let k = () => record_key().unwrap_or(0UL)
  if options.checks is Some((read, _)) {
    let state = () => if k() == 0UL { Off } else { read(k()) }
    let id = part_key(row.id().idx.to_uint64(), 0x54524545424f58UL)
    let box = self.add_box(row_scope, row, id, layout={
      ..@engine.LayoutStyle::default(),
      flex_shrink: 0.0,
    })
    self.indicator(
      row_scope,
      box,
      part_key(id, 1UL),
      () => state() != Off,
      on,
      false,
      mixed=() => state() == Mixed,
    )
    box.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
    self.driver.bind_record_key(box, record_key) |> ignore
    self.driver.on_action(box, () => {
      if enabled() {
        options.toggle(items(), layout.get(), pressed_key())
      }
    })
    |> ignore
    row_scope.effect(() => {
      self.driver.set_ax_role(
        box,
        Some(
          if state() == Mixed {
            MixedCheckBox
          } else {
            CheckBox(state() == On)
          },
        ),
      )
      |> ignore
      self.driver.set_ax_label(
        box,
        match row_item() {
          Some((_, _, it)) => it.label
          None => ""
        },
      )
      |> ignore
    })
  }
  if options.content is Some(build) {
    build(row_scope, row, k, is_selected, is_active, on)
  } else {
    let text = self.new_text(
      row_scope,
      0UL,
      () => {
        match row_item() {
          Some((_, _, it)) => it.label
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
  }
  self.driver.on_action(row, () => {
    let k = pressed_key()
    if k != 0UL {
      dispatch(Click(k))
    }
  })
  |> ignore
  self.driver.on_ax_expand(row, want => {
    let k = pressed_key()
    let i = tree_find_in(layout.get(), k)
    if k != 0UL && i >= 0 && layout.get().pos[i] >= 0 {
      let branch = items()[i].branch
      if (want && branch is Collapsed) || (!want && branch is Expanded) {
        dispatch(Toggle(k))
      }
    }
  })
  |> ignore
  row_scope.effect(() => {
    let item = row_item()
    self.driver.set_ax_hidden(row, item is None) |> ignore
    guard item is Some((idx, depth, it)) else { return }
    let expanded = match it.branch {
      Leaf => None
      Collapsed => Some(false)
      Expanded => Some(true)
    }
    self.driver.set_ax_role(
      row,
      Some(
        TreeItem({
          position: layout.get().siblings[idx],
          level: depth + 1,
          selected: is_selected(),
          active: is_active() && on(),
          expanded,
        }),
      ),
    )
    |> ignore
    self.driver.set_ax_label(row, it.label) |> ignore
  })
}

///|
fn Ui::tree_typing(
  self : Ui,
  node : @signal.NodeHandle,
  items : () -> Array[TreeItem],
  layout : () -> TreeLayout,
  current : () -> Int32,
  dispatch : (TreeEvent) -> Unit,
) -> Unit {
  let find = TypeAhead::new()
  self.driver.on_typed(node, text => {
    let rows = items()
    let indices = layout().visible
    find.find(
      self.driver.frame_ms(),
      text,
      indices.length(),
      current(),
      i => {
        let j = indices[i]
        if tree_enabled(rows, j) {
          rows[j].label
        } else {
          ""
        }
      },
      i => dispatch(SetActive(i)),
    )
  })
  |> ignore
}
