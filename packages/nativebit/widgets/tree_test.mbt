///|
fn p60_expect_steps(
  items : Array[@widgets.TreeItem],
  cases : Array[
    (UInt64, UInt64, @widgets.TreeEvent, UInt64, @widgets.TreeOutcome),
  ],
) -> Unit raise {
  for (active, selected, event, next, outcome) in cases {
    let (model, result) = @widgets.tree_update(
      @widgets.TreeModel::new(active~),
      event,
      items,
      selected,
    )
    assert_eq(
      (active, selected, event, model.active, result),
      (active, selected, event, next, outcome),
    )
  }
}

///|
fn p60_tree_items() -> Array[@widgets.TreeItem] {
  [
    @widgets.TreeItem::new(10UL, "Disabled first", disabled=true),
    @widgets.TreeItem::new(20UL, "Root", branch=Expanded),
    @widgets.TreeItem::new(
      21UL,
      "Disabled child",
      depth=1,
      branch=Collapsed,
      disabled=true,
    ),
    @widgets.TreeItem::new(22UL, "Folded", depth=1, branch=Collapsed),
    @widgets.TreeItem::new(23UL, "Hidden branch", depth=9, branch=Expanded),
    @widgets.TreeItem::new(24UL, "Hidden grandchild", depth=9),
    @widgets.TreeItem::new(25UL, "Visible child", depth=1),
    @widgets.TreeItem::new(30UL, "Lazy folder", depth=-4, branch=Collapsed),
    @widgets.TreeItem::new(40UL, "Disabled last", disabled=true),
  ]
}

///|
test "tree SetActive and Edge navigate visible enabled rows without selecting" {
  p60_expect_steps(p60_tree_items(), [
    (22UL, 20UL, SetActive(4), 25UL, Idle),
    (20UL, 25UL, SetActive(2), 22UL, Idle),
    (22UL, 25UL, SetActive(2), 20UL, Idle),
    (20UL, 30UL, SetActive(6), 30UL, Idle),
    (30UL, 20UL, SetActive(2), 22UL, Idle),
    (30UL, 20UL, SetActive(0), 20UL, Idle),
    (30UL, 20UL, SetActive(6), 30UL, Idle),
    (20UL, 25UL, SetActive(0), 20UL, Idle),
    (0UL, 0UL, Edge(false), 20UL, Idle),
    (20UL, 0UL, Edge(true), 30UL, Idle),
  ])
}

///|
test "tree Left and Right navigate branches and clamp preorder depths" {
  p60_expect_steps(p60_tree_items(), [
    (20UL, 0UL, Right, 22UL, Idle),
    (22UL, 0UL, Right, 22UL, Expand(22UL)),
    (25UL, 0UL, Right, 25UL, Idle),
    (30UL, 0UL, Right, 30UL, Expand(30UL)),
    (20UL, 0UL, Left, 20UL, Collapse(20UL)),
    (22UL, 0UL, Left, 20UL, Idle),
    (30UL, 0UL, Left, 30UL, Idle),
    (24UL, 25UL, Right, 22UL, Expand(22UL)),
  ])
  p60_expect_steps(
    [
      @widgets.TreeItem::new(1UL, "Root", depth=9, branch=Expanded),
      @widgets.TreeItem::new(
        2UL,
        "Disabled parent",
        depth=5,
        branch=Expanded,
        disabled=true,
      ),
      @widgets.TreeItem::new(3UL, "Leaf", depth=9),
    ],
    [(3UL, 0UL, Left, 1UL, Idle)],
  )
}

///|
test "tree Right reaches the first enabled visible descendant through a disabled branch" {
  p60_expect_steps(
    [
      @widgets.TreeItem::new(1UL, "Root", branch=Expanded),
      @widgets.TreeItem::new(
        2UL,
        "Disabled folder",
        depth=1,
        branch=Expanded,
        disabled=true,
      ),
      @widgets.TreeItem::new(3UL, "Grandchild", depth=2),
      @widgets.TreeItem::new(4UL, "Enabled direct child", depth=1),
    ],
    [(1UL, 0UL, Right, 3UL, Idle)],
  )
}

