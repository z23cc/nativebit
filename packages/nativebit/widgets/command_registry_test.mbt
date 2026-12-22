///|
fn save_command(
  id : UInt32,
  enabled~ : () -> Bool = () => true,
) -> @widgets.Command[String] {
  @widgets.Command::new(
    id,
    "Save",
    "write",
    subtitle="Current document",
    shortcut=@widgets.Shortcut::primary(@engine.mod_ctrl, 's', id).unwrap(),
    enabled~,
  )
}

///|
test "registry preserves batch and command order in palette items and bindings" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let sent : Array[String] = []
  let registry = @widgets.CommandRegistry::new(owner, action => {
    sent.push(action)
  })
  let close = @widgets.Command::new(1U, "Close", "dismiss")
  let open_key = @widgets.Shortcut::primary(@engine.mod_ctrl, 'o', 2U).unwrap()
  let open_file = @widgets.Command::new(2U, "Open", "read", shortcut=open_key)
  assert_true(registry.register(owner, [save_command(3U), close]))
  assert_true(registry.register(owner, [open_file]))
  assert_eq(registry.items(), [
    @widgets.CommandItem::new(
      3U,
      "Save",
      subtitle="Current document",
      shortcut_label="Ctrl+S",
    ),
    @widgets.CommandItem::new(1U, "Close"),
    @widgets.CommandItem::new(2U, "Open", shortcut_label="Ctrl+O"),
  ])
  let bindings = registry.bindings()
  assert_eq(bindings.map(b => b.0), [
    @engine.chord_char(@engine.mod_ctrl, 's'),
    open_key.chord,
  ])
  let (_, run_open) = bindings[1]
  run_open()
  assert_true(registry.run(1U))
  assert_false(registry.run(99U))
  assert_eq(sent, ["read", "dismiss"])
  owner.dispose()
}

///|
test "registry rejects an entire batch on duplicate ids or chords, even when disabled" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  let save = save_command(1U)
  let same_id = @widgets.Command::new(1U, "Close", "dismiss")
  let same_chord = save_command(2U)
  let fresh = @widgets.Command::new(3U, "Open", "read")
  for conflict in [same_id, same_chord] {
    assert_false(registry.register(owner, [save, conflict]))
    assert_true(registry.items().is_empty())
  }
  let sc = owner.child()
  let enabled = owner.signal(true)
  assert_true(
    registry.register(sc, [save_command(1U, enabled=() => enabled.get())]),
  )
  for active in [true, false] {
    enabled.set(active)
    for conflict in [same_id, same_chord] {
      assert_false(registry.register(owner, [fresh, conflict]))
      assert_false(registry.run(3U))
    }
    assert_eq(registry.run(1U), active)
  }
  sc.dispose()
  assert_true(registry.register(owner, [save]))
  owner.dispose()
}

///|
test "registry rejects a shortcut naming another command or missing a chord" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  let wrong = @widgets.Shortcut::primary(@engine.mod_ctrl, 's', 2U).unwrap()
  let empty : @widgets.Shortcut[UInt32] = { chord: 0U, command: 1U, label: "", }
  for shortcut in [wrong, empty] {
    let invalid = @widgets.Command::new(1U, "Save", "write", shortcut~)
    assert_false(registry.register(owner, [invalid]))
  }
  assert_true(registry.items().is_empty())
  owner.dispose()
}

///|
test "registry validates scope lifetime and graph even for empty batches" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  let dead = owner.child()
  dead.dispose()
  let foreign_scope = @signal.Scope::root(@signal.Graph::new())
  for sc in [dead, foreign_scope] {
    assert_false(registry.register(sc, []))
    assert_false(registry.register(sc, [save_command(1U)]))
  }
  assert_true(registry.register(owner, []))
  assert_eq(owner.child_count(), 0)
  foreign_scope.dispose()
  owner.dispose()
}

///|
test "registry drops only commands belonging to the disposed scope" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  let sc = owner.child()
  let close = @widgets.Command::new(2U, "Close", "dismiss")
  assert_true(registry.register(sc, [save_command(1U)]))
  assert_true(registry.register(owner, [close]))
  sc.dispose()
  assert_eq(registry.items(), [@widgets.CommandItem::new(2U, "Close")])
  assert_true(registry.bindings().is_empty())
  assert_false(registry.run(1U))
  assert_true(registry.run(2U))
  owner.dispose()
}

///|
test "registry owner releases registrations in an independent live root" {
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let scopes = graph.live_scopes()
  let subscriptions = graph.live_subscriptions()
  let children = sc.child_count()
  let owner = @signal.Scope::root(graph)
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  assert_true(registry.register(sc, [save_command(1U)]))
  owner.dispose()
  assert_true(registry.items().is_empty())
  assert_true(registry.bindings().is_empty())
  assert_false(registry.run(1U))
  assert_false(registry.register(sc, [save_command(2U)]))
  assert_false(registry.register(sc, []))
  assert_eq(sc.child_count(), children)
  assert_eq(graph.live_scopes(), scopes)
  assert_eq(graph.live_subscriptions(), subscriptions)
  sc.dispose()
}

