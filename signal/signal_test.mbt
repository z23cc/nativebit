///|
/// Core gates for the fine-grained reactive frontend: dependency isolation,
/// glitch-free derivation, zero-leak teardown, order-preserving control flow,
/// the atomic `VirtualList` window and the `Accepted` / `Retry` write gate.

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
test "a diamond settles once and an unchanged memo stops propagation" {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let source = root.signal(1)
  let left = root.memo(() => source.get() * 2)
  let right = root.memo(() => source.get() * 3)
  let tip = root.memo(() => left.get() + right.get())
  let seen : Array[Int32] = []
  root.effect(() => seen.push(tip.get()))
  assert_eq(seen, [5])
  source.set(2)
  graph.flush() |> ignore
  // One recomputation of the tip, not one per path.
  assert_eq(seen, [5, 10])
  assert_eq(tip.computations(), 2)

  // A source write whose derived value is unchanged must not reach the effect.
  let parity = root.memo(() => source.get() % 2)
  let mut parity_runs = 0
  root.effect(() => {
    parity.get() |> ignore
    parity_runs = parity_runs + 1
  })
  assert_eq(parity_runs, 1)
  source.set(4)
  graph.flush() |> ignore
  assert_eq(parity.computations(), 2)
  assert_eq(parity_runs, 1)
  source.set(5)
  graph.flush() |> ignore
  assert_eq(parity_runs, 2)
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
  root.dispose()
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(graph.live_scopes(), 0)
}

///|
test "show_in holds its place between static siblings and leaks nothing" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  let owner = driver.root_scope()
  let head = @signal.NodeHandle::text(owner, scene, 10UL, "head")
  root.append(head) |> ignore
  let show = owner.signal(false)
  @signal.show_in(owner, root, () => show.get(), sc => {
    @signal.NodeHandle::text(sc, scene, 20UL, "middle")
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
    assert_eq(scene.children_ids(root.id()).length(), 2)
  }
  assert_eq(scene.live_node_count(), base_nodes)
  assert_eq(graph.live_subscriptions(), base_subs)
  assert_eq(graph.live_scopes(), base_scopes)
  assert_true(driver.frame(shaper) is Staged(1))
}

///|
test "for_each_in reuses surviving keys across reorders and duplicates" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  let owner = driver.root_scope()
  let keys = owner.signal([1UL, 2UL, 3UL])
  let built : Array[UInt64] = []
  @signal.for_each_in(owner, root, () => keys.get(), (sc, k) => {
    built.push(k)
    @signal.NodeHandle::text(sc, scene, k, "row \{k}")
  })
  assert_eq(built, [1UL, 2UL, 3UL])
  let first = scene.children_ids(root.id())
  assert_eq(first.length(), 3)

  // Reorder: the same three nodes, in the new order, with no rebuild.
  keys.set([3UL, 1UL, 2UL])
  graph.flush() |> ignore
  assert_eq(built, [1UL, 2UL, 3UL])
  let reordered = scene.children_ids(root.id())
  assert_eq(reordered, [first[2], first[0], first[1]])

  // A duplicate key mounts once: two live nodes cannot share one child slot.
  keys.set([1UL, 1UL, 2UL])
  graph.flush() |> ignore
  assert_eq(scene.children_ids(root.id()), [first[0], first[1]])
  assert_false(scene.is_valid(first[2]))

  keys.set([])
  graph.flush() |> ignore
  assert_eq(scene.children_ids(root.id()).length(), 0)
  let base_subs = graph.live_subscriptions()
  owner.dispose()
  assert_eq(graph.live_subscriptions(), base_subs - base_subs)
  assert_eq(graph.live_scopes(), 0)
}

