///|
fn panel(id : String, title : String) -> @signal.Panel {
  @signal.Panel::new(id, title, (_, _) => ())
}

///|
test "registry validates the whole batch before publishing any panels" {
  let graph = @sg.Graph::new()
  let owner = @sg.Scope::root(graph)
  let sc = @sg.Scope::root(graph)
  let registry = @signal.PanelRegistry::new(owner)
  assert_true(registry.register(sc, [panel("active", "Original")]))
  let changes = []
  sc.effect(() => changes.push(registry.ids()))
  let fresh = panel("fresh", "Fresh")
  let dead = sc.child()
  dead.dispose()
  let foreign = @sg.Scope::root(@sg.Graph::new())
  assert_true(registry.register(sc, []))
  graph.flush() |> ignore
  assert_eq(changes, [["active"]])
  for invalid in [dead, foreign] {
    assert_false(registry.register(invalid, []))
    assert_false(registry.register(invalid, [fresh]))
  }
  for invalid in [panel("", "Empty"), fresh, panel("active", "Overwrite")] {
    assert_false(registry.register(sc, [fresh, invalid]))
    assert_eq(registry.ids(), ["active"])
    assert_eq(registry.title("fresh"), "fresh")
    assert_eq(registry.title("active"), "Original")
  }
  graph.flush() |> ignore
  assert_eq(changes, [["active"]])
  assert_true(registry.register(sc, [fresh]))
  owner.dispose()
  assert_false(registry.register(sc, []))
  assert_false(registry.register(sc, [panel("late", "Late")]))
  assert_eq(registry.ids(), [])
}

///|
test "registry publishes ordered ids and gives callers independent copies" {
  let graph = @sg.Graph::new()
  let owner = @sg.Scope::root(graph)
  let registry = @signal.PanelRegistry::new(owner)
  let first = owner.child()
  let later = owner.child()
  let changes = []
  owner.effect(() => changes.push(registry.ids()))
  assert_true(registry.register(first, [panel("b", ""), panel("a", "")]))
  graph.flush() |> ignore
  let copy = registry.ids()
  copy[0] = "changed"
  assert_eq(registry.ids(), ["b", "a"])
  assert_true(registry.register(later, [panel("d", ""), panel("c", "")]))
  graph.flush() |> ignore
  first.dispose()
  graph.flush() |> ignore
  later.dispose()
  graph.flush() |> ignore
  assert_eq(changes, [[], ["b", "a"], ["b", "a", "d", "c"], ["d", "c"], []])
}

///|
test "title tracks only its own id across registration lifetimes" {
  let graph = @sg.Graph::new()
  let owner = @sg.Scope::root(graph)
  let registry = @signal.PanelRegistry::new(owner)
  let first = owner.child()
  let titles = []
  let other = []
  assert_true(registry.register(owner, [panel("other", "")]))
  owner.effect(() => titles.push(registry.title("edit")))
  owner.effect(() => other.push(registry.title("other")))
  assert_true(registry.register(first, [panel("edit", "Editor")]))
  graph.flush() |> ignore
  first.dispose()
  graph.flush() |> ignore
  assert_true(registry.register(owner, [panel("edit", "Document")]))
  graph.flush() |> ignore
  assert_eq(titles, ["edit", "Editor", "edit", "Document"])
  assert_eq(other, ["other"])
  owner.dispose()
  assert_eq(registry.title("edit"), "edit")
}

///|
test "mounting an unknown panel leaves no watcher for later registration" {
  let graph = @sg.Graph::new()
  let driver = @sg.SceneDriver::new(graph)
  let root = driver.mount_root(1UL).unwrap()
  let sc = driver.root_scope()
  let registry = @signal.PanelRegistry::new(sc)
  let subscriptions = graph.live_subscriptions()
  let scopes = graph.live_scopes()
  assert_false(registry.mount(sc, root, "late"))
  assert_eq(graph.live_subscriptions(), subscriptions)
  assert_eq(graph.live_scopes(), scopes)
  let builds = []
  let late = @signal.Panel::new("late", "Late", (child, parent) => {
    builds.push(child)
    parent.append(@sg.NodeHandle::box(child, parent.scene(), 2UL)) |> ignore
  })
  assert_true(registry.register(sc, [late]))
  graph.flush() |> ignore
  assert_true(builds.is_empty())
  assert_true(driver.scene().children_ids(root.id()).is_empty())
}

