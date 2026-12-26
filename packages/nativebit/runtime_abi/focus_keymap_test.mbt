///|
let palette_manifest : String =
  #|{"version":1,"contract_version":"taskdesk@0.1.0","templates":[],
  #| "keymaps":[{"id":"km_app","bindings":[
  #|   {"key":"Mod+K","action":"open_palette"}]},
  #|  {"id":"km_palette","bindings":[
  #|   {"key":"Escape","action":"close_palette"}]}]}

///|
test "a root keymap opens a trapped palette that hands focus back on close" {
  let (host, bundle) = fixture()
  let mut palette = 0
  let mut root_scope = 0
  bundle.on_mount = (h, scope, root) => {
    root_scope = scope
    let zone = h.nb_rt_create_box(scope, root, 10, 0, 0)
    let a = h.nb_rt_create_text(scope, zone, 11, 0, "A", 0)
    h.nb_rt_register_action(scope, a, "pick_a") |> ignore
    palette = h.nb_rt_create_box(scope, root, 20, 0, 0)
    for k in [21, 22] {
      let p = h.nb_rt_create_text(scope, palette, k, 0, "P", 0)
      h.nb_rt_register_action(scope, p, "pick_\{k}") |> ignore
    }
    h.nb_rt_set_visible(palette, 0) |> ignore
    // A trap stops keymap bubbling, so the palette carries its own Escape.
    let km = h.nb_rt_bind_keymap(scope, root, 0)
    let pk = h.nb_rt_bind_keymap(scope, palette, 1)
    if km > 0 && pk > 0 {
      0
    } else {
      -3
    }
  }
  bundle.on_dispatch = (h, name, _) => {
    match name {
      "open_palette" => {
        h.nb_rt_set_visible(palette, 1) |> ignore
        h.nb_rt_bind_focus_scope(root_scope, palette, 7)
      }
      "close_palette" => {
        h.nb_rt_set_visible(palette, 0) |> ignore
        h.nb_rt_bind_focus_scope(root_scope, palette, 0)
      }
      _ => 0
    }
  }
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let step = () => {
    host.dispatch_pending() |> ignore
    host.flush(shaper) |> ignore
  }
  step()
  let driver = host.driver()
  let scene = driver.scene()
  let a_id = scene.find_by_key(11UL)
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, 11UL))
  step()
  assert_eq(scene.focused_id(), a_id)
  // A miss reaches no script.
  let calls = host.bundle_calls()
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'j')),
    Unhandled,
  )
  step()
  assert_eq(bundle.dispatched.length(), 0)
  assert_eq(host.bundle_calls() - calls, 1) // the flush only
  // Mod+K: one dispatch, focus moves into the trapped palette.
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  step()
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
  step()
  let p1 = scene.find_by_key(21UL)
  let p2 = scene.find_by_key(22UL)
  assert_eq(scene.focused_id(), p1)
  // Tab stays inside the trap.
  for _ in 0..<3 {
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    step()
    let f = scene.focused_id()
    assert_true(f == p1 || f == p2)
  }
  // The root's Mod+K is outside the trap.
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')),
    Unhandled,
  )
  // Escape closes it; focus returns to where it was.
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
  step()
  step()
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette", "close_palette"])
  assert_eq(scene.focused_id(), a_id)
}

