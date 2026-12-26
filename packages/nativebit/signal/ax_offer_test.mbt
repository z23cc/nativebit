///|
let offer_press : UInt32 = 0x4U

///|
let offer_settable : UInt32 = 0x8U

///|
let offer_expandable : UInt32 = 0x1000U

///|
let offer_steppable : UInt32 = 0x2000U

///|
fn offer_leaf(expanded : Bool?) -> @signal.AxRole {
  TreeItem({
    position: None,
    level: 1,
    selected: false,
    active: false,
    expanded,
  })
}

///|
fn offer_frame(driver : @signal.SceneDriver) -> Unit raise {
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
}

///|
/// Encodes the accepted frame as revision `rev`, has the window take it, and reads `node` in it.
fn offer_publish(
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
  rev : UInt32,
) -> AxView raise {
  let bytes = driver.encode_ax_publish_packet_v7(rev).unwrap().bytes
  driver.ax_published()
  assert_true(@host.decode_nbax_v7(bytes) is Ok(_))
  let (nodes, _) = ax_view(bytes)
  nodes[ax_find(nodes, node.id())]
}

///|
test "an AX request acts on the record of the tree the window took, or on nothing" {
  let (driver, node) = ax_v6_fixture()
  let mut record = 7UL
  let seen : Array[(String, UInt64?)] = []
  let saw = name => seen.push((name, driver.input_record()))
  assert_true(driver.bind_record_key(node, () => Some(record)))
  assert_true(driver.on_action(node, () => saw("press")))
  assert_true(driver.on_ax_expand(node, _ => saw("expand")))
  assert_true(driver.on_ax_step(node, _ => saw("step")))
  assert_true(driver.on_ax_set_range(node, _ => saw("range")))
  let mut height : Float = 20.0
  // Draws `next` in the node.
  let draw = (next : UInt64) => {
    record = next
    height = height + 1.0
    let layout = @engine.LayoutStyle::default().with_h(Pt(height))
    assert_true(node.write_layout(layout))
    offer_frame(driver)
  }
  let mut rev = 0U
  for
    c in (
      [
        (offer_leaf(Some(false)), [1, 4]),
        (Disclosure(false), [1, 4]),
        (Slider(0.5), [6, 7, 8]),
      ] : Array[(@signal.AxRole, Array[Int32])]) {
    let (role, kinds) = c
    assert_true(driver.set_ax_role(node, Some(role)))
    draw(7UL)
    rev = rev + 1U
    offer_publish(driver, node, rev) |> ignore
    seen.clear()
    let ask = (kind, rev) => {
      driver.push_ax_action(kind, node.key(), position=0.5, rev~)
    }
    for kind in kinds {
      assert_true(ask(kind, rev))
    }
    assert_eq(seen.map(s => s.1), kinds.map(_ => Some(7UL)))
    seen.clear()
    // Another record is drawn, and the window refused the packet that says so.
    draw(8UL)
    driver.encode_ax_publish_packet_v7(rev + 1U) |> ignore
    for kind in kinds {
      assert_false(ask(kind, rev))
      assert_false(ask(kind, 0U))
    }
    // Once the window has it, only a client that has it too may ask.
    rev = rev + 2U
    offer_publish(driver, node, rev) |> ignore
    for kind in kinds {
      assert_false(ask(kind, rev - 2U))
      assert_false(ask(kind, rev + 1U))
    }
    assert_eq(seen, [])
    for kind in kinds {
      assert_true(ask(kind, rev))
    }
    assert_eq(seen.map(s => s.1), kinds.map(_ => Some(8UL)))
    // The next revision shows the same record: a client one tree behind means the same thing.
    rev = rev + 1U
    offer_publish(driver, node, rev) |> ignore
    assert_true(ask(kinds[0], rev - 1U))
  }
}

///|
test "an AX press on a host action needs the payload its tree showed" {
  let (driver, node) = ax_v6_fixture()
  let payload = driver.root_scope().signal("a")
  assert_true(driver.register_action(node, 9, payload=() => payload.get()))
  assert_true(driver.set_ax_role(node, Some(Link)))
  offer_frame(driver)
  offer_publish(driver, node, 1U) |> ignore
  payload.set("b")
  offer_frame(driver)
  assert_false(driver.push_ax_action(1, node.key()))
  assert_eq(driver.take_actions(), [])
  offer_publish(driver, node, 2U) |> ignore
  assert_false(driver.push_ax_action(1, node.key(), rev=1U))
  assert_true(driver.push_ax_action(1, node.key(), rev=2U))
  assert_eq(driver.take_actions(), [Invoke(9, "b", node.key())])
}