///|
test "tree activates and toggles only eligible rows" {
  p60_expect_steps(p60_tree_items(), [
    (25UL, 20UL, Confirm, 25UL, Selected(25UL)),
    (20UL, 0UL, Activate(4), 25UL, Selected(25UL)),
    (20UL, 0UL, Activate(2), 20UL, Idle),
    (20UL, 0UL, Activate(7), 20UL, Idle),
    (20UL, 0UL, Click(25UL), 25UL, Selected(25UL)),
    (20UL, 0UL, Click(21UL), 20UL, Idle),
    (20UL, 0UL, Click(23UL), 20UL, Idle),
    (20UL, 0UL, Toggle(21UL), 20UL, Idle),
    (20UL, 0UL, Toggle(23UL), 20UL, Idle),
    (20UL, 0UL, Toggle(25UL), 20UL, Idle),
    (20UL, 0UL, Toggle(22UL), 22UL, Expand(22UL)),
    (25UL, 0UL, Toggle(20UL), 20UL, Collapse(20UL)),
  ])
}

///|
test "tree resolves hidden focus and falls back to visible enabled selection" {
  p60_expect_steps(p60_tree_items(), [
    (24UL, 25UL, Confirm, 22UL, Selected(22UL)),
    (99UL, 25UL, Confirm, 25UL, Selected(25UL)),
    (0UL, 25UL, Confirm, 25UL, Selected(25UL)),
    (21UL, 25UL, Confirm, 25UL, Selected(25UL)),
    (0UL, 21UL, Confirm, 0UL, Idle),
    (99UL, 24UL, Confirm, 0UL, Idle),
  ])
}

///|
fn tree_data() -> Array[@widgets.TreeItem] {
  [
    @widgets.TreeItem::new(1UL, "Documents", branch=Expanded),
    @widgets.TreeItem::new(2UL, "Unavailable", depth=1, disabled=true),
    @widgets.TreeItem::new(3UL, "Readme", depth=1),
    @widgets.TreeItem::new(4UL, "Archive", branch=Collapsed),
    @widgets.TreeItem::new(5UL, "Hidden file", depth=1),
    @widgets.TreeItem::new(6UL, "Notes"),
  ]
}

///|
priv struct TreeFx {
  f : Fx
  selected : @signal.Signal[UInt64]
  root : @signal.NodeHandle
  events : Ref[Array[String]]
  before : @signal.NodeHandle
  after : @signal.NodeHandle
}

///|
fn make_tree(
  active~ : UInt64 = 3UL,
  selected~ : UInt64 = 1UL,
  enabled~ : Bool = true,
) -> TreeFx raise {
  let f = fx()
  let items = f.scope.signal(tree_data())
  let sel = f.scope.signal(selected)
  let events = Ref([])
  let before = f.ui.surface(
    f.scope,
    f.root,
    layout=@engine.LayoutStyle::default().with_h(Pt(12.0)),
  )
  before.bind_control_flags(() => @engine.ctrl_focusable)
  let root = f.ui.tree(
    f.scope,
    f.root,
    40UL,
    "Files",
    () => items.get(),
    () => sel.get(),
    on_select=k => {
      events.val.push("select \{k}")
      sel.set(k)
    },
    on_expand=k => {
      events.val.push("expand \{k}")
      items.set(
        items
        .peek()
        .map(it => if it.key == k { { ..it, branch: Expanded, } } else { it }),
      )
    },
    on_collapse=k => {
      events.val.push("collapse \{k}")
      items.set(
        items
        .peek()
        .map(it => if it.key == k { { ..it, branch: Collapsed, } } else { it }),
      )
    },
    enabled=() => enabled,
    initial_active=active,
  )
  let after = f.ui.surface(
    f.scope,
    f.root,
    layout=@engine.LayoutStyle::default().with_h(Pt(12.0)),
  )
  after.bind_control_flags(() => @engine.ctrl_focusable)
  f.frame()
  { f, selected: sel, root, events, before, after, }
}

///|
fn TreeFx::rec(self : TreeFx, role : UInt32, label : String) -> AxView raise {
  let m = self.f.ax().filter(r => r.role == role && r.label == label)
  assert_eq(m.length(), 1, msg="expected one \{label}")
  m[0]
}

