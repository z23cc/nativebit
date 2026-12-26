///|
/// Native bindings under the input batch rules: source and slot (B2), the key chain (B5) and what
/// an input reads when the one before it left writes behind.

///|
fn k_chord() -> UInt32 {
  @engine.chord_char(0U, 'k')
}

///|
fn box_at(
  driver : @signal.SceneDriver,
  key : UInt64,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    driver.root_scope(),
    driver.scene(),
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  assert_true(parent.append(node))
  node
}

///|
test "a node belongs to the host or to native code, whichever binds it first" {
  let (driver, node, sc) = native_fixture()
  // Host keys first: a native click or native keys are refused before anything is written.
  assert_true(node.bind_keymap(() => ([k_chord()], [7U]), action=(0, 41)))
  assert_false(driver.on_action(node, () => ()))
  assert_false(driver.on_keys(node, () => [(k_chord(), () => ())]))
  // Native first: the host keymap is refused, even for an empty table.
  let other = box_at(driver, 0xB2UL, driver.mount_root(9UL).unwrap())
  other.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(driver.on_action(other, () => ()))
  assert_false(other.bind_keymap(() => ([], []), action=(0, 42)))
  assert_false(driver.register_action(other, 5))
  // A host action first, then native.
  let third = box_at(driver, 0xB3UL, driver.mount_root(10UL).unwrap())
  assert_true(driver.register_action(third, 6))
  assert_false(driver.on_action(third, () => ()))
  // Native keys and a native click share a node.
  let fourth = box_at(driver, 0xB4UL, driver.mount_root(11UL).unwrap())
  assert_true(driver.on_keys(fourth, () => [(k_chord(), () => ())]))
  assert_true(driver.on_action(fourth, () => ()))
  ignore(sc)
}

///|
test "a host payload that updates cannot be taken over by a native registration" {
  let (driver, node, sc) = native_fixture()
  let payload = sc.signal("one")
  assert_true(driver.register_action(node, 3, payload=() => payload.get()))
  assert_false(driver.on_action(node, () => ()))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  payload.set("two")
  assert_true(driver.frame(shaper) is Staged(_))
  click_node(driver, node)
  assert_eq(driver.take_actions(), [Invoke(3, "two", node.key())])
}

///|
test "a native handler whose scope is disposed during submit does not run on replay" {
  let (_, driver) = sig_driver()
  let faults = driver.record_faults()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope().child()
  let node = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    33UL,
    layout=field_layout(),
  )
  assert_true(root.append(node))
  let mut hits = 0
  assert_true(driver.on_action(node, () => hits += 1))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    let r = driver.scene().abs_rect(node.id()).unwrap()
    driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
    driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
    sc.dispose()
    try! assert_eq(hits, 0)
    Accepted
  })
  // The window took a picture of a button that is gone.
  assert_true(result is Staged(Accepted))
  assert_eq(faults.map(f => f.code), [ChangedInSubmit])
  assert_eq(hits, 0)
  assert_eq(driver.take_actions(), [])
}

///|
test "a released native click is dropped, never turned into a host action" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope().child()
  let node = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    33UL,
    layout=field_layout(),
  )
  assert_true(root.append(node))
  let mut hits = 0
  assert_true(
    driver.on_action(node, () => {
      hits += 1
      sc.dispose()
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  for _ in 0..<2 {
    driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
    driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  }
  assert_eq(hits, 1)
  assert_eq(driver.take_actions(), [])
  // The second press is dropped by the pointer session's check (rule F3) before any binding is
  // looked up, so it never reaches the native-miss path.
  assert_eq(driver.dispatch_log().native_miss(), 0)
  for _ in 0..<5 {
    driver.frame(shaper) |> ignore
  }
  assert_false(driver.needs_frame())
}

///|
test "a node with only keys is transparent to the pointer and keeps its keys" {
  let (driver, parent, sc) = native_fixture()
  let child = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    22UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(30.0)).with_h(Pt(20.0)),
  )
  child.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(parent.append(child))
  let mut hits = 0
  assert_true(driver.on_action(parent, () => hits += 1))
  assert_true(driver.on_keys(child, () => [(k_chord(), () => hits += 10)]))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  click_node(driver, child)
  assert_eq(hits, 1)
  assert_true(driver.scene().try_restore_focus(child.id(), 300.0, 400.0))
  assert_eq(driver.push_key(@signal.KeyInput::chord(0U, 'k')), L3)
  assert_eq(hits, 11)
}

///|
test "keys and click on one node both answer, in either order" {
  let (driver, node, _) = native_fixture()
  let mut hits = 0
  assert_true(driver.on_keys(node, () => [(k_chord(), () => hits += 10)]))
  assert_true(driver.on_action(node, () => hits += 1))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  click_node(driver, node)
  assert_eq(hits, 1)
  assert_eq(driver.push_key(@signal.KeyInput::chord(0U, 'k')), L3)
  assert_eq(hits, 11)
  assert_false(driver.has_pending_action(a => a is Command(_, _, _)))
}

