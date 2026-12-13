///|
fn p60_expect_steps(
  items : Array[@base.TreeItem],
  cases : Array[(UInt64, UInt64, @base.TreeEvent, UInt64, @base.TreeOutcome)],
) -> Unit raise {
  for (active, selected, event, next, outcome) in cases {
    let (model, result) = @base.tree_update(
      @base.TreeModel::new(active~),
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
fn p60_tree_items() -> Array[@base.TreeItem] {
  [
    @base.TreeItem::new(10UL, "Disabled first", disabled=true),
    @base.TreeItem::new(20UL, "Root", branch=Expanded),
    @base.TreeItem::new(
      21UL,
      "Disabled child",
      depth=1,
      branch=Collapsed,
      disabled=true,
    ),
    @base.TreeItem::new(22UL, "Folded", depth=1, branch=Collapsed),
    @base.TreeItem::new(23UL, "Hidden branch", depth=9, branch=Expanded),
    @base.TreeItem::new(24UL, "Hidden grandchild", depth=9),
    @base.TreeItem::new(25UL, "Visible child", depth=1),
    @base.TreeItem::new(30UL, "Lazy folder", depth=-4, branch=Collapsed),
    @base.TreeItem::new(40UL, "Disabled last", disabled=true),
  ]
}

///|
test "TreeView SetActive and Edge navigate visible enabled rows without selecting" {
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
test "TreeView Left and Right navigate branches and clamp preorder depths" {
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
      @base.TreeItem::new(1UL, "Root", depth=9, branch=Expanded),
      @base.TreeItem::new(
        2UL,
        "Disabled parent",
        depth=5,
        branch=Expanded,
        disabled=true,
      ),
      @base.TreeItem::new(3UL, "Leaf", depth=9),
    ],
    [(3UL, 0UL, Left, 1UL, Idle)],
  )
}

///|
test "TreeView Right reaches the first enabled visible descendant through a disabled branch" {
  p60_expect_steps(
    [
      @base.TreeItem::new(1UL, "Root", branch=Expanded),
      @base.TreeItem::new(
        2UL,
        "Disabled folder",
        depth=1,
        branch=Expanded,
        disabled=true,
      ),
      @base.TreeItem::new(3UL, "Grandchild", depth=2),
      @base.TreeItem::new(4UL, "Enabled direct child", depth=1),
    ],
    [(1UL, 0UL, Right, 3UL, Idle)],
  )
}

///|
test "TreeView activates and toggles only eligible rows" {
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
test "TreeView resolves hidden focus and falls back to visible enabled selection" {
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
let p60_tree_key : UInt64 = @element.hash_key_str("p60-tree")

///|
let p60_before_key : UInt64 = @element.hash_key_str("p60-before")

///|
let p60_after_key : UInt64 = @element.hash_key_str("p60-after")

///|
priv struct P60TreeState {
  model : @base.TreeModel
  items : Array[@base.TreeItem]
  selected : UInt64
  events : Array[@base.TreeEvent]
}

///|
fn p60_tree_run(
  active~ : UInt64 = 3UL,
  selected~ : UInt64 = 1UL,
  disabled~ : Bool = false,
) -> ControlsHarness[P60TreeState, @base.TreeEvent] raise {
  let theme = @base.Theme::light()
  let app : @element.App[P60TreeState, @base.TreeEvent] = {
    update: fn(state, event) {
      let (model, outcome) = @base.tree_update(
        state.model,
        event,
        state.items,
        state.selected,
      )
      let items = match outcome {
        Expand(key) | Collapse(key) =>
          state.items.map(item => {
            if item.key == key {
              {
                ..item,
                branch: if outcome is Expand(_) {
                  Expanded
                } else {
                  Collapsed
                },
              }
            } else {
              item
            }
          })
        _ => state.items
      }
      let selected = if outcome is Selected(key) { key } else { state.selected }
      { model, items, selected, events: state.events + [event], }
    },
    view: fn(state) {
      @element.div()
      .col()
      .children([
        @element.div().key(p60_before_key).h_pt(12.0).focusable(),
        @base.tree_view(
          state.model,
          event => event,
          "Files",
          state.items,
          state.selected,
          theme,
          p60_tree_key,
          disabled~,
        ),
        @element.div().key(p60_after_key).h_pt(12.0).focusable(),
      ])
    },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, {
    model: @base.TreeModel::new(active~),
    items: [
      @base.TreeItem::new(1UL, "Documents", branch=Expanded),
      @base.TreeItem::new(2UL, "Unavailable", depth=1, disabled=true),
      @base.TreeItem::new(3UL, "Readme", depth=1),
      @base.TreeItem::new(4UL, "Archive", branch=Collapsed),
      @base.TreeItem::new(5UL, "Hidden file", depth=1),
      @base.TreeItem::new(6UL, "Notes"),
    ],
    selected,
    events: [],
  })
}

///|
test "TreeView AX exposes one listbox, visible options and nested disclosures" {
  let h = p60_tree_run()
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  let lists = nodes.filter(n => n.role is ListBox)
  assert_eq(lists.map(n => n.label), ["Files"])
  let list = nodes.search_by(n => n.role is ListBox).unwrap()
  let rows = nodes.filter(n => n.role is ListOption(_, _))
  assert_eq(nodes.filter(n => n.parent_idx == list), rows)
  assert_eq(rows.map(n => n.label), [
    "Documents", "Unavailable", "Readme", "Archive", "Notes",
  ])
  assert_false(nodes.any(n => n.label == "Hidden file"))
  assert_eq(rows.map(n => n.role), [
    ListOption(true, false),
    ListOption(false, false),
    ListOption(false, true),
    ListOption(false, false),
    ListOption(false, false),
  ])
  assert_eq(rows.map(n => n.pressable), [true, false, true, true, true])
  assert_false(rows[1].enabled)
  assert_eq(
    nodes
    .filter(n => {
      n.role is Button &&
      n.parent_idx >= 0 &&
      nodes[n.parent_idx].role is ListOption(_, _)
    })
    .map(n => n.label),
    ["Collapse Documents", "Expand Archive"],
  )
  for
    (parent, name) in [
      ("Documents", "Collapse Documents"),
      ("Archive", "Expand Archive"),
    ] {
    let disclosure = h.ax_node(name)
    assert_true(disclosure.pressable)
    assert_eq(nodes[disclosure.parent_idx].label, parent)
  }
}

///|
test "TreeView AX keeps disabled selection while focus falls back to none" {
  let h = p60_tree_run(active=2UL, selected=2UL)
  let option = h.ax_node("Unavailable")
  assert_true(option.role is ListOption(true, false))
  assert_false(option.enabled || option.pressable)
  assert_false(
    h.rt.capture_ax_snapshot().unwrap().nodes.any(n => {
      n.role is ListOption(_, true)
    }),
  )
}

///|
test "TreeView keyboard drives controlled updates from a single Tab stop" {
  let h = p60_tree_run()
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_before_key))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_tree_key))
  assert_eq(h.rt.state().events, [])
  let steps : Array[(UInt32, @base.TreeEvent, UInt64, UInt64)] = [
    (@engine.vk_home, Edge(false), 1UL, 1UL),
    (@engine.vk_down, SetActive(1), 3UL, 1UL),
    (@engine.vk_up, SetActive(1), 1UL, 1UL),
    (@engine.vk_right, Right, 3UL, 1UL),
    (@engine.vk_return, Activate(2), 3UL, 3UL),
    (@engine.vk_left, Left, 1UL, 3UL),
    (@engine.vk_left, Left, 1UL, 3UL),
    (@engine.vk_right, Right, 1UL, 3UL),
    (@engine.vk_end, Edge(true), 6UL, 3UL),
    (@engine.vk_space, Confirm, 6UL, 6UL),
  ]
  for (key, event, active, selected) in steps {
    let before = h.rt.state().events
    h.frame([p51_key(key)])
    assert_eq(h.rt.state().events, before + [event])
    assert_eq(h.rt.scene().focused_id(), h.id(p60_tree_key))
    assert_eq(
      (h.rt.state().model.active, h.rt.state().selected),
      (active, selected),
    )
  }
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_after_key))
  assert_eq(h.rt.state().events, steps.map(step => step.1))
}

