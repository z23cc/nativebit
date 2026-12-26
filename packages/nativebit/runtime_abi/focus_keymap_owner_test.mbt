///|
fn settle(host : @runtime_abi.RuntimeHost) -> Unit {
  host.dispatch_pending() |> ignore
  host.flush(@engine.DeterministicMetricsShaper::new()) |> ignore
}

///|
test "a hidden focus scope leaves key routing even with focus left inside" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let scene = driver.scene()
  let outer = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
  let inner = host.nb_rt_create_box(s, outer, 11, 0, 0)
  let item = host.nb_rt_create_text(s, inner, 12, 0, "item", 0)
  assert_true(host.nb_rt_register_action(s, item, "pick") > 0)
  assert_true(host.nb_rt_bind_keymap(s, inner, 1) > 0)
  let show = (visible, flags) => {
    assert_eq(host.nb_rt_set_visible(outer, visible), @runtime_abi.OK)
    assert_eq(host.nb_rt_bind_focus_scope(s, inner, flags), @runtime_abi.OK)
    settle(host)
  }
  // Opened with nothing focused, there is no focus to hand back on close.
  show(0, 0)
  show(1, 7)
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))
  show(0, 0)
  settle(host)
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))
  assert_eq(
    driver.push_key(@signal.KeyInput::key(@engine.vk_escape)),
    Unhandled,
  )
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched, [])
}

///|
test "a focus scope that was never shown traps nothing and answers no key" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let shown = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
  let button = host.nb_rt_create_text(s, shown, 11, 0, "go", 0)
  assert_true(host.nb_rt_register_action(s, button, "go") > 0)
  let hidden = host.nb_rt_create_box(s, host.root_node(), 20, 0, 0)
  assert_eq(host.nb_rt_set_visible(hidden, 0), @runtime_abi.OK)
  assert_eq(host.nb_rt_bind_focus_scope(s, hidden, 1), @runtime_abi.OK)
  assert_true(host.nb_rt_bind_keymap(s, hidden, 1) > 0)
  assert_true(host.nb_rt_bind_keymap(s, host.root_node(), 0) > 0)
  settle(host)
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, 11UL))
  settle(host)
  assert_eq(
    driver.push_key(@signal.KeyInput::key(@engine.vk_escape)),
    Unhandled,
  )
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  settle(host)
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
}

///|
test "hiding a keymap drops a hit queued against the last accepted frame" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let box = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
  let item = host.nb_rt_create_text(s, box, 11, 0, "item", 0)
  assert_true(host.nb_rt_register_action(s, item, "pick") > 0)
  assert_true(host.nb_rt_bind_keymap(s, box, 1) > 0)
  settle(host)
  host.driver().encode_ax_packet_v7(1U) |> ignore
  assert_true(host.driver().push_ax_action(2, 11UL))
  settle(host)
  let stale = host.stale_drops()
  let escape = @signal.KeyInput::key(@engine.vk_escape)
  assert_eq(host.driver().push_key(escape), L3)
  assert_eq(host.nb_rt_set_visible(box, 0), @runtime_abi.OK)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), stale + 1)
  settle(host)
  assert_eq(host.driver().push_key(escape), Unhandled)
  // Shown again, it answers again.
  assert_eq(host.nb_rt_set_visible(box, 1), @runtime_abi.OK)
  settle(host)
  assert_eq(host.driver().push_key(escape), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched.map(d => d.0), ["close_palette"])
}

///|
test "binding from short-lived scopes creates no effects and no handles" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let root = host.root_node()
  let graph = host.driver().graph()
  settle(host)
  let handles = host.live_handles()
  let runs = graph.total_effect_runs()
  for _ in 0..<1000 {
    let child = host.nb_rt_scope_child(s)
    assert_true(host.nb_rt_bind_keymap(child, root, 0) > 0)
    assert_eq(host.nb_rt_scope_dispose(child), @runtime_abi.OK)
  }
  let owner = host.nb_rt_scope_child(s)
  for i in 0..<1000 {
    assert_eq(host.nb_rt_bind_focus_scope(owner, root, i % 2), @runtime_abi.OK)
  }
  assert_eq(host.nb_rt_scope_dispose(owner), @runtime_abi.OK)
  settle(host)
  assert_eq(host.live_handles(), handles)
  // One run per bind would be the effect each bind used to leave behind.
  assert_true(graph.total_effect_runs() - runs < 10)
}