///|
fn TreeFx::click_key(self : TreeFx, key : UInt64) -> Unit raise {
  let id = self.f.scene().find_unique_by_key(key)
  let r = self.f.scene().abs_rect(id).unwrap()
  self.f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Down)
  self.f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Up)
  self.f.frame()
}

///|
test "tree AX exposes one tree and visible items with expansion and depth" {
  let t = make_tree()
  let recs = t.f.ax()
  assert_eq(recs.filter(r => r.role == 35U).map(r => r.label), ["Files"])
  let rows = recs.filter(r => r.role == 36U)
  assert_eq(rows.map(r => r.label), [
    "Documents", "Unavailable", "Readme", "Archive", "Notes",
  ])
  assert_false(recs.any(r => r.label == "Hidden file"))
  // Documents is selected, Readme is active; the disabled row is neither pressable nor enabled.
  assert_eq(rows.map(r => (r.flags & ax_selected) != 0U), [
    true, false, false, false, false,
  ])
  assert_eq(rows.map(r => (r.flags & 1024U) != 0U), [
    false, false, true, false, false,
  ])
  assert_eq(rows.map(r => (r.flags & ax_press) != 0U), [
    true, false, true, true, true,
  ])
  assert_eq(rows[1].flags & ax_enabled, 0U)
  assert_eq(rows.map(r => r.row_index), [1, 2, 2, 1, 1])
  assert_eq(rows.map(r => r.flags & 0x1100U), [0x1100U, 0U, 0U, 0x1000U, 0U])
}

///|
test "tree keeps a disabled selection while focus falls back to none" {
  let t = make_tree(active=2UL, selected=2UL)
  let recs = t.f.ax()
  let option = recs.filter(r => r.role == 36U && r.label == "Unavailable")[0]
  assert_true((option.flags & ax_selected) != 0U)
  assert_eq(option.flags & (ax_enabled | ax_press), 0U)
  assert_false(recs.any(r => r.role == 36U && (r.flags & 1024U) != 0U))
}

///|
test "tree keyboard drives selection and expansion from a single Tab stop" {
  let t = make_tree()
  let f = t.f
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(t.before))
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(t.root))
  let steps : Array[(UInt32, String, UInt64, UInt64)] = [
    (@engine.vk_home, "Documents", 1UL, 1UL),
    (@engine.vk_down, "Readme", 3UL, 1UL),
    (@engine.vk_up, "Documents", 1UL, 1UL),
    (@engine.vk_right, "Readme", 3UL, 1UL),
    (@engine.vk_return, "Readme", 3UL, 3UL),
    (@engine.vk_left, "Documents", 1UL, 3UL),
    (@engine.vk_left, "Documents", 1UL, 3UL),
    (@engine.vk_right, "Documents", 1UL, 3UL),
    (@engine.vk_end, "Notes", 6UL, 3UL),
    (@engine.vk_space, "Notes", 6UL, 6UL),
  ]
  for s in steps {
    f.press(s.0) |> ignore
    f.frame()
    assert_true(f.is_focused(t.root))
    assert_eq(t.selected.get(), s.3)
    let active = f.ax().filter(r => r.role == 36U && (r.flags & 1024U) != 0U)
    assert_eq(active.map(r => r.label), [s.1])
  }
  // Collapsing and re-expanding Documents reported both, in order.
  assert_true(
    t.events.val == ["select 3", "collapse 1", "expand 1", "select 6"],
  )
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(t.after))
}

///|
test "tree row and disclosure clicks do different things" {
  let t = make_tree()
  t.click_key(part_key_of(40UL, 3UL))
  assert_true(t.events.val == ["select 3"])
  assert_true((t.rec(36U, "Readme").flags & ax_selected) != 0U)
  t.click_key(part_key_of(40UL, 4UL ^ 0x545245455F444953UL))
  assert_true(t.events.val == ["select 3", "expand 4"])
  assert_true(t.f.ax().any(r => r.role == 36U && r.label == "Hidden file"))
  assert_eq(t.selected.get(), 3UL)
  t.click_key(part_key_of(40UL, 4UL ^ 0x545245455F444953UL))
  assert_true(t.events.val == ["select 3", "expand 4", "collapse 4"])
  assert_false(t.f.ax().any(r => r.label == "Hidden file"))
  assert_eq(t.rec(36U, "Archive").flags & 0x1100U, 0x1000U)
  // A click on the disabled row does nothing.
  t.click_key(part_key_of(40UL, 2UL))
  assert_eq(t.events.val.length(), 3)
}

