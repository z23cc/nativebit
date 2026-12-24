///|
test "shortcut edits apply to all projections and reset restores a shadowed default" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let child = f.scope.child()
  let key = @widgets.Shortcut::primary(@engine.mod_meta, 'k', 1U).unwrap()
  assert_true(
    r.register(child, [
      @widgets.Command::new(1U, "Open", 1, group="File", shortcut=key),
      @widgets.Command::new(2U, "Share", 2),
      @widgets.Command::new(3U, "Disabled", 3, enabled=() => false),
    ]),
  )
  assert_eq(r.shortcuts().map(k => (k.id, k.title, k.group)), [
    (1U, "Open", "File"),
    (2U, "Share", ""),
    (3U, "Disabled", ""),
  ])
  assert_eq(r.shortcut_owner(key.chord).unwrap().id, 1U)
  let labels = f.scope.memo(() => r.items().map(i => i.shortcut_label))
  assert_eq(labels.get(), ["⌘K", ""])
  let stale = r.bindings()[0].1
  assert_true(r.set_shortcut(2U, key.chord))
  stale()
  assert_true(sent.is_empty())
  assert_eq(labels.get(), ["", "⌘K"])
  assert_eq(r.menu_item(2U).shortcut_label, "⌘K")
  assert_eq(r.menu_item(1U).shortcut_label, "")
  assert_eq(r.shortcut_owner(key.chord).unwrap().id, 2U)
  assert_eq(r.bindings().length(), 1)
  (r.bindings()[0].1)()
  assert_eq(sent, [2])
  r.reset_shortcut(2U)
  assert_eq(labels.get(), ["⌘K", ""])
  assert_true(r.set_shortcut(1U, 0U))
  assert_true(r.bindings().is_empty())
  r.reset_shortcut(1U)
  assert_eq(r.export_shortcuts(), "")
  child.dispose()
  assert_true(r.shortcuts().is_empty())
  assert_true(labels.get().is_empty())
}

///|
test "shortcut import skips invalid, duplicate, unknown, huge and reserved rows" {
  let f = fx()
  f.driver.set_primary_mod(@engine.mod_ctrl)
  let r = @widgets.CommandRegistry::new(f.scope, _ => (), driver=f.driver)
  assert_true(
    r.register(f.scope, [
      save_command(1U),
      @widgets.Command::new(2U, "Open", "open"),
      @widgets.Command::new(3U, "New", "new"),
    ]),
  )
  for c in ['Q', 'w', 'h', 'o', 's'] {
    assert_false(r.set_shortcut(2U, @engine.chord_char(@engine.mod_ctrl, c)))
  }
  let a = @engine.chord_char(@engine.mod_ctrl, 'k')
  let b = @engine.chord_char(@engine.mod_ctrl, 's')
  assert_false(r.set_shortcut(2U, 0xFFFFFFFFU))
  assert_false(r.set_shortcut(2U, 0U, second=b))
  assert_false(r.set_shortcut(4U, a))
  let huge = "9".repeat(200000)
  let text = "1 0 0\n2 nan 0\n3 4294967295 0\n4 0 0\n1 \{a} 0\n\{huge}\n2 \{a} \{b}\n3 \{a} \{b}\n3 \{b} 0"
  assert_eq(r.import_shortcuts(text), 7)
  assert_eq(r.shortcuts().map(k => k.label), ["", "Ctrl+K  Ctrl+S", ""])
  let saved = r.export_shortcuts()
  r.reset_shortcut(1U)
  r.reset_shortcut(2U)
  assert_eq(r.import_shortcuts(saved), 0)
  assert_eq(r.export_shortcuts(), saved)
}

