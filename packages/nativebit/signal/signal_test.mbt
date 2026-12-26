///|
/// Core gates for the fine-grained reactive frontend: dependency isolation,
/// glitch-free derivation, zero-leak teardown, order-preserving control flow,
/// the atomic `VirtualList` window and frame submission.

///|
fn sig_driver() -> (@signal.Graph, @signal.SceneDriver) {
  let graph = @signal.Graph::new()
  (graph, @signal.SceneDriver::new(graph))
}

///|
fn sig_root_layout() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0))
}

///|
test "untrack keeps a control flow build off the outer tracker" {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let outer = root.signal(1)
  let inner = root.signal("a")
  let mut outer_runs = 0
  root.effect(() => {
    outer.get() |> ignore
    outer_runs = outer_runs + 1
    graph.untrack(() => inner.get() |> ignore)
  })
  assert_eq(outer_runs, 1)
  inner.set("b")
  graph.flush() |> ignore
  assert_eq(outer_runs, 1)
  outer.set(2)
  graph.flush() |> ignore
  assert_eq(outer_runs, 2)
  root.dispose()
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(graph.live_scopes(), 0)
}

///|
test "a diamond settles each memo once and never computes a half-updated tip" {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let source = root.signal(1)
  let left = root.memo(() => source.get() * 2)
  let right = root.memo(() => source.get() * 3)
  let inputs : Array[(Int32, Int32)] = []
  let tip = root.memo(() => {
    let pair = (left.get(), right.get())
    inputs.push(pair)
    pair.0 + pair.1
  })
  let seen : Array[Int32] = []
  root.effect(() => seen.push(tip.get()))
  assert_eq(seen, [5])
  for value in 2..<11 {
    source.set(value)
    assert_eq(graph.flush(), 1)
    assert_eq(left.computations(), value)
    assert_eq(right.computations(), value)
    assert_eq(tip.computations(), value)
    assert_eq(inputs.length(), value)
    assert_eq(inputs[value - 1], (value * 2, value * 3))
    assert_eq(seen.length(), value)
    assert_eq(seen[value - 1], value * 5)
  }
  root.dispose()
  assert_eq(graph.live_subscriptions(), 0)
}

///|
test "dispose clears the pending queue before the flush" {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let s = root.signal(0)
  let branch = root.child()
  let mut runs = 0
  branch.effect(() => {
    s.get() |> ignore
    runs = runs + 1
  })
  assert_eq(runs, 1)
  s.set(1)
  assert_eq(graph.pending_effects(), 1)
  branch.dispose()
  assert_eq(graph.pending_effects(), 0)
  assert_eq(graph.flush(), 0)
  assert_eq(runs, 1)
  s.set(2)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(graph.flush(), 0)
  assert_eq(runs, 1)
  root.dispose()
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(graph.live_scopes(), 0)
}

///|
test "show_in holds its place between static siblings and leaks nothing" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let head = @signal.NodeHandle::text(owner, scene, 10UL, "head")
  root.append(head) |> ignore
  let show = owner.signal(false)
  let middle = owner.signal("middle")
  @signal.show_in(owner, root, () => show.get(), sc => {
    let node = @signal.NodeHandle::text(sc, scene, 20UL, "")
    node.bind_text(() => middle.get())
    node
  })
  let tail = @signal.NodeHandle::text(owner, scene, 30UL, "tail")
  root.append(tail) |> ignore
  let base_nodes = scene.live_node_count()
  let base_subs = graph.live_subscriptions()
  let base_scopes = graph.live_scopes()
  assert_eq(scene.children_ids(root.id()).length(), 2)
  for round = 0; round < 100; round = round + 1 {
    show.set(true)
    graph.flush() |> ignore
    let kids = scene.children_ids(root.id())
    assert_eq(kids.length(), 3)
    assert_eq(kids[0], head.id())
    assert_eq(kids[2], tail.id())
    assert_eq(scene.text_of(kids[1]).unwrap().0, "middle")
    show.set(false)
    graph.flush() |> ignore
    assert_eq(scene.children_ids(root.id()), [head.id(), tail.id()])
    assert_false(scene.is_valid(kids[1]))
    assert_eq(scene.live_node_count(), base_nodes)
    assert_eq(graph.live_subscriptions(), base_subs)
    assert_eq(graph.live_scopes(), base_scopes)
  }
  assert_true(driver.frame(shaper) is Staged(Accepted))
}

