///|
test "install and unload reconcile the current live dock and preserve a user move" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let host = @extensions.ExtensionHost::new(owner, (_ : String) => ())
  let layout = @dock.DockLayout::new(
    Split(
      "split",
      Horizontal,
      0.25,
      Tabs("left", ["files"], Some("files")),
      Tabs("right", ["editor", "retired"], Some("retired")),
    ),
  )
  let dock = owner.signal(@dock.DockState::new(layout))
  assert_true(
    host.install("core", panels=[
      panel("editor", "Editor"),
      panel("files", "Files"),
    ]),
  )
  host.bind_dock(dock)
  graph.flush() |> ignore
  dock.update(state => state.update(MoveTab("files", "right", 0)))
  dock.update(state => state.update(Select("editor")))
  graph.flush() |> ignore
  let moved = dock.peek().layout().root()
  let writes = dock.writes()
  assert_true(host.install("tools", panels=[panel("logs", "Log")]))
  graph.flush() |> ignore
  assert_eq(dock.writes(), writes + 1)
  assert_eq(
    dock.peek().layout().root(),
    @dock.DockNode::Split(
      "split",
      Horizontal,
      0.25,
      Tabs("left", ["logs"], Some("logs")),
      Tabs("right", ["files", "editor"], Some("editor")),
    ),
  )
  assert_true(host.uninstall("tools"))
  graph.flush() |> ignore
  assert_eq(dock.peek().layout().root(), moved)
  owner.dispose()
  assert_eq(graph.live_subscriptions(), 0)
}

///|
test "activation can cancel itself and installation order stays reactive across teardown" {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let owner = root.child()
  let host = @extensions.ExtensionHost::new(owner, (_ : String) => ())
  let mut ids : Array[String] = []
  root.effect(() => ids = host.ids())
  assert_false(host.install(""))
  assert_false(
    host.install("a", panels=[panel("one", "One")], activate=sc => sc.dispose()),
  )
  assert_true(host.install("b"))
  assert_true(host.install("a", panels=[panel("one", "Two")]))
  graph.flush() |> ignore
  assert_eq(ids, ["b", "a"])
  owner.dispose()
  graph.flush() |> ignore
  assert_eq(ids, [])
  assert_eq(graph.live_subscriptions(), 0)
  root.dispose()
}