///|
test "the latest focus scope owner keeps its flags past an earlier owner" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let a = host.nb_rt_scope_child(s)
  let c = host.nb_rt_scope_child(s)
  let box = host.nb_rt_create_box(s, host.root_node(), 11, 0, 0)
  let item = host.nb_rt_create_text(s, box, 12, 0, "item", 0)
  assert_true(host.nb_rt_register_action(s, item, "pick") > 0)
  assert_true(host.nb_rt_bind_keymap(s, host.root_node(), 0) > 0)
  assert_eq(host.nb_rt_bind_focus_scope(a, box, 1), @runtime_abi.OK)
  assert_eq(host.nb_rt_bind_focus_scope(c, box, 5), @runtime_abi.OK)
  settle(host)
  let hit = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  assert_eq(driver.push_key(hit), Unhandled)
  assert_eq(host.nb_rt_scope_dispose(a), @runtime_abi.OK)
  settle(host)
  assert_eq(driver.push_key(hit), Unhandled)
  // Its own owner's disposal clears the trap.
  assert_eq(host.nb_rt_scope_dispose(c), @runtime_abi.OK)
  settle(host)
  assert_eq(driver.push_key(hit), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
}

///|
test "a disposed click action frees its node for a keymap" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let root = host.root_node()
  let child = host.nb_rt_scope_child(s)
  assert_true(host.nb_rt_register_action(child, root, "click") > 0)
  assert_eq(host.nb_rt_bind_keymap(s, root, 0), @runtime_abi.ERR_INVALID_ARG)
  assert_eq(host.nb_rt_scope_dispose(child), @runtime_abi.OK)
  assert_true(host.nb_rt_bind_keymap(s, root, 0) > 0)
  settle(host)
  let driver = host.driver()
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
}

///|
test "another keymap's command goes to the platform, not to script" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let button = host.nb_rt_create_text(s, host.root_node(), 42, 0, "button", 0)
  assert_true(host.nb_rt_register_action(s, button, "unrelated") > 0)
  let scene = driver.scene()
  let root = driver.root().unwrap().id()
  // A native keymap whose command id happens to equal a script action id.
  assert_true(scene.set_action(root, 7, 81))
  assert_true(
    scene.set_keymap(root, [@engine.chord_char(@engine.mod_meta, 'k')], [1U]),
  )
  settle(host)
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched, [])
  assert_true(host.take_platform_actions() is [Command(1U, 7, 81)])
}

///|
test "a keymap table rejects chords that one platform reads alike or cannot type" {
  for
    chords in [
      ["Mod+K", "Ctrl+K"],
      ["Mod+K", "Meta+K"],
      ["Mod+Shift+K", "Shift+Meta+K"],
      ["Shift+1"],
      ["Shift+/"],
      ["Mod+Shift+/"],
      ["Alt+K"],
      ["Mod+Alt+/"],
    ] {
    let bindings = Json::array(
      chords.mapi((i, key) => { "key": key, "action": "go\{i}" }),
    )
    let (host, bundle) = fixture()
    assert_eq(
      host.load(bundle, keymap_manifest([{ "id": "km", "bindings": bindings }])),
      @runtime_abi.ERR_INVALID_ARG,
    )
  }
  let bindings : Json = [
    { "key": "Ctrl+K", "action": "a" },
    { "key": "Meta+K", "action": "b" },
    { "key": "Shift+K", "action": "c" },
    { "key": "Mod+Shift+1", "action": "d" },
    { "key": "Mod+Alt+K", "action": "e" },
    { "key": "Ctrl+/", "action": "f" },
  ]
  let (host, bundle) = fixture()
  assert_eq(
    host.load(bundle, keymap_manifest([{ "id": "km", "bindings": bindings }])),
    @runtime_abi.OK,
  )
}