///|
test "a disabled tree has no Tab stop and no actionable rows or disclosures" {
  let t = make_tree(enabled=false)
  let f = t.f
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(t.before))
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(t.after))
  for r in f.ax() {
    if r.role == 36U {
      assert_eq(r.flags & (ax_enabled | ax_press), 0U)
    }
  }
  t.click_key(part_key_of(40UL, 3UL))
  f.press(@engine.vk_down) |> ignore
  assert_eq(t.events.val.length(), 0)
}

///|
fn make_tree_view(
  data : Array[@widgets.TreeItem],
  active~ : UInt64 = 1UL,
  selected~ : UInt64 = 0UL,
  enabled~ : Bool = true,
) -> (
  TreeFx,
  @signal.VirtualListHandle,
  @signal.Signal[Array[@widgets.TreeItem]],
) raise {
  let f = fx()
  let items = f.scope.signal(data)
  let sel = f.scope.signal(selected)
  let events = Ref([])
  let branch = (k : UInt64, state : @widgets.TreeBranch) => {
    items.set(
      items
      .peek()
      .map(it => if it.key == k { { ..it, branch: state, } } else { it }),
    )
  }
  let tab_stop = () => {
    let node = f.ui.surface(
      f.scope,
      f.root,
      layout=@engine.LayoutStyle::default().with_h(Pt(12.0)),
    )
    node.bind_control_flags(() => @engine.ctrl_focusable)
    node
  }
  let before = tab_stop()
  let list = f.ui.tree_view(
    f.scope,
    f.root,
    40UL,
    "Files",
    () => items.get(),
    () => sel.get(),
    viewport_h=f.ui.metrics.peek().row_h_pt * 6.0,
    overscan=0,
    stride=1,
    initial_active=active,
    enabled=() => enabled,
    on_select=k => {
      events.val.push("select \{k}")
      sel.set(k)
    },
    on_expand=k => {
      events.val.push("expand \{k}")
      branch(k, Expanded)
    },
    on_collapse=k => {
      events.val.push("collapse \{k}")
      branch(k, Collapsed)
    },
  )
  let after = tab_stop()
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(before))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(if enabled { list.node() } else { after }))
  ({ f, selected: sel, root: list.node(), events, before, after, }, list, items)
}

///|
fn TreeFx::expect_cursor(
  self : TreeFx,
  list : @signal.VirtualListHandle,
  index : Int32,
  label : String,
) -> Unit raise {
  assert_eq(self.f.driver.list_cursor(list), index, msg=label)
  let (start, end) = list.window()
  assert_true(start <= index && index < end, msg=label)
  let rows = self.f.ax().filter(r => r.role == 36U && has(r.flags, ax_active))
  assert_eq(rows.map(r => r.label), [label])
}

///|
fn TreeFx::disclose(self : TreeFx, label : String) -> Unit raise {
  let item = self.rec(36U, label)
  let kind = if has(item.flags, ax_expanded) { 5 } else { 4 }
  assert_true(self.f.driver.push_ax_action_packed(kind, item.packed))
  self.f.frame()
}