///|
test "mount rejects invalid scopes, parents and ids without building" {
  let graph = @sg.Graph::new()
  let driver = @sg.SceneDriver::new(graph)
  let root = driver.mount_root(1UL).unwrap()
  let sc = driver.root_scope()
  let owner = sc.child()
  let registry = @signal.PanelRegistry::new(owner)
  let builds = []
  let item = @signal.Panel::new("a", "A", (child, _) => builds.push(child))
  assert_true(registry.register(sc, [item]))
  let foreign = @sg.SceneDriver::new(@sg.Graph::new())
  let other = foreign.mount_root(1UL).unwrap()
  let dead = sc.child()
  let gone = @sg.NodeHandle::box(dead, driver.scene(), 2UL)
  dead.dispose()
  let list = @sg.mount_virtual_list(
    sc,
    root,
    3UL,
    row_h=16.0,
    viewport_h=32.0,
    () => 0,
    (_, _, _) => (),
  )
  assert_false(registry.mount(sc, root, ""))
  assert_false(registry.mount(dead, root, "a"))
  assert_false(registry.mount(foreign.root_scope(), root, "a"))
  assert_false(registry.mount(sc, other, "a"))
  assert_false(registry.mount(foreign.root_scope(), other, "a"))
  assert_false(registry.mount(sc, gone, "a"))
  assert_false(registry.mount(sc, list.node(), "a"))
  owner.dispose()
  assert_false(registry.mount(sc, root, "a"))
  graph.flush() |> ignore
  assert_true(builds.is_empty())
}

///|
priv struct PanelDock {
  h : DockHarness
  ui : @widgets.Ui
  registry : @signal.PanelRegistry
  owner : @sg.Scope
  first : @sg.Scope
  left : Array[@sg.NodeHandle]
  right : Array[@sg.NodeHandle]
}

///|
fn PanelDock::body(
  self : PanelDock,
  id : String,
  title : String,
  builds : Array[@sg.NodeHandle],
) -> @signal.Panel {
  @signal.Panel::new(id, title, (child, parent) => {
    let body = self.ui.surface(child, parent, layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
    })
    self.h.driver.set_ax_role(body, Some(Group)) |> ignore
    self.h.driver.set_ax_label(body, "body \{title}") |> ignore
    builds.push(body)
  })
}

///|
fn PanelDock::new() -> PanelDock raise {
  let bounds = @nb.Rect::new(0.0, 0.0, 480.0, 240.0)
  let driver = @sg.SceneDriver::new(
    @sg.Graph::new(),
    viewport_w=bounds.w,
    viewport_h=bounds.h,
  )
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default()
        .with_w(Pt(bounds.w))
        .with_h(Pt(bounds.h)),
    )
    .unwrap()
  let sc = driver.root_scope()
  let palette = @widgets.Palette::dark()
  let ui = @widgets.Ui::new(driver, sc, palette~)
  let tree : @layout.DockNode = Split(
    "main",
    Horizontal,
    0.5,
    Tabs("left", ["edit", "preview"], Some("edit")),
    Tabs("right", ["files"], Some("files")),
  )
  let state = sc.signal(@signal.DockState::new(@layout.DockLayout::new(tree)))
  let h : DockHarness = { driver, state, bounds, palette, }
  let owner = sc.child()
  let registry = @signal.PanelRegistry::new(owner)
  let first = sc.child()
  let dock : PanelDock = { h, ui, registry, owner, first, left: [], right: [], }
  assert_true(
    registry.register(first, [dock.body("edit", "Editor", dock.left)]),
  )
  assert_true(
    registry.register(sc, [
      dock.body("preview", "Preview", dock.left),
      dock.body("files", "Files", dock.right),
    ]),
  )
  @signal.dock_view(
    ui,
    sc,
    root,
    2UL,
    state,
    () => bounds,
    id => registry.title(id),
    (child, parent, id) => registry.mount(child, parent, id) |> ignore,
  )
  |> ignore
  h.frame()
  dock
}

///|
fn DockHarness::check_panel(
  self : DockHarness,
  id : String,
  title : String,
  body : @sg.NodeHandle,
) -> Unit raise {
  let scene = self.driver.scene()
  let tab = self.ax(title, Tab(true))
  let parent = self.ax(title, TabPanel)
  assert_eq(parent.owner_index, tab.index)
  assert_true(
    find_descendant(scene, tab.id, node => {
      scene.text_of(node) is Some((text, _)) && text == title
    })
    is Some(_),
  )
  assert_eq(
    find_descendant(scene, parent.id, id => id == body.id()),
    Some(body.id()),
  )
  assert_eq(self.ax("body \{title}", Group).id, body.id())
  let bounds = self.state.peek().content_bounds(id, self.bounds).unwrap()
  assert_eq(scene.abs_rect(body.id()), Some(bounds))
  assert_eq(parent.rect, bounds)
}

///|
fn assert_panel_released(body : @sg.NodeHandle) -> Unit raise {
  assert_true(body.scope().is_disposed())
  assert_false(body.is_alive())
  assert_false(body.scene().is_valid(body.id()))
}