///|
test "contract meta lists the loaded keymap ids in table order" {
  let (host, bundle) = fixture()
  assert_false(host.contract_meta_json().contains("keymaps"))
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  let meta = @json.parse(host.contract_meta_json())
  assert_true(
    meta is Object(m) &&
    m.get("keymaps") is Some(ids) &&
    ids == ["km_app", "km_palette"],
  )
  assert_eq(
    @runtime_abi.validate_contract_meta(
      host.contract_meta_json(),
      contract_version="taskdesk@0.1.0",
    ),
    @runtime_abi.OK,
  )
  for
    bad in [
      "{\"abi_version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"keymaps\":\"km\"}",
      "{\"abi_version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"keymaps\":[1]}",
      "{\"abi_version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"keymaps\":[\"a b\"]}",
    ] {
    assert_eq(
      @runtime_abi.validate_contract_meta(
        bad,
        contract_version="taskdesk@0.1.0",
      ),
      @runtime_abi.ERR_INVALID_ARG,
    )
  }
}

///|
test "showing a scope with constant flags focuses inside and hiding it hands focus back" {
  let (host, bundle) = fixture()
  let mut palette = 0
  bundle.on_mount = (h, scope, root) => {
    let a = h.nb_rt_create_text(scope, root, 11, 0, "A", 0)
    h.nb_rt_register_action(scope, a, "pick_a") |> ignore
    palette = h.nb_rt_create_box(scope, root, 20, 0, 0)
    let p = h.nb_rt_create_text(scope, palette, 21, 0, "P", 0)
    h.nb_rt_register_action(scope, p, "pick_p") |> ignore
    // As `<Show when={open}><FocusScope trap autoFocus restoreFocus>`: the
    // flags never change, only the visibility does.
    if h.nb_rt_set_visible(palette, 0) == 0 &&
      h.nb_rt_bind_focus_scope(scope, palette, 7) == 0 &&
      h.nb_rt_bind_keymap(scope, root, 0) > 0 &&
      h.nb_rt_bind_keymap(scope, palette, 1) > 0 {
      0
    } else {
      -3
    }
  }
  bundle.on_dispatch = (h, name, _) => {
    match name {
      "open_palette" => h.nb_rt_set_visible(palette, 1)
      "close_palette" => h.nb_rt_set_visible(palette, 0)
      _ => 0
    }
  }
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  settle(host)
  let driver = host.driver()
  let scene = driver.scene()
  let a_id = scene.find_by_key(11UL)
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, 11UL))
  settle(host)
  assert_eq(scene.focused_id(), a_id)
  // The hidden trap neither holds focus nor stops the root's Mod+K.
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  settle(host)
  settle(host)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')),
    Unhandled,
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
  settle(host)
  settle(host)
  assert_eq(scene.focused_id(), a_id)
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette", "close_palette"])
}

///|
test "hiding nested trapped scopes hands focus back past both, in any bind order" {
  for outer_first in [true, false] {
    let (host, bundle) = fixture()
    assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
    assert_eq(host.mount(), @runtime_abi.OK)
    let s = host.root_scope()
    let driver = host.driver()
    let scene = driver.scene()
    let button = (box, key) => {
      let t = host.nb_rt_create_text(s, box, key, 0, "go", 0)
      assert_true(host.nb_rt_register_action(s, t, "go") > 0)
    }
    button(host.root_node(), 1)
    let outer = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
    button(outer, 11)
    let inner = host.nb_rt_create_box(s, outer, 20, 0, 0)
    button(inner, 21)
    let show = (box, visible) => {
      assert_eq(host.nb_rt_set_visible(box, visible), @runtime_abi.OK)
      settle(host)
      settle(host)
    }
    assert_eq(host.nb_rt_set_visible(outer, 0), @runtime_abi.OK)
    assert_eq(host.nb_rt_set_visible(inner, 0), @runtime_abi.OK)
    // Which binding the host met first must not decide where focus goes.
    if outer_first {
      assert_true(host.nb_rt_bind_keymap(s, outer, 0) > 0)
    }
    assert_eq(host.nb_rt_bind_focus_scope(s, inner, 7), @runtime_abi.OK)
    assert_eq(host.nb_rt_bind_focus_scope(s, outer, 7), @runtime_abi.OK)
    settle(host)
    driver.encode_ax_packet_v7(1U) |> ignore
    assert_true(driver.push_ax_action(2, 1UL))
    settle(host)
    let start = scene.focused_id()
    assert_eq(start, scene.find_by_key(1UL))
    show(outer, 1)
    assert_eq(scene.focused_id(), scene.find_by_key(11UL))
    show(inner, 1)
    assert_eq(scene.focused_id(), scene.find_by_key(21UL))
    show(outer, 0)
    assert_eq(scene.focused_id(), start)
    assert_false(driver.is_hidden(scene.focused_id()))
  }
}

