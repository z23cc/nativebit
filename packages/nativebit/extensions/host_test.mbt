///|
fn save_key(id : UInt32) -> @widgets.Shortcut[UInt32] {
  // Ctrl is 2U in the input wire format.
  @widgets.Shortcut::primary(2U, 's', id).unwrap()
}

///|
fn panel(id : String, title : String) -> @dock.Panel {
  @dock.Panel::new(id, title, (_, _) => ())
}

///|
test "conflicts leave the installed extension intact and publish no partial contributions" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let sent : Array[String] = []
  let host = @extensions.ExtensionHost::new(owner, action => sent.push(action))
  let save = @widgets.Command::new(1U, "Save", "save", shortcut=save_key(1U))
  let open = @widgets.Command::new(2U, "Open", "open")
  let duplicate = @widgets.Command::new(1U, "Replace", "replace")
  let clash = @widgets.Command::new(3U, "Sync", "sync", shortcut=save_key(3U))
  let files = panel("files", "Files")
  let logs = panel("logs", "Logs")
  assert_true(host.install("editor", commands=[save], panels=[files]))
  let baseline = owner.graph().live_scopes()
  let mut activations = 0
  let conflicts = [
    ("editor", [open], [logs]),
    ("tools", [open, duplicate], [logs]),
    ("tools", [open], [logs, panel("files", "Other")]),
    ("tools", [open, clash], [logs]),
  ]
  for conflict in conflicts {
    let (id, commands, panels) = conflict
    assert_false(
      host.install(id, commands~, panels~, activate=_ => {
        activations = activations + 1
      }),
    )
    assert_eq(activations, 0)
    assert_eq(owner.graph().live_scopes(), baseline)
    assert_eq(host.ids(), ["editor"])
    assert_eq(host.panel_ids(), ["files"])
    assert_eq(host.panel_title("files"), "Files")
    assert_eq(host.items().map(item => item.id), [1U])
    assert_eq(host.bindings().length(), 1)
    assert_false(host.run(2U))
    assert_false(host.run(3U))
  }
  assert_true(host.run(1U))
  assert_eq(sent, ["save"])
  assert_true(host.install("tools", commands=[open], panels=[logs]))
  assert_true(host.uninstall("editor"))
  assert_eq(host.ids(), ["tools"])
  assert_eq(host.panel_ids(), ["logs"])
  assert_true(host.run(2U))
  assert_eq(sent, ["save", "open"])
  owner.dispose()
}

///|
test "duplicates within one install cannot reserve command ids, chords or panels" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let host = @extensions.ExtensionHost::new(owner, (_ : String) => ())
  let save = @widgets.Command::new(1U, "Save", "save", shortcut=save_key(1U))
  let same_id = @widgets.Command::new(1U, "Open", "open")
  let same_key = @widgets.Command::new(
    2U,
    "Sync",
    "sync",
    shortcut=save_key(2U),
  )
  let files = panel("files", "Files")
  assert_false(host.install("editor", commands=[save, same_id]))
  assert_false(host.install("editor", commands=[save, same_key]))
  assert_false(host.install("editor", commands=[save], panels=[files, files]))
  assert_eq(host.ids(), [])
  assert_eq(host.items().length(), 0)
  assert_eq(host.bindings().length(), 0)
  assert_eq(host.panel_ids(), [])
  assert_true(host.install("editor", commands=[save], panels=[files]))
  owner.dispose()
}

///|
test "run and a captured binding both check enabled at invocation" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let sent : Array[String] = []
  let host = @extensions.ExtensionHost::new(owner, action => sent.push(action))
  let mut enabled = true
  let key = save_key(1U)
  let save = @widgets.Command::new(1U, "Save", "save", shortcut=key, enabled=() =>
    enabled)
  assert_true(host.install("editor", commands=[save]))
  assert_eq(host.items()[0].title, "Save")
  assert_eq(host.items()[0].shortcut_label, key.label)
  let (chord, invoke) = host.bindings()[0]
  assert_eq(chord, key.chord)
  enabled = false
  assert_false(host.run(1U))
  invoke()
  assert_eq(sent, [])
  enabled = true
  assert_true(host.run(1U))
  invoke()
  assert_eq(sent, ["save", "save"])
  owner.dispose()
}

///|
test "uninstall and owner disposal release activation scopes and retire old bindings" {
  let owner = @signal.Scope::root(@signal.Graph::new())
  let sent : Array[String] = []
  let host = @extensions.ExtensionHost::new(owner, action => sent.push(action))
  let cleaned : Array[String] = []
  let load = (version : String) => {
    let save = @widgets.Command::new(1U, "Save", version, shortcut=save_key(1U))
    host.install("editor", commands=[save], panels=[panel("files", version)], activate=scope => {
      scope.on_cleanup(() => cleaned.push(version))
    })
  }
  assert_true(load("first"))
  let (_, old) = host.bindings()[0]
  old()
  assert_eq(sent, ["first"])
  assert_eq(cleaned, [])
  assert_true(host.uninstall("editor"))
  assert_false(host.uninstall("editor"))
  assert_eq(cleaned, ["first"])
  assert_eq(host.ids(), [])
  assert_eq(host.items().length(), 0)
  assert_eq(host.bindings().length(), 0)
  assert_eq(host.panel_ids(), [])
  assert_false(host.run(1U))
  old()
  assert_eq(sent, ["first"])
  assert_true(load("second"))
  assert_eq(host.panel_title("files"), "second")
  let (_, current) = host.bindings()[0]
  old()
  assert_eq(sent, ["first"])
  current()
  assert_eq(sent, ["first", "second"])
  owner.dispose()
  assert_eq(cleaned, ["first", "second"])
  assert_eq(owner.graph().live_scopes(), 0)
  assert_false(host.run(1U))
  current()
  assert_eq(sent, ["first", "second"])
  assert_false(load("late"))
  assert_eq(cleaned, ["first", "second"])
}

///|
test "an effect installing a conflicting panel cannot invalidate itself or starve input" {
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(graph)
  driver.mount_layered_root(1UL) |> ignore
  let sc = driver.root_scope()
  let host = @extensions.ExtensionHost::new(sc, (_ : String) => ())
  assert_true(
    host.install(
      "editor",
      commands=[@widgets.Command::new(1U, "Edit", "edit")],
      panels=[panel("tools", "Tools")],
    ),
  )
  let mut attempts = 0
  let mut received = 0
  sc.effect(() => {
    if !host.ids().contains("inspect") && host.items().any(c => c.id == 1U) {
      attempts += 1
      host.install(
        "inspect",
        commands=[@widgets.Command::new(2U, "Inspect", "inspect")],
        panels=[panel("tools", "Inspector")],
      )
      |> ignore
    }
  })
  assert_true(driver.push_app_input(sc, () => received += 1))
  driver.invoke_app(() => ())
  assert_eq(attempts, 1)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(received, 1)
  assert_eq(host.ids(), ["editor"])
  sc.dispose()
}