///|
test "TreeView row and disclosure clicks dispatch distinct controlled actions" {
  let h = p60_tree_run()
  p51b3_click_rect(h, h.ax_node("Readme").rect)
  assert_eq(h.rt.state().events, [Click(3UL)])
  assert_true(h.ax_node("Readme").role is ListOption(true, true))
  p51b3_click_rect(h, h.ax_node("Expand Archive").rect)
  assert_eq(h.rt.state().events, [Click(3UL), Toggle(4UL)])
  assert_true(h.ax_node("Hidden file").role is ListOption(false, false))
  assert_true(h.ax_node("Archive").role is ListOption(false, true))
  p51b3_click_rect(h, h.ax_node("Collapse Archive").rect)
  assert_eq(h.rt.state().events, [Click(3UL), Toggle(4UL), Toggle(4UL)])
  assert_false(
    h.rt.capture_ax_snapshot().unwrap().nodes.any(n => n.label == "Hidden file"),
  )
  assert_true(h.ax_node("Expand Archive").role is Button)
  assert_eq(h.rt.state().selected, 3UL)
}

///|
test "TreeView disabled skips Tab and exposes no actionable rows or disclosures" {
  let h = p60_tree_run(disabled=true)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_before_key))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_after_key))
  for label in ["Files", "Readme", "Expand Archive"] {
    let node = h.ax_node(label)
    assert_false(node.enabled || node.pressable)
    p51b3_click_rect(h, node.rect)
  }
  h.frame([
    p51_key(@engine.vk_down),
    p51_key(@engine.vk_return),
    p51_key(@engine.vk_space),
  ])
  assert_eq(h.rt.state().events, [])
}