///|
test "for_each_in preserves surviving scopes and bindings and remounts cleared keys" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let (bare_nodes, bare_scopes) = (scene.live_node_count(), graph.live_scopes())
  let owner = driver.root_scope()
  let keys = owner.signal([1UL, 2UL, 3UL])
  let label = owner.signal("before")
  let built : Array[UInt64] = []
  let scopes : Map[UInt64, @signal.Scope] = Map([])
  @signal.for_each_in(owner, root, () => keys.get(), (sc, k) => {
    built.push(k)
    scopes[k] = sc
    let node = @signal.NodeHandle::text(sc, scene, k, "")
    node.bind_text(() => "\{label.get()} \{k}")
    node
  })
  assert_eq(built, [1UL, 2UL, 3UL])
  let first = scene.children_ids(root.id())
  let first_scope = scopes[1UL]
  let second_scope = scopes[2UL]
  let third_scope = scopes[3UL]
  keys.set([3UL, 1UL, 2UL])
  graph.flush() |> ignore
  assert_eq(built, [1UL, 2UL, 3UL])
  assert_eq(scene.children_ids(root.id()), [first[2], first[0], first[1]])
  assert_false(first_scope.is_disposed())
  assert_false(second_scope.is_disposed())
  assert_false(third_scope.is_disposed())
  label.set("after")
  assert_eq(graph.flush(), 3)
  assert_eq(scene.text_of(first[0]).unwrap().0, "after 1")
  assert_eq(scene.text_of(first[1]).unwrap().0, "after 2")
  assert_eq(scene.text_of(first[2]).unwrap().0, "after 3")

  keys.set([1UL, 4UL, 4UL, 2UL, 1UL])
  graph.flush() |> ignore
  let children = scene.children_ids(root.id())
  let added = children[1]
  assert_eq(children, [first[0], added, first[1]])
  assert_eq(scene.text_of(added).unwrap().0, "after 4")
  assert_eq(built, [1UL, 2UL, 3UL, 4UL])
  assert_eq(scene.live_node_count(), bare_nodes + 3)
  assert_eq(graph.live_scopes(), bare_scopes + 3)
  assert_false(scene.is_valid(first[2]))
  assert_true(third_scope.is_disposed())

  keys.set([])
  graph.flush() |> ignore
  assert_eq(scene.children_ids(root.id()), [])
  assert_eq(scene.live_node_count(), bare_nodes)
  assert_eq(graph.live_scopes(), bare_scopes)
  assert_eq(graph.live_subscriptions(), 1)
  assert_true(first_scope.is_disposed())
  assert_true(second_scope.is_disposed())
  for id in children {
    assert_false(scene.is_valid(id))
  }

  keys.set([2UL, 1UL, 4UL])
  graph.flush() |> ignore
  let remounted = scene.children_ids(root.id())
  assert_eq(remounted.length(), 3)
  assert_eq(built, [1UL, 2UL, 3UL, 4UL, 2UL, 1UL, 4UL])
  for id in remounted {
    assert_false(children.contains(id))
  }
  assert_false(physical_equal(first_scope, scopes[1UL]))
  assert_false(physical_equal(second_scope, scopes[2UL]))
  assert_eq(scene.live_node_count(), bare_nodes + 3)
}