///|
test "a control that lost an ability answers no AX request for it, queued or not" {
  let (driver, node) = ax_v6_fixture()
  let calls : Array[String] = []
  assert_true(driver.on_ax_step(node, by => calls.push("step \{by}")))
  assert_true(driver.on_ax_set_range(node, to => calls.push("range \{to}")))
  assert_true(driver.on_ax_expand(node, open => calls.push("expand \{open}")))
  assert_true(driver.set_ax_role(node, Some(Slider(0.5))))
  let other = @signal.NodeHandle::text(
    driver.root_scope(),
    driver.scene(),
    3UL,
    "Other",
  )
  assert_true(driver.root().unwrap().append(other))
  assert_true(
    driver.on_action(other, () => {
      driver.set_ax_role(node, Some(Heading(1))) |> ignore
    }),
  )
  offer_frame(driver)
  offer_publish(driver, node, 1U) |> ignore
  assert_true(driver.push_ax_action(6, node.key()))
  assert_eq(calls, ["step 1"])
  // All three requests wait during submit. The first takes the slider away.
  let staged = driver.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=300,
    viewport_h=400,
    submit=_ => {
      try! assert_true(driver.push_ax_action(1, other.key()))
      try! assert_true(driver.push_ax_action(6, node.key()))
      try! assert_true(driver.push_ax_action(8, node.key(), position=1.0))
      try! assert_eq(calls, ["step 1"])
      Accepted
    },
  )
  assert_true(staged is Staged(Accepted))
  assert_eq(calls, ["step 1"])
  assert_false(driver.push_ax_action(7, node.key()))
  // The same for a branch that became a leaf.
  assert_true(driver.set_ax_role(node, Some(offer_leaf(Some(false)))))
  assert_eq(
    offer_publish(driver, node, 2U).flags & offer_expandable,
    offer_expandable,
  )
  assert_true(driver.set_ax_role(node, Some(offer_leaf(None))))
  assert_false(driver.push_ax_action(4, node.key()))
  assert_eq(offer_publish(driver, node, 3U).flags & offer_expandable, 0U)
  assert_false(driver.push_ax_action(4, node.key()))
  assert_eq(calls, ["step 1"])
}

///|
test "an ability that came after the tree waits for the next one" {
  let (driver, node) = ax_v6_fixture()
  assert_true(driver.set_ax_role(node, Some(Slider(0.5))))
  offer_frame(driver)
  let acting = offer_settable | offer_steppable
  assert_eq(offer_publish(driver, node, 1U).flags & acting, 0U)
  let calls : Array[Int32] = []
  let revision = driver.ax_revision()
  assert_true(driver.on_ax_step(node, by => calls.push(by)))
  assert_true(driver.ax_revision() != revision)
  assert_false(driver.push_ax_action(6, node.key()))
  assert_eq(offer_publish(driver, node, 2U).flags & acting, offer_steppable)
  assert_true(driver.push_ax_action(6, node.key()))
  assert_eq(calls, [1])
}

///|
test "a Disclosure works through either handler" {
  for shape in 0..<4 {
    let (driver, node) = ax_v6_fixture()
    let open = driver.root_scope().signal(false)
    let calls : Array[String] = []
    let scope = driver.root_scope()
    scope.effect(() => {
      driver.set_ax_role(node, Some(Disclosure(open.get()))) |> ignore
    })
    |> ignore
    if (shape & 1) != 0 {
      assert_true(
        driver.on_action(node, () => {
          calls.push("click")
          open.set(!open.peek())
        }),
      )
    }
    if (shape & 2) != 0 {
      assert_true(
        driver.on_ax_expand(node, to => {
          calls.push("expand \{to}")
          open.set(to)
        }),
      )
    }
    offer_frame(driver)
    let flags = offer_publish(driver, node, 1U).flags
    let ask = kind => driver.push_ax_action(kind, node.key())
    if shape == 0 {
      assert_eq(flags & offer_press, 0U)
      assert_false(ask(1))
      assert_false(ask(4))
      continue
    }
    assert_eq(flags & offer_press, offer_press)
    // Press, then the state it is in, then the other one.
    assert_true(ask(1))
    assert_true(open.peek())
    assert_true(ask(4))
    assert_true(open.peek())
    assert_true(ask(5))
    assert_false(open.peek())
    assert_eq(
      calls,
      match shape {
        1 => ["click", "click"]
        2 => ["expand true", "expand true", "expand false"]
        _ => ["click", "expand true", "expand false"]
      },
    )
    // Two requests for one state that wait for the same frame open it once.
    calls.clear()
    let staged = driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=300,
      viewport_h=400,
      submit=_ => {
        try! assert_true(ask(4))
        try! assert_true(ask(4))
        try! assert_false(open.peek())
        Accepted
      },
    )
    assert_true(staged is Staged(Accepted))
    assert_true(open.peek())
    if shape == 1 {
      assert_eq(calls, ["click"])
    }
  }
}