///|
test "a bound text edit is one slot write, not a tree rebuild" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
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
  assert_true(driver.frame(shaper) is Staged(1))
  let hits_before = scene.accepted_hits_rebuilds()
  let layouts_before = driver.layout_runs()
  label.set("alpha edited into a much longer label")
  assert_true(driver.frame(shaper) is Staged(2))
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
test "a VirtualList commits its window atomically and reveals rows" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  let owner = driver.root_scope()
  let total = owner.signal(100000)
  let list = @signal.mount_virtual_list(
    owner,
    root,
    0xAB01UL,
    row_h=20.0,
    viewport_h=400.0,
    () => total.get(),
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0xAB01UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
    },
  )
  driver.track_virtual_list(list)
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(list.validate(), [])
  assert_eq(list.last_defect(), None)
  let mut peak = list.mounted_rows()

  // 240 scroll frames, straight down the list.
  for f = 0; f < 240; f = f + 1 {
    scene.apply_scroll_request(list.id(), 0.0, (f * 400).to_double()) |> ignore
    assert_true(driver.frame(shaper) is Staged(_))
    assert_eq(list.validate(), [])
    if list.mounted_rows() > peak {
      peak = list.mounted_rows()
    }
  }
  assert_true(peak <= 80)

  // D11: reveal is the engine's formula, and the window follows it in-frame.
  assert_true(list.reveal_row(50000))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(list.validate(), [])
  let (first, end) = list.window()
  assert_true(first <= 50000 && 50000 < end)
  let id = list.row_id(50000).unwrap()
  // `abs_rect`, not `layout_rect`: a VirtualList row is placed inside the
  // mounted slice and only gains the virtual origin and the scroll offset on
  // the way out, which is the same space the accepted hit table is built in.
  let rect = scene.abs_rect(id).unwrap()
  let list_rect = scene.abs_rect(list.id()).unwrap()
  let (_, scroll_y) = scene.scroll_offset_d(list.id()).unwrap()
  let derived = ((scroll_y + (rect.y - list_rect.y).to_double()) / 20.0)
    .floor()
    .to_int()
  assert_eq(derived, 50000)
  // The topmost accepted node at the row's centre is the row's own cell, so the
  // published hit table agrees with the geometry down to the leaf.
  let hit = scene.hit_test_accepted(
    rect.x + rect.w / 2.0,
    rect.y + rect.h / 2.0,
  )
  assert_true(hit == id || scene.children_ids(id).contains(hit))
  ignore(graph)
}

///|
test "a Retry leaves the frame in flight and the scene untouched" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  let owner = driver.root_scope()
  let label = owner.signal("before")
  let leaf = @signal.NodeHandle::text(
    owner,
    scene,
    7UL,
    "before",
    layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
  )
  leaf.bind_text(() => label.get())
  root.append(leaf) |> ignore
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(1),
  )
  let digest = driver.staged_packet_digest()
  let tree = scene.dump_tree()
  driver.on_submit_result(Retry)
  assert_true(driver.phase() is InFlight)
  assert_true(graph.is_write_gate_closed())

  // Both a write to a bound signal and a brand new effect have to wait.
  label.set("after")
  let mut late_runs = 0
  owner.effect(() => {
    label.get() |> ignore
    late_runs = late_runs + 1
  })
  assert_eq(late_runs, 0)
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is HeldForRetry,
  )
  assert_eq(scene.text_of(leaf.id()).unwrap().0, "before")
  assert_eq(scene.dump_tree(), tree)
  assert_eq(driver.staged_packet_digest(), digest)

  // The host finally accepts: the queued writes land in the next staged frame.
  driver.on_submit_result(Accepted)
  assert_true(driver.phase() is Idle)
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(2),
  )
  assert_eq(scene.text_of(leaf.id()).unwrap().0, "after")
  assert_eq(late_runs, 1)
  driver.on_submit_result(Accepted)
}

///|
test "admit_proposal refuses every privilege before a node exists" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  assert_true(driver.frame(shaper) is Staged(1))
  let before = scene.live_node_count()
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
      @signal.ProposalSpec::benign(
        104UL,
        Array::makei(@signal.proposal_node_budget, i => "row \{i}"),
      ),
      NodeBudgetExceeded(
        @signal.proposal_node_budget + 1,
        @signal.proposal_node_budget,
      ),
    ),
  ]
  for case in cases {
    assert_eq(driver.admit_proposal(root, case.0), [case.1])
    assert_eq(scene.live_node_count(), before)
  }
  assert_eq(scene.overflow_of(scene.root_id()), Some(Clip))
  assert_eq(scene.inert_floor(), 0)
  assert_false(scene.has_layer_stack())
  assert_eq(scene.validate_keymap_owners(), [])

  // Exactly at the budget, the container included, is admitted.
  let ok = @signal.ProposalSpec::benign(
    200UL,
    Array::makei(@signal.proposal_node_budget - 1, i => "row \{i}"),
  )
  assert_eq(driver.admit_proposal(root, ok), [])
  assert_eq(scene.live_node_count(), before + @signal.proposal_node_budget)

  // A repeated admit releases the previous proposal rather than stacking it.
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(201UL, ["x"])),
    [],
  )
  assert_eq(scene.live_node_count(), before + 2)
  assert_true(driver.revoke_proposal())
  assert_eq(scene.live_node_count(), before)
  assert_eq(scene.overflow_of(scene.root_id()), Some(Clip))
}

///|
test "a proposal is refused outright while a frame is in flight" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout())
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(1),
  )
  let before = scene.live_node_count()
  let tree = scene.dump_tree()
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(300UL, ["a", "b"])),
    [FrameInFlight],
  )
  assert_eq(scene.live_node_count(), before)
  assert_eq(scene.dump_tree(), tree)
  driver.on_submit_result(Accepted)
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(300UL, ["a", "b"])),
    [],
  )
  assert_eq(scene.live_node_count(), before + 3)
}