///|
test "dock replaces only the affected panel across frames and within one turn" {
  let dock = PanelDock::new()
  let h = dock.h
  let sc = h.driver.root_scope()
  let registry = dock.registry
  assert_eq(dock.left.length(), 1)
  assert_eq(dock.right.length(), 1)
  let files = dock.right[0]
  h.check_panel("edit", "Editor", dock.left[0])
  h.check_panel("files", "Files", files)
  dock.first.dispose()
  h.frame()
  assert_panel_released(dock.left[0])
  h.ax("edit", Tab(true)) |> ignore
  let empty = h.ax("edit", TabPanel)
  assert_true(
    h.driver
    .scene()
    .children_ids(h.driver.scene().children_ids(empty.id)[0])
    .is_empty(),
  )
  let second = sc.child()
  assert_true(
    registry.register(second, [dock.body("edit", "Second", dock.left)]),
  )
  h.frame()
  assert_eq(dock.left.length(), 2)
  h.check_panel("edit", "Second", dock.left[1])
  let third = sc.child()
  second.dispose()
  assert_true(registry.register(third, [dock.body("edit", "Third", dock.left)]))
  h.frame()
  assert_panel_released(dock.left[1])
  assert_eq(dock.left.length(), 3)
  h.check_panel("edit", "Third", dock.left[2])
  sc
  .graph()
  .batch(() => {
    third.dispose()
    registry.register(sc, [dock.body("edit", "Fourth", dock.left)]) |> ignore
  })
  h.frame()
  assert_panel_released(dock.left[2])
  assert_eq(dock.left.length(), 4)
  h.check_panel("edit", "Fourth", dock.left[3])
  assert_eq(dock.right.length(), 1)
  h.check_panel("files", "Files", files)
}

///|
test "selection retains hidden panel scopes until the registry owner goes away" {
  let dock = PanelDock::new()
  let h = dock.h
  h.state.set(h.state.peek().update(Select("preview")))
  h.frame()
  assert_eq(dock.left.length(), 2)
  assert_true(dock.left[0].is_alive())
  assert_false(h.driver.focus_id(dock.left[0].id()))
  h.check_panel("preview", "Preview", dock.left[1])
  assert_eq(dock.registry.title("edit"), "Editor")
  dock.owner.dispose()
  h.frame()
  assert_panel_released(dock.left[0])
  assert_panel_released(dock.left[1])
  assert_panel_released(dock.right[0])
  assert_false(dock.first.is_disposed())
  assert_false(h.driver.root_scope().is_disposed())
}

///|
test "unique panel lifetimes release all mount subscriptions and slot scopes" {
  let graph = @sg.Graph::new()
  let driver = @sg.SceneDriver::new(graph)
  let root = driver.mount_root(1UL).unwrap()
  let owner = driver.root_scope()
  let registry = @signal.PanelRegistry::new(owner)
  let scopes = graph.live_scopes()
  let children = owner.child_count()
  let subscriptions = graph.live_subscriptions()
  for i in 0..<128 {
    let id = "panel-\{i}"
    let reg = owner.child()
    let mount = owner.child()
    assert_true(registry.register(reg, [panel(id, id)]))
    assert_true(registry.mount(mount, root, id))
    if i % 2 == 0 {
      reg.dispose()
      graph.flush() |> ignore
      mount.dispose()
    } else {
      mount.dispose()
      reg.dispose()
      graph.flush() |> ignore
    }
    assert_eq(graph.live_scopes(), scopes)
    assert_eq(owner.child_count(), children)
    assert_eq(graph.live_subscriptions(), subscriptions)
  }
  assert_eq(registry.ids(), [])
}

///|
test "nonreactive lookups of unknown titles retain no scopes" {
  let graph = @sg.Graph::new()
  let owner = @sg.Scope::root(graph)
  let registry = @signal.PanelRegistry::new(owner)
  let scopes = graph.live_scopes()
  let children = owner.child_count()
  for i in 0..<256 {
    let id = "unknown-\{i}"
    assert_eq(registry.title(id), id)
    assert_eq(graph.live_scopes(), scopes)
    assert_eq(owner.child_count(), children)
  }
}

///|
test "consumers outside the registry observe teardown before slots are released" {
  let graph = @sg.Graph::new()
  let root = @sg.Scope::root(graph)
  let owner = root.child()
  let registry = @signal.PanelRegistry::new(owner)
  assert_true(registry.register(owner, [panel("edit", "Editor")]))
  let titles = []
  let ids = []
  root.effect(() => titles.push(registry.title("edit")))
  root.effect(() => ids.push(registry.ids()))
  owner.dispose()
  graph.flush() |> ignore
  assert_eq(titles, ["Editor", "edit"])
  assert_eq(ids, [["edit"], []])
  assert_eq(graph.live_subscriptions(), 0)
  root.dispose()
}