///|
test "a TreeItem expands only through its own handler" {
  let (driver, node) = ax_v6_fixture()
  let mut clicks = 0
  assert_true(driver.on_action(node, () => clicks = clicks + 1))
  assert_true(driver.set_ax_role(node, Some(offer_leaf(Some(true)))))
  offer_frame(driver)
  let n = offer_publish(driver, node, 1U)
  assert_eq(n.flags & (offer_expandable | 0x100U), 0U)
  assert_eq(n.flags & offer_press, offer_press)
  assert_false(driver.push_ax_action(5, node.key()))
  assert_eq(clicks, 0)
}

///|
test "AX SetRange carries the position and only a slider that takes one offers it" {
  let (driver, node) = ax_v6_fixture()
  let to : Array[Float] = []
  assert_true(driver.set_ax_role(node, Some(Slider(0.3))))
  assert_true(driver.on_ax_step(node, _ => (), small=0.05, large=0.2))
  offer_frame(driver)
  let n = offer_publish(driver, node, 1U)
  assert_eq(
    (n.flags & (offer_settable | offer_steppable), n.row_index),
    (offer_steppable, 3000),
  )
  assert_eq(n.row_count, 500 | (2000 << 16))
  let ask = position => {
    driver.push_ax_action(8, node.key(), position~, value="5000")
  }
  assert_false(ask(0.8))
  assert_true(driver.on_ax_set_range(node, p => to.push(p)))
  assert_eq(
    offer_publish(driver, node, 2U).flags & (offer_settable | offer_steppable),
    offer_settable | offer_steppable,
  )
  assert_true(ask(0.8))
  assert_true(ask(0.0))
  assert_true(ask(1.0))
  let bad : Array[Float] = [-0.1, 1.1, ax_v6_nan]
  for p in bad {
    assert_false(ask(p))
  }
  assert_false(driver.push_ax_action(8, node.key(), value="5000"))
  // Its text cannot be set.
  assert_false(driver.push_ax_action(3, node.key(), value="80%"))
  assert_eq(to, [0.8, 0.0, 1.0])
}

///|
test "a key for one node is taken only while that node has the input focus" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let text = @signal.TextBuffer::new(scope, initial="Grace")
  let field = driver
    .mount_text_field(
      scope,
      root,
      2UL,
      text,
      layout=@engine.LayoutStyle::default().with_h(Pt(24.0)),
    )
    .unwrap()
  // A checkbox its zero-height clip hides: the runtime refuses it the focus.
  let clip = @signal.NodeHandle::box(scope, driver.scene(), 3UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(0.0)),
    overflow: Clip,
  })
  assert_true(root.append(clip))
  let make = (key : UInt64, parent : @signal.NodeHandle) => {
    let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
    let box = @signal.NodeHandle::box(scope, driver.scene(), key, layout~)
    parent.append(box) |> ignore
    driver.scene().set_control_flags(box.id(), @engine.ctrl_focusable) |> ignore
    driver.set_ax_role(box, Some(CheckBox(false))) |> ignore
    box
  }
  let hidden = make(4UL, clip)
  let shown = make(5UL, root)
  let mut toggles = 0
  assert_true(driver.on_action(shown, () => toggles = toggles + 1))
  offer_frame(driver)
  offer_publish(driver, field, 1U) |> ignore
  assert_true(driver.focus_id(field.id()))
  let state = text.state()
  let refused = driver.push_ax_action(2, hidden.key())
  assert_false(refused)
  for sel in [@engine.sel_delete_backward, @engine.sel_move_left] {
    let key = @signal.KeyInput::selector(sel)
    assert_eq(driver.push_key(key, target=hidden.id()), Unhandled)
  }
  assert_eq(
    driver.push_key(
      @signal.KeyInput::text("x"),
      target=@engine.StableId::invalid(),
    ),
    Unhandled,
  )
  assert_eq(text.state(), state)
  // Focus and key wait for the same frame: the key follows the focus it was sent after.
  let staged = driver.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=300,
    viewport_h=400,
    submit=_ => {
      let backspace = @signal.KeyInput::selector(@engine.sel_delete_backward)
      let space = @signal.KeyInput::key(@engine.vk_space)
      try! assert_true(driver.push_ax_action(2, hidden.key()))
      try! assert_eq(driver.push_key(backspace, target=hidden.id()), Queued)
      try! assert_true(driver.push_ax_action(2, shown.key()))
      try! assert_eq(driver.push_key(backspace, target=shown.id()), Queued)
      try! assert_eq(driver.push_key(space, target=shown.id()), Queued)
      Accepted
    },
  )
  assert_true(staged is Staged(Accepted))
  assert_eq(text.state(), state)
  assert_eq(toggles, 1)
}