///|
test "tree_view limits mounted rows, reveals keyboard targets and activates unmounted rows" {
  let data = Array::makei(10000, i => {
    @widgets.TreeItem::new((i + 1).to_uint64(), "File \{i}")
  })
  let (t, list, _) = make_tree_view(data)
  assert_eq(list.total_rows(), 10000)
  assert_true(list.mounted_rows() <= 7)
  t.expect_cursor(list, 0, "File 0")
  // Move the viewport independently of the cursor before each keystroke.
  for
    (code, target) in [
      (@engine.vk_down, 1),
      (@engine.vk_page_down, 7),
      (@engine.vk_page_up, 1),
      (@engine.vk_up, 0),
      (@engine.vk_end, 9999),
      (@engine.vk_home, 0),
    ] {
    list.reveal_row(5000) |> ignore
    t.f.frame()
    assert_true(list.row_id(target) is None)
    assert_true(list.mounted_rows() <= 7)
    t.f.step_key(code)
    t.expect_cursor(list, target, "File \{target}")
    assert_true(list.mounted_rows() <= 7)
  }
  t.f.step_key(@engine.vk_end)
  list.reveal_row(0) |> ignore
  t.f.frame()
  assert_true(list.row_id(9999) is None)
  t.f.step_key(@engine.vk_return)
  t.f.step_key(@engine.vk_home)
  t.f.step_key(@engine.vk_space)
  assert_eq(t.events.val, ["select 10000", "select 1"])
}

///|
test "tree_view keyboard and AX disclosures update visible options and keyed selection" {
  let (t, list, items) = make_tree_view(tree_data(), selected=6UL)
  let box = t.f.ax_of(list.node())
  assert_eq((box.role, box.label), (35U, "Files"))
  let labels = (role : UInt32) => {
    t.f.ax().filter(r => r.role == role).map(r => r.label)
  }
  assert_eq(labels(36U), [
    "Documents", "Unavailable", "Readme", "Archive", "Notes",
  ])
  assert_eq(t.rec(36U, "Documents").flags & 0x1100U, 0x1100U)
  assert_eq(t.rec(36U, "Archive").flags & 0x1100U, 0x1000U)
  assert_eq(t.rec(36U, "Readme").row_index, 2)
  t.expect_cursor(list, 0, "Documents")
  t.f.step_key(@engine.vk_left)
  assert_eq(list.total_rows(), 3)
  assert_eq(labels(36U), ["Documents", "Archive", "Notes"])
  assert_true(has(t.rec(36U, "Notes").flags, ax_selected))
  t.f.step_key(@engine.vk_right)
  assert_eq(list.total_rows(), 5)
  assert_eq(labels(36U)[2], "Readme")
  t.disclose("Archive")
  assert_eq(list.total_rows(), 6)
  assert_eq(labels(36U)[4], "Hidden file")
  assert_true(has(t.rec(36U, "Notes").flags, ax_selected))
  t.disclose("Archive")
  assert_eq(list.total_rows(), 5)
  assert_false(labels(36U).contains("Hidden file"))
  items.set([@widgets.TreeItem::new(9UL, "First")] + items.peek())
  t.f.frame()
  assert_eq(labels(36U)[5], "Notes")
  assert_eq(
    t.f
    .ax()
    .filter(r => r.role == 36U && has(r.flags, ax_selected))
    .map(r => r.label),
    ["Notes"],
  )
  assert_eq(t.events.val, ["collapse 1", "expand 1", "expand 4", "collapse 4"])
}

///|
test "tree_view skips inert rows in both directions and reveals a collapsed ancestor" {
  let data = [
    @widgets.TreeItem::new(10UL, "First", disabled=true),
    @widgets.TreeItem::new(1UL, "Root", branch=Expanded),
    @widgets.TreeItem::new(
      2UL,
      "Locked",
      depth=1,
      branch=Expanded,
      disabled=true,
    ),
    @widgets.TreeItem::new(0UL, "Zero", depth=2, branch=Expanded),
  ]
  for i in 4..<11 {
    data.push(
      @widgets.TreeItem::new(
        (100 + i).to_uint64(),
        "Skip \{i}",
        depth=3,
        disabled=true,
      ),
    )
  }
  data.push(@widgets.TreeItem::new(3UL, "Child", depth=3))
  // Keep enough trailing rows that shrinking the list alone cannot reveal Root.
  for i in 0..<20 {
    data.push(
      @widgets.TreeItem::new((200 + i).to_uint64(), "Tail \{i}", disabled=true),
    )
  }
  let (t, list, items) = make_tree_view(data, selected=2UL)
  assert_true(has(t.rec(36U, "Locked").flags, ax_selected))
  for name in ["Locked", "Zero"] {
    let r = t.rec(36U, name)
    assert_false(t.f.driver.push_ax_action_packed(5, r.packed))
    assert_false(has_any(r.flags, ax_enabled | ax_press | ax_active))
    assert_false(t.f.driver.push_ax_action_packed(1, r.packed))
  }
  for
    (forward, back) in [
      (@engine.vk_down, @engine.vk_up),
      (@engine.vk_page_down, @engine.vk_page_up),
      (@engine.vk_end, @engine.vk_home),
      (@engine.vk_right, @engine.vk_left),
    ] {
    assert_true(list.row_id(11) is None)
    t.f.step_key(forward)
    t.expect_cursor(list, 11, "Child")
    assert_true(list.row_id(1) is None)
    t.f.step_key(back)
    t.expect_cursor(list, 1, "Root")
  }
  t.f.step_key(@engine.vk_right)
  t.f.step_key(@engine.vk_space)
  assert_eq(t.events.val, ["select 3"])
  items.set(
    data.map(it => if it.key == 1UL { { ..it, branch: Collapsed, } } else { it }),
  )
  t.f.frame()
  assert_eq(list.total_rows(), 22)
  t.expect_cursor(list, 1, "Root")
  assert_eq(t.selected.get(), 3UL)
  assert_false(t.f.ax().any(r => r.label == "Child"))
}