///|
test "a hidden native control answers neither pointer, Space, key nor AX" {
  let (driver, node, _) = native_fixture()
  let mut hits = 0
  assert_true(
    driver.on_action(node, () => hits += 1, keys=() => {
      [(k_chord(), () => hits += 10)]
    }),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, node.key()))
  assert_true(driver.set_hidden(node, true))
  assert_false(driver.push_ax_action(1, node.key()))
  driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  driver.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  click_node(driver, node)
  assert_eq(hits, 0)
}

///|
test "a held key is consumed, not run, unless the binding asks to repeat" {
  let (driver, node, sc) = native_fixture()
  let mut clicks = 0
  let mut once = 0
  let mut again = 0
  let down = @engine.chord_key(0U, @engine.vk_down)
  assert_true(
    driver.on_action(
      node,
      () => clicks += 1,
      keys=() => {
        [
          (@engine.chord_key(0U, @engine.vk_return), () => once += 1),
          (down, () => again += 1),
        ]
      },
      repeat=c => c == down,
    ),
  )
  // The parent would take Return if the held key were let through.
  let mut parent_hits = 0
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [(@engine.chord_key(0U, @engine.vk_return), () => parent_hits += 1)]
    }),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  let space = @signal.KeyInput::key(@engine.vk_space)
  driver.push_key(space) |> ignore
  driver.push_key({ ..space, repeat: true, }) |> ignore
  assert_eq(clicks, 1)
  let enter = @signal.KeyInput::key(@engine.vk_return)
  driver.push_key(enter) |> ignore
  driver.push_key({ ..enter, repeat: true, }) |> ignore
  assert_eq(once, 1)
  assert_eq(parent_hits, 0)
  let arrow = @signal.KeyInput::key(@engine.vk_down)
  driver.push_key(arrow) |> ignore
  driver.push_key({ ..arrow, repeat: true, }) |> ignore
  assert_eq(again, 2)
  ignore(sc)
}

///|
test "keys resolve from the focus upward, a gone binding yields to the parent, and a trap stops them" {
  let (driver, node, _) = native_fixture()
  let on = driver.root_scope().signal(true)
  let log : Array[String] = []
  let root = driver.root().unwrap()
  assert_true(driver.on_keys(root, () => [(k_chord(), () => log.push("root"))]))
  assert_true(
    driver.on_keys(node, () => {
      if on.get() {
        [(k_chord(), () => log.push("node"))]
      } else {
        []
      }
    }),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  driver.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  on.set(false)
  driver.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(log, ["node", "root"])
  assert_false(driver.has_pending_action(a => a is Command(_, _, _)))
  // A focus trap between the focus and the root keeps the root's binding out of reach.
  assert_true(node.is_alive())
  driver.scene().set_focus_scope(node.id(), @engine.scope_trap) |> ignore
  driver.scene().mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
  driver.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(log, ["node", "root"])
}

///|
test "roving selects the node a same-batch add put under focus, once, and a held arrow keeps moving" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let scene = driver.scene()
  let toolbar = @signal.NodeHandle::box(scope, scene, 2UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(24.0)),
    direction: Row,
  })
  assert_true(root.append(toolbar))
  assert_true(scene.set_focus_group(toolbar.id(), @engine.focus_group_roving_h))
  let picks : Array[Int32] = []
  let add = (index : Int32) => {
    let item = @signal.NodeHandle::box(
      scope,
      scene,
      (3 + index).to_uint64(),
      layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
    )
    assert_true(toolbar.append(item))
    assert_true(
      scene.set_control_flags(
        item.id(),
        @engine.ctrl_focusable | @engine.ctrl_roving_choice,
      ),
    )
    assert_true(driver.on_action(item, () => picks.push(index)))
    item
  }
  let first = add(0)
  let second = add(1)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), first.id())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_right)), L2_5)
  assert_eq(scene.focused_id(), second.id())
  // Added after the last frame: the new item is not in any accepted table.
  let third = add(2)
  let right = @signal.KeyInput::key(@engine.vk_right)
  assert_eq(driver.push_key({ ..right, repeat: true, }), L2_5)
  assert_eq(scene.focused_id(), third.id())
  assert_eq(picks, [1, 2])
}

///|
test "a handler that leaves a binding gone is not run by the key that followed it in the batch" {
  // Down opens a list that carries its own Escape; the Escape that follows finds it already.
  let (driver, node, sc) = native_fixture()
  let open = sc.signal(false)
  let mut parent_hits = 0
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [(@engine.chord_key(0U, @engine.vk_escape), () => parent_hits += 1)]
    }),
  )
  assert_true(
    driver.on_keys(node, () => {
      let b : Array[(UInt32, () -> Unit)] = [
        (@engine.chord_key(0U, @engine.vk_down), () => open.set(true)),
      ]
      if open.get() {
        b.push(
          (@engine.chord_key(0U, @engine.vk_escape), () => open.set(false)),
        )
      }
      b
    }),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L3)
  assert_true(open.peek())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
  assert_false(open.peek())
  assert_eq(parent_hits, 0)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
  assert_eq(parent_hits, 1)
  assert_false(driver.has_pending_action(a => a is Command(_, _, _)))
}

