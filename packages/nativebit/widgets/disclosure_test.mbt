///|
fn assert_disclosure(
  item : AxView,
  label : String,
  expanded : Bool,
) -> Unit raise {
  assert_eq(
    (item.role, item.label, has(item.flags, ax_expanded)),
    (27U, label, expanded),
  )
}

///|
test "accordion_toggle replaces or appends a missing key without mutating the input" {
  let open = [2UL, 4UL]
  assert_eq(@widgets.accordion_toggle([], 3UL), [3UL])
  assert_eq(@widgets.accordion_toggle(open, 3UL), [3UL])
  assert_eq(@widgets.accordion_toggle(open, 3UL, multiple=true), [2UL, 4UL, 3UL])
  assert_eq(@widgets.accordion_toggle(open, 2UL, multiple=true), [4UL])
  assert_eq(@widgets.accordion_toggle([2UL], 2UL), [])
  assert_eq(@widgets.accordion_toggle([2UL], 2UL, collapsible=false), [2UL])
  assert_eq(open, [2UL, 4UL])
}

///|
test "collapsible exposes expansion and owns a fresh scope per opening" {
  let f = fx()
  let open = f.scope.signal(false)
  let events = []
  let header = f.ui.collapsible(
    f.scope,
    f.root,
    10UL,
    () => "Details",
    () => open.get(),
    v => open.set(v),
    (sc, body) => {
      events.push("build")
      sc.on_cleanup(() => events.push("cleanup"))
      f.ui.button(sc, body, 11UL, () => "Edit", () => ()) |> ignore
    },
  )
  assert_disclosure(f.ax_of(header), "Details", false)
  assert_eq(events, [])
  f.click(header)
  assert_disclosure(f.ax_of(header), "Details", true)
  assert_eq(events, ["build"])
  assert_true(f.driver.focus_id(header.id()))
  f.step_key(@engine.vk_space)
  assert_false(open.get())
  assert_eq(events, ["build", "cleanup"])
  assert_false(f.scene().find_by_key(11UL).is_present())
  f.step_key(@engine.vk_return)
  assert_true(open.get())
  assert_eq(events, ["build", "cleanup", "build"])
  assert_eq(f.ax_by_key(11UL).label, "Edit")
  assert_true(f.driver.push_ax_action(1, header.key()))
  assert_disclosure(f.ax_of(header), "Details", false)
  assert_true(f.driver.push_ax_action(4, header.key()))
  assert_disclosure(f.ax_of(header), "Details", true)
  assert_true(f.driver.push_ax_action(4, header.key()))
  f.frame()
  assert_eq(events, ["build", "cleanup", "build", "cleanup", "build"])
}

///|
test "collapsible returns focus from its content and preserves outside focus on close" {
  let f = fx()
  let open = f.scope.signal(true)
  let header = f.ui.collapsible(
    f.scope,
    f.root,
    10UL,
    () => "Details",
    () => open.get(),
    v => open.set(v),
    (sc, body) => f.ui.button(sc, body, 11UL, () => "Edit", () => ()) |> ignore,
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(11UL))
  f.click(header)
  f.frame()
  assert_false(open.get())
  assert_true(f.is_focused(header))
  f.step_key(@engine.vk_space)
  check_region_focus(f, header.key(), 11UL, v => open.set(v))
}

///|
fn check_region_focus(
  f : Fx,
  header : UInt64,
  inside : UInt64,
  set_open : (Bool) -> Unit,
) -> Unit raise {
  let other = f.ui.button(f.scope, f.root, 30UL, () => "Other", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(inside))
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(5, header))
  f.frame()
  assert_false(f.scene().find_by_key(inside).is_present())
  assert_true(f.on(header))
  set_open(true)
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(inside))
  set_open(false)
  f.frame()
  assert_false(f.scene().find_by_key(inside).is_present())
  assert_true(f.on(header))
  set_open(true)
  f.frame()
  assert_true(f.scene().find_by_key(inside).is_present())
  assert_true(f.driver.focus_id(other.id()))
  set_open(false)
  f.frame()
  assert_false(f.scene().find_by_key(inside).is_present())
  assert_true(f.is_focused(other))
}

///|
test "accordion restores focus and rebuilds disposed content on section changes" {
  let f = fx()
  let open = f.scope.signal([11UL])
  let events = []
  let first = @widgets.AccordionItem::new(11UL, "Shipping", (sc, body) => {
    events.push("build")
    sc.on_cleanup(() => events.push("cleanup"))
    f.ui.button(sc, body, 21UL, () => "Change", () => ()) |> ignore
  })
  let second = @widgets.AccordionItem::new(12UL, "Billing", (_, _) => ())
  f.ui.accordion(
    f.scope,
    f.root,
    10UL,
    "Questions",
    [first, second],
    () => open.get(),
    next => open.set(next),
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(21UL))
  f.click_key(12UL)
  f.frame()
  assert_eq(events, ["build", "cleanup"])
  assert_true(f.on(12UL))
  f.click_key(11UL)
  f.frame()
  assert_eq(events, ["build", "cleanup", "build"])
  assert_eq(f.ax_by_key(21UL).label, "Change")
  f.step_key(@engine.vk_tab)
  assert_true(f.on(21UL))
  // AX Press opens Billing while keyboard focus is still inside Shipping.
  assert_true(f.driver.push_ax_action(1, 12UL))
  f.frame()
  assert_eq(open.get(), [12UL])
  assert_true(f.on(11UL))
  open.set([11UL])
  f.frame()
  check_region_focus(f, 11UL, 21UL, v => open.set(if v { [11UL] } else { [] }))
}