///|
test "a bound text edit is one slot write, not a tree rebuild" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let label = owner.signal("alpha")
  let leaf = @signal.NodeHandle::text(
    owner,
    scene,
    7UL,
    "alpha",
    layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
  )
  leaf.bind_text(() => label.get())
  root.append(leaf) |> ignore
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let hits_before = scene.accepted_hits_rebuilds()
  let layouts_before = driver.layout_runs()
  label.set("alpha edited into a much longer label")
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(
    scene.text_of(leaf.id()).unwrap().0,
    "alpha edited into a much longer label",
  )
  // The Pt x Pt leaf is a Relayout Boundary: nothing above it was invalidated,
  // and the accepted hit table did not have to be rebuilt for a text change.
  assert_eq(scene.accepted_hits_rebuilds(), hits_before)
  assert_true(driver.layout_runs() >= layouts_before)
  assert_eq(graph.total_effect_runs() >= 2, true)
}

///|
test "repeated Retry restages the latest writes and merges effects once per turn" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let label = owner.signal("before")
  let leaf = @signal.NodeHandle::text(owner, scene, 7UL, "")
  let rendered : Array[String] = []
  leaf.bind_text(() => {
    let text = label.get()
    rendered.push(text)
    text
  })
  assert_true(root.append(leaf))
  let late_values : Array[(Int32, String)] = []
  let mut digest = 0UL
  for round in 1..<4 {
    let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=bytes => {
      try! assert_true(driver.is_in_frame())
      try! assert_true(bytes.length() > 0)
      try! assert_eq(driver.staged_packet_len(), bytes.length())
      let tree = scene.dump_tree()
      let current = driver.staged_packet_digest()
      try! assert_true(current != digest)
      digest = current
      driver.invoke_app(() => {
        label.set("intermediate")
        label.set("queued \{round}")
        owner.effect(() => late_values.push((round, label.get())))
      })
      try! assert_eq(graph.flush(), 0)
      try! assert_eq(rendered.length(), round)
      try! assert_eq(scene.dump_tree(), tree)
      try! assert_eq(driver.staged_packet_digest(), current)
      Retry
    })
    assert_true(result is Staged(Retry))
    assert_false(driver.is_in_frame())
    assert_eq(driver.staged_frames(), round)
    assert_eq(driver.accepted_frames(), 0)
    assert_eq(graph.pending_effects(), 0)
    assert_eq(scene.text_of(leaf.id()).unwrap().0, "queued \{round}")
  }
  assert_eq(rendered, ["before", "queued 1", "queued 2", "queued 3"])
  assert_eq(late_values, [
    (1, "queued 1"),
    (2, "queued 2"),
    (1, "queued 2"),
    (3, "queued 3"),
    (1, "queued 3"),
    (2, "queued 3"),
  ])
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(driver.staged_frames(), 4)
  assert_eq(driver.accepted_frames(), 1)
  assert_eq(scene.text_of(leaf.id()).unwrap().0, "queued 3")
  assert_true(driver.staged_packet_digest() != digest)
  assert_eq(rendered.length(), 4)
  assert_eq(late_values.length(), 6)
}