///|
test "horizontal focus scope roves only while the group is bound" {
  let (host, bundle) = fixture()
  let mut toolbar = 0
  bundle.on_mount = (h, scope, root) => {
    let outside = h.nb_rt_create_text(scope, root, 10, 0, "Outside", 0)
    h.nb_rt_register_action(scope, outside, "outside") |> ignore
    toolbar = h.nb_rt_create_box(scope, root, 20, 0, 0)
    for key in [21, 22] {
      let button = h.nb_rt_create_text(scope, toolbar, key, 0, "Tool", 0)
      h.nb_rt_register_action(scope, button, "tool") |> ignore
    }
    h.nb_rt_bind_focus_scope(scope, toolbar, 8)
  }
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let right = @signal.KeyInput::key(@engine.vk_right)
  let left = @signal.KeyInput::key(@engine.vk_left)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), scene.find_by_key(10UL))
  assert_eq(driver.push_key(right), Unhandled)
  assert_eq(scene.focused_id(), scene.find_by_key(10UL))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
  assert_eq(driver.push_key(right), L2_5)
  assert_eq(scene.focused_id(), scene.find_by_key(22UL))
  assert_eq(driver.push_key(left), L2_5)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
  assert_eq(
    host.nb_rt_bind_focus_scope(host.root_scope(), toolbar, 0),
    @runtime_abi.OK,
  )
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  assert_eq(driver.push_key(right), Unhandled)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
}

///|
test "a child-owned keymap dispatches once per hit and revokes a queued hit on dispose" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let first_generation = host.generation()
  assert_eq(host.dispose(host.root_scope()), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_true(host.generation() > first_generation)
  let scope = host.nb_rt_scope_child(host.root_scope())
  assert_true(scope > 0)
  assert_true(host.nb_rt_bind_keymap(scope, host.root_node(), 0) > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  let driver = host.driver()
  let hit = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  assert_eq(driver.push_key(hit), L3)
  let generation = host.generation()
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched, [("open_palette", "", generation)])

  let stale = host.stale_drops()
  assert_eq(driver.push_key(hit), L3)
  assert_eq(host.nb_rt_scope_dispose(scope), @runtime_abi.OK)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), stale + 1)
  // The accepted frame still has the chord, but its script route is gone.
  assert_eq(driver.push_key(hit), L3)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), stale + 2)
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  assert_eq(driver.push_key(hit), Unhandled)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), stale + 2)
  assert_eq(bundle.dispatched, [("open_palette", "", generation)])
}

///|
test "Mod resolves to Ctrl when binding and composition consumes the same chord" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  let driver = host.driver()
  driver.set_primary_mod(@engine.mod_ctrl)
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let scope = host.root_scope()
  let root = host.root_node()
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(form > 0)
  assert_true(host.nb_rt_bind_field(scope, root, form, "/title", 1) > 0)
  assert_true(host.nb_rt_bind_keymap(scope, root, 0) > 0)
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(Accepted)),
  )
  let scene = driver.scene()
  let field = scene.children_ids(scene.root_id())[0]
  let bounds = scene.abs_rect(field).unwrap()
  click_at(driver, bounds.x + 1.0, bounds.y + 1.0)
  assert_eq(scene.focused_id(), field)

  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')),
    Unhandled,
  )
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched, [])
  let hit = @signal.KeyInput::chord(@engine.mod_ctrl, 'k')
  assert_eq(driver.push_key(hit), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched, [("open_palette", "", host.generation())])
  assert_true(driver.push_ime_marked("ni", session=driver.ime_session()))
  assert_eq(driver.push_key(hit), L1)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched, [("open_palette", "", host.generation())])
  assert_eq(host.take_platform_actions(), [])
}