///|
fn make_accordion(
  f : Fx,
  multiple~ : Bool = false,
  collapsible~ : Bool = true,
) -> @signal.Signal[Array[UInt64]] {
  let open : @signal.Signal[Array[UInt64]] = f.scope.signal([])
  let empty = (_ : @signal.Scope, _ : @signal.NodeHandle) => ()
  f.ui.accordion(
    f.scope,
    f.root,
    10UL,
    "Questions",
    [
      @widgets.AccordionItem::new(11UL, "First", empty, disabled=true),
      @widgets.AccordionItem::new(12UL, "Shipping", empty),
      @widgets.AccordionItem::new(13UL, "Billing", empty, disabled=true),
      @widgets.AccordionItem::new(14UL, "Returns", empty),
      @widgets.AccordionItem::new(15UL, "Last", empty, disabled=true),
    ],
    () => open.get(),
    next => open.set(next),
    multiple~,
    collapsible~,
  )
  |> ignore
  open
}

///|
test "accordion wraps through enabled headers without opening them" {
  let f = fx()
  let open = make_accordion(f)
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(12UL))
  for
    step in [
      (@engine.vk_up, 14UL),
      (@engine.vk_down, 12UL),
      (@engine.vk_down, 14UL),
      (@engine.vk_up, 12UL),
      (@engine.vk_end, 14UL),
      (@engine.vk_home, 12UL),
    ] {
    f.step_key(step.0)
    assert_true(f.on(step.1))
  }
  assert_eq(open.get(), [])
  for key in [11UL, 13UL, 15UL] {
    assert_false(has_any(f.ax_by_key(key).flags, ax_enabled | ax_press))
    f.click_key(key)
    assert_eq(open.get(), [])
    assert_false(f.driver.push_ax_action(1, key))
    assert_false(f.driver.push_ax_action(4, key))
    assert_eq(open.get(), [])
  }
}

///|
test "single accordion switches by Space and Return and publishes the AX state" {
  let f = fx()
  let open = make_accordion(f)
  assert_disclosure(f.ax_by_key(12UL), "Shipping", false)
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_space)
  assert_eq(open.get(), [12UL])
  assert_disclosure(f.ax_by_key(12UL), "Shipping", true)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(open.get(), [14UL])
  assert_disclosure(f.ax_by_key(12UL), "Shipping", false)
  assert_true(f.driver.push_ax_action(4, 12UL))
  assert_eq(open.get(), [12UL])
  assert_disclosure(f.ax_by_key(14UL), "Returns", false)
  assert_true(f.driver.push_ax_action(1, 12UL))
  assert_eq(open.get(), [])
}

///|
test "multiple accordion lets a click close all but the last required section" {
  let f = fx()
  let open = make_accordion(f, multiple=true, collapsible=false)
  f.frame()
  f.click_key(12UL)
  f.frame()
  f.click_key(14UL)
  assert_eq(open.get(), [12UL, 14UL])
  f.frame()
  f.click_key(12UL)
  assert_eq(open.get(), [14UL])
  f.frame()
  f.click_key(14UL)
  assert_eq(open.get(), [14UL])
  assert_eq(f.ax_by_key(14UL).label, "Returns")
  assert_false(has(f.ax_by_key(14UL).flags, ax_enabled))
  assert_false(f.driver.push_ax_action(5, 14UL))
  assert_eq(open.get(), [14UL])
  f.click_key(12UL)
  assert_eq(open.get(), [14UL, 12UL])
  assert_disclosure(f.ax_by_key(14UL), "Returns", true)
}

///|
test "accordion arrows follow the mounted headers after the caller shortens its array" {
  let f = fx()
  let items = [
    @widgets.AccordionItem::new(11UL, "Shipping", (_, _) => ()),
    @widgets.AccordionItem::new(12UL, "Returns", (_, _) => ()),
  ]
  f.ui.accordion(f.scope, f.root, 10UL, "Questions", items, () => [], _ => ())
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(11UL))
  items.pop() |> ignore
  f.step_key(@engine.vk_down)
  assert_true(f.on(12UL))
  f.step_key(@engine.vk_up)
  assert_true(f.on(11UL))
}

///|
test "auto-keyed collapsibles have distinct headers and parts including the open bodies" {
  let f = fx()
  let open = f.scope.signal(false)
  for label in ["Shipping", "Returns"] {
    f.ui.collapsible(
      f.scope,
      f.root,
      0UL,
      () => label,
      () => open.get(),
      v => open.set(v),
      (_, _) => (),
    )
    |> ignore
  }
  f.frame()
  assert_eq(f.scene().duplicate_key_count(), 0)
  open.set(true)
  f.frame()
  assert_eq(f.scene().duplicate_key_count(), 0)
}