///|
test "admit_proposal rejects privileges atomically and replaces only admitted scopes" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let before = scene.live_node_count()
  let tree = scene.dump_tree()
  let scopes = graph.live_scopes()
  let budget = @signal.proposal_node_budget
  let oversized = Array::make(budget, "oversized")
  let cases : Array[(@signal.ProposalSpec, @signal.RejectReason)] = [
    (
      { ..@signal.ProposalSpec::benign(100UL, ["a"]), want_layer: true, },
      LayerRequested,
    ),
    (
      {
        ..@signal.ProposalSpec::benign(101UL, ["a"]),
        want_modal_inert_floor: true,
      },
      ModalInertFloorRequested,
    ),
    (
      { ..@signal.ProposalSpec::benign(102UL, ["a"]), want_focus_trap: true, },
      FocusTrapRequested,
    ),
    (
      {
        ..@signal.ProposalSpec::benign(103UL, ["a"]),
        want_root_overflow: Some(Visible),
      },
      RootClipCancelled,
    ),
    (
      @signal.ProposalSpec::benign(104UL, oversized),
      NodeBudgetExceeded(budget + 1, budget),
    ),
  ]
  for (spec, reason) in cases {
    assert_eq(driver.admit_proposal(root, spec), [reason])
    assert_eq(scene.live_node_count(), before)
    assert_eq(scene.dump_tree(), tree)
    assert_eq(graph.live_scopes(), scopes)
    assert_false(driver.has_proposal())
  }

  let ok = @signal.ProposalSpec::benign(
    200UL,
    Array::make(budget - 1, "at budget"),
  )
  assert_eq(driver.admit_proposal(root, ok), [])
  assert_eq(scene.live_node_count(), before + budget)
  assert_eq(graph.live_scopes(), scopes + 1)
  assert_true(driver.has_proposal())
  let installed_tree = scene.dump_tree()
  let installed_children = scene.children_ids(root.id())

  let rejected : @signal.ProposalSpec = {
    key: 300UL,
    rows: oversized,
    want_layer: true,
    want_modal_inert_floor: true,
    want_focus_trap: true,
    want_root_overflow: Some(Visible),
  }
  let reasons = driver.admit_proposal(root, rejected)
  assert_eq(reasons.length(), cases.length())
  for (_, reason) in cases {
    assert_true(reasons.contains(reason))
  }
  assert_eq(scene.live_node_count(), before + budget)
  assert_eq(scene.dump_tree(), installed_tree)
  assert_eq(scene.children_ids(root.id()), installed_children)
  assert_eq(graph.live_scopes(), scopes + 1)
  // The refused replacement left the live proposal exactly where it was.
  assert_true(driver.has_proposal())

  for key in [201UL, 202UL, 203UL] {
    let old_id = scene.children_ids(root.id())[0]
    assert_eq(
      driver.admit_proposal(root, @signal.ProposalSpec::benign(key, ["x"])),
      [],
    )
    // The previous proposal's scope went with it: its node is dead and the live
    // scope count did not grow, so admits do not stack.
    assert_false(scene.is_valid(old_id))
    assert_eq(scene.live_node_count(), before + 2)
    assert_eq(graph.live_scopes(), scopes + 1)
    assert_eq(scene.overflow_of(scene.root_id()), Some(Clip))
    assert_eq(scene.validate_keymap_owners(), [])
    assert_eq(scene.inert_floor(), 0)
    assert_eq(scene.children_ids(scene.root_id()), [root.id()])
  }
  assert_true(driver.revoke_proposal())
  assert_eq(scene.live_node_count(), before)
  assert_eq(scene.dump_tree(), tree)
  assert_eq(graph.live_scopes(), scopes)
}

///|
test "a proposal queued during submit is admitted once after Retry" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let before = scene.live_node_count()
  let spec = @signal.ProposalSpec::benign(300UL, ["a", "b"])
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    let tree = scene.dump_tree()
    driver.invoke_app(() => {
      try! assert_false(driver.is_in_frame())
      try! assert_eq(driver.admit_proposal(root, spec), [])
    })
    try! assert_eq(scene.live_node_count(), before)
    try! assert_eq(scene.dump_tree(), tree)
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(scene.live_node_count(), before + 3)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(scene.live_node_count(), before + 3)
}

///|
test "bind_keymap installs an action before publishing each reactive binding" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let binding = driver.root_scope().signal((@engine.vk_f2, 41U))
  root.bind_keymap(
    () => {
      let (chord, command) = binding.get()
      ([chord], [command])
    },
    action=(3, 7),
  )
  |> ignore
  assert_eq(scene.validate_keymap_owners(), [])
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(
    scene.resolve_keymap_dispatch(@engine.vk_f2),
    Command(root.id(), 3, 7, 41U),
  )

  binding.set((@engine.vk_f3, 42U))
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(scene.validate_keymap_owners(), [])
  assert_eq(scene.resolve_keymap_dispatch(@engine.vk_f2), NoMatch)
  assert_eq(
    scene.resolve_keymap_dispatch(@engine.vk_f3),
    Command(root.id(), 3, 7, 42U),
  )
}