///|
test "registry owner disposal wakes external item readers without retaining subscriptions" {
  let graph = @signal.Graph::new()
  let reader = @signal.Scope::root(graph)
  let owner = @signal.Scope::root(graph)
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  assert_true(registry.register(reader, [save_command(1U)]))
  let counts : Array[Int32] = []
  reader.effect(() => counts.push(registry.items().length()))
  owner.dispose()
  graph.flush() |> ignore
  assert_eq(counts, [1, 0])
  assert_eq(graph.live_subscriptions(), 0)
  reader.dispose()
}

///|
test "registry binding cannot run a replacement with the same id and chord" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let sc = owner.child()
  let sent : Array[String] = []
  let registry = @widgets.CommandRegistry::new(owner, action => {
    sent.push(action)
  })
  assert_true(registry.register(sc, [save_command(1U)]))
  let (_, stale) = registry.bindings()[0]
  sc.dispose()
  assert_true(registry.register(owner, [save_command(1U)]))
  let (_, current) = registry.bindings()[0]
  stale()
  assert_true(sent.is_empty())
  current()
  assert_eq(sent, ["write"])
  owner.dispose()
}

///|
test "registry projections track enabled and captured bindings recheck it" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let enabled = owner.signal(true)
  let sent : Array[String] = []
  let registry = @widgets.CommandRegistry::new(owner, action => {
    sent.push(action)
  })
  let save = save_command(1U, enabled=() => enabled.get())
  assert_true(registry.register(owner, [save]))
  let items : Array[Int32] = []
  let bindings : Array[Int32] = []
  owner.effect(() => items.push(registry.items().length()))
  owner.effect(() => bindings.push(registry.bindings().length()))
  let (_, run_save) = registry.bindings()[0]
  enabled.set(false)
  run_save()
  assert_false(registry.run(1U))
  assert_true(sent.is_empty())
  graph.flush() |> ignore
  enabled.set(true)
  graph.flush() |> ignore
  run_save()
  assert_true(registry.run(1U))
  assert_eq(sent, ["write", "write"])
  assert_eq(items, [1, 0, 1])
  assert_eq(bindings, [1, 0, 1])
  owner.dispose()
}

///|
test "registry register and run do not subscribe calling effects to groups, enabled or send" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let enabled = owner.signal(true)
  let document = owner.signal("a")
  let sent : Array[String] = []
  let registry = @widgets.CommandRegistry::new(owner, _ => {
    sent.push(document.get())
  })
  let save = save_command(1U, enabled=() => enabled.get())
  let registrations : Array[Bool] = []
  let runs : Array[Bool] = []
  owner.effect(() => registrations.push(registry.register(owner, [save])))
  owner.effect(() => runs.push(registry.run(1U)))
  assert_true(
    registry.register(owner, [@widgets.Command::new(2U, "Close", "dismiss")]),
  )
  graph.flush() |> ignore
  document.set("b")
  graph.flush() |> ignore
  enabled.set(false)
  graph.flush() |> ignore
  assert_eq(registrations, [true])
  assert_eq(runs, [true])
  assert_eq(sent, ["a"])
  owner.dispose()
}

///|
test "registry snapshots the caller's command array" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let registry = @widgets.CommandRegistry::new(owner, _ => ())
  let commands = [save_command(1U)]
  assert_true(registry.register(owner, commands))
  commands[0] = save_command(2U)
  commands.clear()
  assert_true(registry.run(1U))
  assert_false(registry.run(2U))
  owner.dispose()
}

///|
test "registry shortcuts reach the focused control's root until registration ends" {
  let f = fx()
  let button = f.ui.button(f.scope, f.root, 10UL, () => "Document", () => ())
  let sc = f.scope.child()
  let sent : Array[String] = []
  let registry = @widgets.CommandRegistry::new(f.scope, action => {
    sent.push(action)
  })
  assert_true(registry.register(sc, [save_command(1U)]))
  assert_true(f.driver.on_keys(f.root, () => registry.bindings()))
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(button))
  let key = @signal.KeyInput::chord(@engine.mod_ctrl, 's')
  assert_true(f.driver.push_key(key) is L3)
  f.frame()
  assert_eq(sent, ["write"])
  sc.dispose()
  f.frame()
  assert_true(f.is_focused(button))
  assert_true(f.driver.push_key(key) is Unhandled)
  f.frame()
  assert_eq(sent, ["write"])
}