///|
test "tree_view pointer release follows the pressed key or ignores a hidden or removed item" {
  let (t, list, items) = make_tree_view(tree_data())
  let press_across = (row : Int32, next : Array[@widgets.TreeItem]) => {
    let r = t.f.scene().abs_rect(list.row_id(row).unwrap()).unwrap()
    let x = r.x + r.w / 2.0
    let y = r.y + r.h / 2.0
    t.f.driver.push_pointer(x, y, Down)
    items.set(next)
    t.f.frame()
    t.f.driver.push_pointer(x, y, Up)
    t.f.frame()
  }
  // Inserting above Notes leaves Archive under the pointer.
  press_across(4, [@widgets.TreeItem::new(9UL, "First")] + tree_data())
  assert_eq(t.events.val, ["select 6"])
  t.expect_cursor(list, 5, "Notes")
  let folded = items
    .peek()
    .map(it => if it.key == 1UL { { ..it, branch: Collapsed, } } else { it })
  // Readme is replaced by Notes, then Archive is replaced by Notes.
  press_across(3, folded)
  press_across(2, folded.filter(it => it.key != 4UL))
  assert_eq(t.events.val, ["select 6"])
}

///|
fn TreeFx::click_row(
  self : TreeFx,
  list : @signal.VirtualListHandle,
  row : Int32,
) -> Unit raise {
  let r = self.f.scene().abs_rect(list.row_id(row).unwrap()).unwrap()
  self.f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Down)
  self.f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Up)
  self.f.frame()
}

///|
test "tree_view has no active row when only disabled and zero keys remain" {
  let (t, list, _) = make_tree_view(
    [
      @widgets.TreeItem::new(2UL, "Locked", branch=Collapsed, disabled=true),
      @widgets.TreeItem::new(0UL, "Zero", branch=Collapsed),
    ],
    active=2UL,
    selected=2UL,
  )
  t.click_row(list, 0)
  t.click_row(list, 1)
  assert_true(t.f.is_focused(list.node()))
  for
    key in [
      @engine.vk_down, @engine.vk_return, @engine.vk_right, @engine.vk_space,
    ] {
    t.f.step_key(key)
    assert_eq(t.f.driver.list_cursor(list), -1)
  }
  assert_eq(t.events.val.length(), 0)
  assert_true(has(t.rec(36U, "Locked").flags, ax_selected))
  assert_false(t.f.ax().any(r => r.role == 36U && has(r.flags, ax_active)))
}