///|
test "a cursor callback commits a disabled button before the click that follows it" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope()
  let cursor = sc.signal(-1)
  let list = @signal.mount_virtual_list(
    sc,
    root,
    33UL,
    row_h=20.0,
    viewport_h=60.0,
    () => 8,
    (_, _, _) => (),
  )
  driver.track_virtual_list(list, cursor~)
  let button = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    77UL,
    layout=field_layout(),
  )
  assert_true(root.append(button))
  button.bind_control_flags(() => {
    if cursor.get() >= 0 {
      @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let mut hits = 0
  assert_true(driver.on_action(button, () => hits += 1))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, list.node().key()))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L1a)
  assert_eq(cursor.peek(), 0)
  assert_eq(driver.graph().pending_effects(), 0)
  click_node(driver, button)
  assert_eq(hits, 0)
}

///|
test "a list Return calls its row handler with the cursor row, mounted or not, and a held key does not repeat" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope()
  let list = @signal.mount_virtual_list(
    sc,
    root,
    33UL,
    row_h=20.0,
    viewport_h=60.0,
    () => 100,
    (_, _, _) => (),
  )
  driver.track_virtual_list(list)
  let picks : Array[Int32] = []
  assert_true(driver.on_row(list, row => picks.push(row)))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.encode_ax_packet_v7(1U) |> ignore
  assert_true(driver.push_ax_action(2, list.node().key()))
  for _ in 0..<20 {
    driver.push_key(@signal.KeyInput::key(@engine.vk_down)) |> ignore
  }
  // The row has scrolled out of the window or is not yet mounted: the handler still gets it.
  driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  assert_eq(picks, [19])
  driver.push_key({ ..@signal.KeyInput::key(@engine.vk_return), repeat: true, })
  |> ignore
  assert_eq(picks, [19])
  driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  assert_eq(picks, [19, 19])
}

///|
test "Tab drops a press held on a control when native bindings are in use" {
  let (driver, node, _) = native_fixture()
  let after = box_at(driver, 0xA2UL, driver.root().unwrap())
  after.bind_control_flags(() => @engine.ctrl_focusable)
  let mut hits = 0
  assert_true(driver.on_action(node, () => hits += 1))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(hits, 0)
}

///|
test "a host-only app keeps a held press through Tab" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let node = box_at(driver, 0xA1UL, root)
  node.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(driver.register_action(node, 9))
  let after = box_at(driver, 0xA2UL, root)
  after.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(driver.take_actions(), [Invoke(9, "", node.key())])
}

///|
test "AX names only a node of the packet the window took, by the id it had when queued" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope()
  let save = @signal.NodeHandle::text(sc, driver.scene(), 3UL, "Save")
  assert_true(root.append(save))
  let mut hits = 0
  assert_true(driver.on_action(save, () => hits += 1))
  let later = @signal.NodeHandle::text(sc, driver.scene(), 4UL, "Later")
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  // Nothing published yet: no node may be named.
  assert_false(driver.push_ax_action(1, save.key()))
  let (nodes, _) = ax_view(
    driver.encode_ax_publish_packet_v7(1U).unwrap().bytes,
  )
  let packed = nodes[ax_find(nodes, save.id())].packed
  // Encoded but not taken by the window: still no.
  assert_false(driver.push_ax_action_packed(1, packed))
  driver.ax_published()
  assert_true(driver.push_ax_action_packed(1, packed))
  assert_eq(hits, 1)
  // A node added since is not in the packet the client holds.
  assert_true(root.append(later))
  assert_true(driver.on_action(later, () => hits += 10))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_false(driver.push_ax_action(1, later.key()))
  // A newer packet that the window refuses leaves the old set in force.
  let _ = driver.encode_ax_publish_packet_v7(2U)
  assert_false(driver.push_ax_action(1, later.key()))
  assert_true(driver.push_ax_action(1, save.key()))
  // An id the published packet never held is dropped.
  assert_false(driver.push_ax_action_packed(1, packed + (0x7FFFUL << 32)))
}

///|
test "keys with no focus start at the active trap, not at the root" {
  let (driver, node, _) = native_fixture()
  let log : Array[String] = []
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [(k_chord(), () => log.push("root"))]
    }),
  )
  assert_true(driver.on_keys(node, () => [(k_chord(), () => log.push("trap"))]))
  node.bind_focus_scope(() => @engine.scope_trap)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_false(driver.scene().focused_id().is_present())
  driver.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(log, ["trap"])
}

///|
test "two scenes claim their own nodes" {
  let a = @signal.SceneDriver::new(@signal.Graph::new())
  let b = @signal.SceneDriver::new(@signal.Graph::new())
  let na = a.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let nb = b.mount_root(2UL, layout=sig_root_layout()).unwrap()
  // Each scene numbers its own nodes, so the two roots share an id.
  assert_eq(na.id(), nb.id())
  assert_true(a.register_action(na, 7))
  assert_true(b.on_action(nb, () => ()))
  // Within one scene the claim still holds.
  assert_false(a.on_action(na, () => ()))
  assert_false(b.register_action(nb, 8))
}