///|
test "focus and keymap bindings check handles, node kinds and submit reentrancy" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let scope = host.root_scope()
  let root = host.root_node()
  let left = host.nb_rt_scope_child(scope)
  let right = host.nb_rt_scope_child(scope)
  let other = host.nb_rt_create_box(right, root, 1, 0, 0)
  let dead = host.nb_rt_scope_child(scope)
  let dead_node = host.nb_rt_create_box(dead, root, 2, 0, 0)
  let text = host.nb_rt_create_text(scope, root, 3, 0, "Text", 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  let field = host.nb_rt_bind_field(scope, root, form, "/title", 1)
  let button = host.nb_rt_create_box(scope, root, 4, 0, 0)
  for handle in [left, right, other, dead, dead_node, text, form, field, button] {
    assert_true(handle > 0)
  }
  assert_eq(host.nb_rt_scope_dispose(dead), @runtime_abi.OK)
  for (owner, node) in [(dead, root), (scope, dead_node), (left, other)] {
    assert_eq(
      host.nb_rt_bind_keymap(owner, node, 0),
      @runtime_abi.ERR_STALE_HANDLE,
    )
    assert_eq(
      host.nb_rt_bind_focus_scope(owner, node, 0),
      @runtime_abi.ERR_STALE_HANDLE,
    )
  }
  for node in [text, field] {
    assert_eq(
      host.nb_rt_bind_keymap(scope, node, 0),
      @runtime_abi.ERR_INVALID_ARG,
    )
    assert_eq(
      host.nb_rt_bind_focus_scope(scope, node, 0),
      @runtime_abi.ERR_INVALID_ARG,
    )
  }
  for table in [-1, 2] {
    assert_eq(
      host.nb_rt_bind_keymap(scope, root, table),
      @runtime_abi.ERR_INVALID_ARG,
    )
  }
  for flags in [-1, 16] {
    assert_eq(
      host.nb_rt_bind_focus_scope(scope, root, flags),
      @runtime_abi.ERR_INVALID_ARG,
    )
  }
  assert_true(host.nb_rt_register_action(scope, button, "click") > 0)
  assert_eq(
    host.nb_rt_bind_keymap(scope, button, 0),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_true(host.nb_rt_bind_keymap(scope, root, 0) > 0)
  assert_eq(
    host.nb_rt_bind_keymap(scope, root, 1),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_eq(
    host.nb_rt_register_action(scope, root, "click"),
    @runtime_abi.ERR_INVALID_ARG,
  )

  let shaper = @engine.DeterministicMetricsShaper::new()
  let writes = []
  assert_true(
    host.flush(shaper, submit=_ => {
      writes.push(host.nb_rt_bind_keymap(right, other, 0))
      writes.push(host.nb_rt_bind_focus_scope(right, other, 0))
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_eq(writes, [@runtime_abi.ERR_REENTRANCY, @runtime_abi.ERR_REENTRANCY])
  assert_true(host.nb_rt_bind_keymap(right, other, 0) > 0)
  assert_eq(host.nb_rt_bind_focus_scope(right, other, 0), @runtime_abi.OK)
}

///|
fn keymap_manifest(keymaps : Json) -> String {
  let manifest : Json = {
    "version": 1,
    "contract_version": contract_v,
    "templates": [],
    "keymaps": keymaps,
  }
  manifest.stringify()
}

///|
test "load rejects malformed keymap tables and accepts a manifest without keymaps" {
  let valid : Json = { "key": "F1", "action": "go" }
  let table : Json = { "id": "km", "bindings": [valid] }
  let malformed : Array[(String, Json)] = [
    ("keymaps object", {}),
    ("table scalar", [1]),
    ("missing bindings", [{ "id": "km" }]),
    (
      "unknown table property",
      [{ "id": "km", "bindings": [valid], "extra": 0 }],
    ),
    ("invalid id", [{ "id": "bad id", "bindings": [valid] }]),
    ("empty bindings", [{ "id": "km", "bindings": [] }]),
    ("binding scalar", [{ "id": "km", "bindings": [1] }]),
    ("missing action", [{ "id": "km", "bindings": [{ "key": "F1" }] }]),
    (
      "unknown binding property",
      [
        {
          "id": "km",
          "bindings": [{ "key": "F1", "action": "go", "extra": 0 }],
        },
      ],
    ),
    (
      "invalid action",
      [{ "id": "km", "bindings": [{ "key": "F1", "action": "bad action" }] }],
    ),
    (
      "non-string action",
      [{ "id": "km", "bindings": [{ "key": "F1", "action": 1 }] }],
    ),
    (
      "non-string key",
      [{ "id": "km", "bindings": [{ "key": 1, "action": "go" }] }],
    ),
    (
      "duplicate chord",
      [
        {
          "id": "km",
          "bindings": [
            { "key": "Mod+s", "action": "go" },
            { "key": "Mod+S", "action": "go" },
          ],
        },
      ],
    ),
    ("duplicate id", [table, table]),
  ]
  for
    chord in [
      "Tab", "Mod+Tab", "Mod+Ctrl+K", "Mod+Meta+K", "Ctrl+Ctrl+K", "Mod+Mod+K", "Bogus+K",
      "Mod+", "F13",
    ] {
    malformed.push(
      (chord, [{ "id": "km", "bindings": [{ "key": chord, "action": "go" }] }]),
    )
  }
  for (label, keymaps) in malformed {
    let (host, bundle) = fixture()
    assert_eq(
      host.load(bundle, keymap_manifest(keymaps)),
      @runtime_abi.ERR_INVALID_ARG,
      msg=label,
    )
  }
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_eq(
    host.nb_rt_bind_keymap(host.root_scope(), host.root_node(), 0),
    @runtime_abi.ERR_INVALID_ARG,
  )
}

///|
test "manifest permits exactly 256 keymap tables and 64 bindings per table" {
  for
    (count, expected) in [
      (256, @runtime_abi.OK),
      (257, @runtime_abi.ERR_INVALID_ARG),
    ] {
    let tables : Array[Json] = Array::makei(count, i => {
      "id": "km_\{i}",
      "bindings": [{ "key": "F1", "action": "go" }],
    })
    let (host, bundle) = fixture()
    assert_eq(host.load(bundle, keymap_manifest(Json::array(tables))), expected)
  }
  for
    (count, expected) in [
      (64, @runtime_abi.OK),
      (65, @runtime_abi.ERR_INVALID_ARG),
    ] {
    let bindings : Array[Json] = Array::makei(count, i => {
      let letter = Int32::unsafe_to_char(65 + i % 26)
      let modifier = ["Mod+", "Shift+", "Mod+Alt+"][i / 26]
      { "key": "\{modifier}\{letter}", "action": "go" }
    })
    let keymaps : Json = [{ "id": "km", "bindings": Json::array(bindings) }]
    let (host, bundle) = fixture()
    assert_eq(host.load(bundle, keymap_manifest(keymaps)), expected)
  }
}

///|
test "autofocus switches zones and turning off restore respects focus outside the zone" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let scope = host.root_scope()
  let root = host.root_node()
  let left = host.nb_rt_create_box(scope, root, 10, 0, 0)
  let right = host.nb_rt_create_box(scope, root, 20, 0, 0)
  let hidden = host.nb_rt_create_text(scope, left, 11, 0, "Hidden", 0)
  let a = host.nb_rt_create_text(scope, left, 12, 0, "A", 0)
  let b = host.nb_rt_create_text(scope, right, 21, 0, "B", 0)
  for node in [hidden, a, b] {
    assert_true(host.nb_rt_register_action(scope, node, "pick") > 0)
  }
  assert_eq(host.nb_rt_set_visible(hidden, 0), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = host.driver().scene()
  let focus = (node, flags) => {
    assert_eq(host.nb_rt_bind_focus_scope(scope, node, flags), @runtime_abi.OK)
    host.flush(shaper) |> ignore
  }
  focus(left, 4)
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))
  focus(left, 0)
  focus(right, 6)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
  focus(right, 0)
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))

  host.driver().encode_ax_packet_v7(1U) |> ignore
  assert_true(host.driver().push_ax_action(2, 21UL))
  focus(left, 6)
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))
  let outside = host.nb_rt_create_text(scope, root, 30, 0, "Outside", 0)
  assert_true(host.nb_rt_register_action(scope, outside, "pick") > 0)
  host.flush(shaper) |> ignore
  host.driver().encode_ax_packet_v7(1U) |> ignore
  assert_true(host.driver().push_ax_action(2, 30UL))
  assert_eq(scene.focused_id(), scene.find_by_key(30UL))
  focus(left, 0)
  assert_eq(scene.focused_id(), scene.find_by_key(30UL))
}