///|
test "a shared prefix falls back on mismatch and timeout, cancels on blur and IME" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let buffer = @signal.TextBuffer::new(f.scope)
  let input = f.ui.text_input(f.scope, f.root, 31UL, buffer)
  let other = f.ui.button(f.scope, f.root, 32UL, () => "Other", () => ())
  let first = @widgets.Shortcut::primary(@engine.mod_meta, 'k', 1U).unwrap()
  let second = @engine.chord_char(0U, 's')
  let alt = @engine.chord_char(@engine.mod_meta, 's')
  assert_true(
    r.register(f.scope, [
      @widgets.Command::new(1U, "Single", 1, shortcut=first),
      @widgets.Command::new(
        2U,
        "Double",
        2,
        shortcut={ ..first, command: 2U, },
        second~,
      ),
      @widgets.Command::new(3U, "Another", 3),
    ]),
  )
  assert_true(r.set_shortcut(3U, first.chord, second=alt))
  assert_eq(r.shortcuts(after=first.chord).map(k => k.second), [second, alt])
  assert_eq(r.bindings().length(), 1)
  assert_eq(r.menu_item(1U).shortcut_label, "⌘K")
  assert_eq(r.menu_item(3U).shortcut_label, "⌘K  ⌘S")
  assert_true(f.driver.on_keys(f.root, () => r.bindings()))
  f.at_ms(1UL)
  assert_true(f.driver.focus_id(input.id()))
  let prefix = () => {
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k'))
  }
  let wait = f.scope.memo(() => r.pending_shortcut())
  assert_eq(wait.get(), 0U)
  assert_true(prefix() is L3)
  assert_eq(wait.get(), first.chord)
  f.driver.push_host_key(Window, 0U, 0U, interps=[InsertText(-1, 0, "s")])
  assert_eq(wait.get(), 0U)
  assert_eq(sent, [2])
  assert_true(prefix() is L3)
  assert_true(
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 's')) is L3,
  )
  assert_eq(sent, [2, 3])
  assert_true(prefix() is L3)
  assert_true(f.driver.push_key(@signal.KeyInput::chord(0U, 'x')) is L3)
  assert_eq(wait.get(), 0U)
  assert_eq(buffer.text(), "x")
  assert_true(prefix() is L3)
  assert_true(f.press(@engine.vk_escape) is L3)
  assert_eq(wait.get(), 0U)
  assert_true(prefix() is L3)
  assert_true(f.driver.focus_id(other.id()))
  assert_eq(wait.get(), 0U)
  assert_true(f.driver.focus_id(input.id()))
  assert_true(prefix() is L3)
  f.driver.push_window_focus(false)
  assert_eq(wait.get(), 0U)
  f.driver.push_window_focus(true)
  assert_true(prefix() is L3)
  f.at_ms(100UL)
  assert_eq(wait.get(), first.chord)
  f.at_ms(1200UL)
  assert_eq(wait.get(), 0U)
  assert_true(prefix() is L3)
  assert_true(f.driver.push_ime_marked("か", session=f.driver.ime_session()))
  assert_eq(wait.get(), 0U)
  assert_true(prefix() is L1)
  assert_eq(buffer.marked(), "か")
  assert_eq(sent, [2, 3, 1, 1])
}

///|
test "shortcut sheet groups, filters and records a sequence by keyboard with AX labels" {
  let f = layered_fx()
  let r = @widgets.CommandRegistry::new(f.scope, _ => (), driver=f.driver)
  let live = f.scope.child()
  assert_true(
    r.register(live, [
      @widgets.Command::new(5U, "Export", 5, group="Share"),
      @widgets.Command::new(6U, "Open", 6, group="File"),
      @widgets.Command::new(7U, "Send", 7, group="Share"),
    ]),
  )
  let pm = f.driver.primary_mod()
  let prefix = @engine.chord_char(pm, 'k')
  assert_true(r.set_shortcut(7U, prefix, second=@engine.chord_char(pm, 'b')))
  let open = f.scope.signal(true)
  assert_true(r.shortcut_sheet(f.ui, f.scope, 20UL, open))
  for _ in 0..<3 {
    f.frame()
  }
  assert_eq(f.ax().filter(row => row.label == "Share").length(), 1)
  assert_true(
    f.ax().any(row => row.role == 34U && row.label == "Keyboard shortcuts"),
  )
  assert_true(f.ax().any(row => row.label == "Open, none"))
  assert_true(f.driver.push_key(@signal.KeyInput::chord(0U, 'x')) is L1)
  for _ in 0..<3 {
    f.frame()
  }
  assert_false(f.ax().any(row => row.label == "Open, none"))
  assert_true(f.ax().any(row => row.label == "Export, none"))
  for _ in 0..<5 {
    f.step_key(@engine.vk_tab)
    let id = f.focused()
    if f
      .ax()
      .any(row => {
        row.label == "Export, none" &&
        row.packed == ((id.gen.to_uint64() << 32) | id.idx.to_uint64())
      }) {
      break
    }
  }
  f.step_key(@engine.vk_return)
  assert_true(f.ax().any(row => row.label == "Export, recording"))
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'q')) |> ignore
  f.frame()
  assert_true(f.ax().any(row => row.label == "Reserved shortcut"))
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')) |> ignore
  f.frame()
  assert_eq(r.shortcuts()[0].label, "⌘K")
  assert_true(f.ax().any(row => row.label == "Export, ⌘K"))
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_return)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 's')) |> ignore
  f.frame()
  assert_eq(r.shortcuts()[0].label, "⌘K  ⌘S")
  live.dispose()
  for _ in 0..<3 {
    f.frame()
  }
  assert_true(f.ax().any(row => row.label == "No matches"))
  f.step_key(@engine.vk_escape)
  assert_false(open.get())
}