///|
test "disabled tree_view skips Tab and ignores row, disclosure and keyboard actions" {
  let (t, list, _) = make_tree_view(tree_data(), enabled=false, selected=3UL)
  assert_true(t.f.is_focused(t.after))
  let controls = t.f.ax().filter(r => r.role == 36U)
  assert_eq(controls.length(), 5)
  for r in controls {
    assert_false(has_any(r.flags, ax_enabled | ax_press | ax_active))
    assert_false(t.f.driver.push_ax_action_packed(1, r.packed))
  }
  assert_true(has(t.rec(36U, "Readme").flags, ax_selected))
  t.click_row(list, 0)
  for
    key in [
      @engine.vk_down, @engine.vk_left, @engine.vk_right, @engine.vk_return, @engine.vk_space,
    ] {
    t.f.step_key(key)
  }
  assert_false(t.f.is_focused(list.node()))
  assert_eq(t.events.val.length(), 0)
  assert_eq(list.total_rows(), 5)
}

///|
test "tree type ahead skips collapsed children and reveals virtual matches" {
  let t = make_tree()
  t.f.step_key(@engine.vk_tab)
  t.f.step_key(@engine.vk_tab)
  t.f.type_char('h')
  t.f.type_char('n')
  t.f.step_key(@engine.vk_return)
  assert_eq(t.selected.get(), 6UL)
  let data = Array::makei(50, i => {
    @widgets.TreeItem::new(
      (i + 1).to_uint64(),
      if i == 49 {
        "Zulu"
      } else if i == 1 {
        "Zero"
      } else {
        "File"
      },
      disabled=i == 2,
    )
  })
  let (v, list, _) = make_tree_view(data)
  for (i, name) in [(1, "Zero"), (49, "Zulu"), (1, "Zero")] {
    v.f.type_char('z')
    v.expect_cursor(list, i, name)
  }
}

///|
test "typing in a row editor leaves tree and tree_view cursors alone" {
  for use_list in [false, true] {
    let f = fx()
    let rows = [
      @widgets.TreeItem::new(1UL, "Alpha"),
      @widgets.TreeItem::new(2UL, "Beta"),
    ]
    let row = if use_list {
      let list = f.ui.tree_view(
        f.scope,
        f.root,
        40UL,
        "Files",
        () => rows,
        () => 1UL,
        viewport_h=120.0,
      )
      f.frame()
      list.row_id(0).unwrap()
    } else {
      f.ui.tree(f.scope, f.root, 40UL, "Files", () => rows, () => 1UL) |> ignore
      f.frame()
      f.scene().find_unique_by_key(@widgets.part_key(40UL, 1UL))
    }
    let editor = @signal.NodeHandle::box(f.scope, f.scene(), 45UL)
    assert_true(f.scene().append_child(row, editor.id()))
    let buf = @signal.TextBuffer::new(f.scope, initial="")
    let field = f.ui.text_input(f.scope, editor, 46UL, buf)
    f.frame()
    assert_true(f.driver.focus_id(field.id()))
    f.driver.push_key(@signal.KeyInput::key(1U, chars="b")) |> ignore
    f.frame()
    assert_eq(buf.text(), "b")
    assert_eq(
      f
      .ax()
      .filter(r => r.role == 36U && has(r.flags, ax_active))
      .map(r => r.label),
      ["Alpha"],
    )
  }
}

///|
test "one focused tree takes Unicode text, longer prefixes and repeated initials" {
  let rows = ["Other", "北京", "北城", "北山", "山口", "🦉森林"].mapi((
      i,
      s,
    ) => @widgets.TreeItem::new((i + 1).to_uint64(), s, disabled=i == 2),
  )
  let (t, list, _) = make_tree_view(rows)
  let d = t.f.driver
  assert_true(d.ime_model() is None)
  d.set_frame_time(20UL)
  t.f.type_char('北')
  t.expect_cursor(list, 1, "北京")
  d.set_frame_time(150UL)
  t.f.type_char('山')
  t.expect_cursor(list, 3, "北山")
  d.set_frame_time(1700UL)
  t.f.type_char('北')
  t.expect_cursor(list, 1, "北京")
  t.f.type_char('北')
  t.expect_cursor(list, 3, "北山")
  d.set_frame_time(3000UL)
  t.f.type_char('山')
  t.expect_cursor(list, 4, "山口")
  t.f.type_char('🦉')
  t.expect_cursor(list, 5, "🦉森林")
  d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, '北')) |> ignore
  t.expect_cursor(list, 5, "🦉森林")
  assert_true(d.ime_model() is None)
}