///|
test "closing only the inner of two restore scopes hands focus back inside the outer" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let scene = driver.scene()
  let outer = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
  let a = host.nb_rt_create_text(s, outer, 11, 0, "a", 0)
  assert_true(host.nb_rt_register_action(s, a, "a") > 0)
  let inner = host.nb_rt_create_box(s, outer, 20, 0, 0)
  let b = host.nb_rt_create_text(s, inner, 21, 0, "b", 0)
  assert_true(host.nb_rt_register_action(s, b, "b") > 0)
  assert_eq(host.nb_rt_set_visible(inner, 0), @runtime_abi.OK)
  assert_eq(host.nb_rt_bind_focus_scope(s, outer, 7), @runtime_abi.OK)
  assert_eq(host.nb_rt_bind_focus_scope(s, inner, 7), @runtime_abi.OK)
  settle(host)
  settle(host)
  assert_eq(scene.focused_id(), scene.find_by_key(11UL))
  assert_eq(host.nb_rt_set_visible(inner, 1), @runtime_abi.OK)
  settle(host)
  settle(host)
  assert_eq(scene.focused_id(), scene.find_by_key(21UL))
  assert_eq(host.nb_rt_set_visible(inner, 0), @runtime_abi.OK)
  settle(host)
  settle(host)
  assert_eq(scene.focused_id(), scene.find_by_key(11UL))
}

///|
test "a native keymap command goes to the platform whatever its scope" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let driver = host.driver()
  let scene = driver.scene()
  let root = driver.root().unwrap().id()
  // Scope `1` was the script keymap scope once; a host may use any but the
  // reserved one.
  assert_true(scene.set_action(root, 1, 81))
  assert_true(
    scene.set_keymap(root, [@engine.chord_char(@engine.mod_meta, 'k')], [71U]),
  )
  settle(host)
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), 0)
  assert_true(host.take_platform_actions() is [Command(71U, 1, 81)])
}

///|
test "a script keymap hit that no longer answers is dropped, never the platform's" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let child = host.nb_rt_scope_child(s)
  assert_true(host.nb_rt_bind_keymap(child, host.root_node(), 0) > 0)
  settle(host)
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_eq(host.nb_rt_scope_dispose(child), @runtime_abi.OK)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), 1)
  assert_eq(host.take_platform_actions(), [])
  assert_eq(bundle.dispatched, [])
}

///|
test "a hit queued before its keymap was hidden stays dropped once it is shown again" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let s = host.root_scope()
  let driver = host.driver()
  let box = host.nb_rt_create_box(s, host.root_node(), 10, 0, 0)
  let t = host.nb_rt_create_text(s, box, 11, 0, "go", 0)
  assert_true(host.nb_rt_register_action(s, t, "go") > 0)
  assert_true(host.nb_rt_bind_keymap(s, box, 0) > 0)
  settle(host)
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, 11UL))
  settle(host)
  let k = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  // Hidden and shown again before the hit is dispatched...
  assert_eq(driver.push_key(k), L3)
  assert_eq(host.nb_rt_set_visible(box, 0), @runtime_abi.OK)
  assert_eq(host.nb_rt_set_visible(box, 1), @runtime_abi.OK)
  assert_eq(host.dispatch_pending(), 0)
  settle(host)
  // ...or with accepted frames in between.
  assert_eq(driver.push_key(k), L3)
  assert_eq(host.nb_rt_set_visible(box, 0), @runtime_abi.OK)
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(Accepted)),
  )
  assert_eq(host.nb_rt_set_visible(box, 1), @runtime_abi.OK)
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(Accepted)),
  )
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.stale_drops(), 2)
  settle(host)
  // A hit on the showing now in the scene still answers.
  assert_eq(driver.push_key(k), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
}