///|
test "focused binding wins and a pending sequence cannot invoke a replacement registration" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let key = @widgets.Shortcut::primary(@engine.mod_meta, 'k', 1U).unwrap()
  let command = @widgets.Command::new(
    1U,
    "Edit",
    1,
    shortcut=key,
    second=@engine.chord_char(0U, 'x'),
  )
  let part = f.scope.child()
  assert_true(r.register(part, [command]))
  let control = f.ui.button(f.scope, f.root, 10UL, () => "Local", () => ())
  let other = f.ui.button(f.scope, f.root, 11UL, () => "Other", () => ())
  assert_true(
    f.driver.on_keys(control, () => [(key.chord, () => sent.push(2))]),
  )
  assert_true(f.driver.on_keys(f.root, () => r.bindings()))
  f.frame()
  assert_true(f.driver.focus_id(control.id()))
  let prefix = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  assert_true(f.driver.push_key(prefix) is L3)
  assert_eq(r.pending_shortcut(), 0U)
  assert_eq(sent, [2])
  assert_true(f.driver.focus_id(other.id()))
  assert_true(f.driver.push_key(prefix) is L3)
  assert_eq(r.pending_shortcut(), key.chord)
  part.dispose()
  assert_true(r.register(f.scope, [command]))
  assert_true(f.driver.push_key(@signal.KeyInput::chord(0U, 'x')) is L3)
  assert_eq(sent, [2])
}

///|
test "pending shortcut readers detach when the registry leaves a longer-lived graph" {
  let graph = @signal.Graph::new()
  let reader = @signal.Scope::root(graph)
  let owner = @signal.Scope::root(graph)
  let registry = @widgets.CommandRegistry::new(owner, (_ : Int32) => ())
  reader.effect(() => registry.pending_shortcut() |> ignore)
  owner.dispose()
  graph.flush() |> ignore
  assert_eq(graph.live_subscriptions(), 0)
  reader.dispose()
}

///|
test "four strokes use the longest complete match and replay the rest" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let buffer = @signal.TextBuffer::new(f.scope)
  let input = f.ui.text_input(f.scope, f.root, 31UL, buffer)
  assert_true(
    r.register(
      f.scope,
      [1U, 2U, 3U, 4U].map(id => @widgets.Command::new(id, "Run", id)),
    ),
  )
  let a = @engine.chord_char(@engine.mod_meta, 'k')
  let b = @engine.chord_char(0U, 'a')
  let c = @engine.chord_char(0U, 'b')
  let d = @engine.chord_char(0U, 'c')
  assert_true(r.set_sequence(1U, [a]))
  assert_true(r.set_sequence(2U, [a, b]))
  assert_true(
    r.set_sequence(3U, [a, b, c, d], condition="editor and (plain or not rich)"),
  )
  assert_true(r.set_sequence(4U, [a, b, c, d], condition="not editor"))
  assert_false(r.set_sequence(4U, [a, b, c, d, b]))
  assert_false(r.set_sequence(4U, [a], condition="plain and"))
  assert_true(
    r.sequence_owner([a, b, c, d], condition="editor and rich and not plain")
    is None,
  )
  assert_eq(
    r.sequence_owner([a, b, c, d], condition="editor and plain").unwrap().id,
    3U,
  )
  let saved = r.export_shortcuts()
  assert_eq(r.import_shortcuts(saved), 0)
  assert_eq(r.menu_item(3U).shortcut_label, "⌘K  A  B  C")
  assert_true(r.key_context(f.root, () => ["editor"]))
  assert_true(r.key_context(input, () => ["plain"]))
  assert_true(f.driver.on_keys(f.root, () => r.bindings()))
  f.at_ms(1UL)
  assert_true(f.driver.focus_id(input.id()))
  let start = () => {
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')) |> ignore
  }
  let type_in = (c : Char) => {
    f.driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
  }
  start()
  type_in('a')
  type_in('b')
  type_in('c')
  assert_eq(sent, [3U])
  start()
  type_in('a')
  type_in('b')
  type_in('x')
  assert_eq(sent, [3U, 2U])
  assert_eq(buffer.text(), "bx")
  start()
  type_in('a')
  f.at_ms(20UL)
  f.at_ms(1202UL)
  assert_eq(sent, [3U, 2U, 2U])
}

///|
test "nearest context wins, disjoint predicates coexist and an impossible overlap is rejected conservatively" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let input = f.ui.button(f.scope, f.root, 23UL, () => "Target", () => ())
  let mode = f.scope.signal("insert")
  assert_true(r.key_context(f.root, () => ["editor"]))
  assert_true(r.key_context(input, () => [mode.get()]))
  assert_true(
    r.register(
      f.scope,
      [1U, 2U, 3U].map(id => @widgets.Command::new(id, "Run", id)),
    ),
  )
  let a = @engine.chord_char(@engine.mod_meta, 'k')
  let press = () => {
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k'))
  }
  assert_true(r.set_sequence(1U, [a], condition="editor"))
  assert_true(r.set_sequence(2U, [a], condition="insert"))
  assert_true(f.driver.on_keys(f.root, () => r.bindings()))
  f.at_ms(1UL)
  assert_true(f.driver.focus_id(input.id()))
  assert_true(press() is L3)
  mode.set("read")
  assert_true(press() is L3)
  assert_eq(sent, [2U, 1U])
  assert_eq(
    r.import_shortcuts(
      "1 \{a} 0 when editor and not insert\n2 \{a} 0 when insert\n3 \{a} 0 when editor",
    ),
    1,
  )
  assert_true(
    r.sequence_owner([a], condition="not insert and not editor") is None,
  )
  assert_true(
    r.sequence_owner(
      [a],
      condition="a and b and c and d and e and f and g and h and i and not insert and not editor",
    )
    is Some(_),
  )
  assert_eq(
    r.import_shortcuts(
      "1 \{a} 0 when (broken\n2 \{a} 0 when not\n3 \{a} 0 when editor bad",
    ),
    3,
  )
  assert_eq(r.import_shortcuts("1 \{a} 0 when edit\n2 \{a} 0 when not edit"), 0)
}

///|
test "no complete prefix returns ordinary keys and cannot re-enter the sequence" {
  let f = fx()
  let sent = []
  let r = @widgets.CommandRegistry::new(
    f.scope,
    id => sent.push(id),
    driver=f.driver,
  )
  let buffer = @signal.TextBuffer::new(f.scope)
  let node = f.ui.text_input(f.scope, f.root, 33UL, buffer)
  assert_true(r.register(f.scope, [@widgets.Command::new(1U, "Three", 1)]))
  let first = @engine.chord_char(@engine.mod_meta, 'k')
  assert_true(
    r.set_sequence(1U, [
      first,
      @engine.chord_char(0U, 'x'),
      @engine.chord_char(0U, 'y'),
    ]),
  )
  assert_true(f.driver.on_keys(f.root, () => r.bindings()))
  f.at_ms(1UL)
  assert_true(f.driver.focus_id(node.id()))
  for c in ['z', 'y'] {
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')) |> ignore
    f.driver.push_key(@signal.KeyInput::chord(0U, 'x')) |> ignore
    f.driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
  }
  assert_eq(sent, [1])
  assert_eq(buffer.text(), "xz")
  assert_eq(r.pending_shortcut(), 0U)
}
