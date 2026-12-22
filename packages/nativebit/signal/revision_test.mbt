///|
/// Regressions for the review round: the committed-state class, the write-gate
/// class, the disposed-object class, and the per-frame cost of a frame that
/// changes nothing.

// ------------------------------------------------- committed VirtualList state

///|
/// P0-1: a bucket left over from a longer list points past the end of a shorter
/// one. `vl_check_spec` rejects a window whose bucket span misses the mounted
/// slice, so without clamping the bucket the shrink is refused for good and the
/// engine keeps the old row count plus every ghost row it implies.
test "shrinking a scrolled list clamps the bucket instead of being refused" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let total = owner.signal(100)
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
  assert_true(list.reveal_row(99))
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(list.rendered_bucket(), 20)
  assert_eq(scene.virtual_list_state(list.id()).unwrap().1, 100)

  // 75 lands inside `(bucket * stride - overscan, bucket * stride]`, which is
  // exactly the band that used to come back as `BucketWindowMismatch`.
  total.set(75)
  assert_true(driver.frame(shaper) is Staged(3))
  assert_eq(list.last_defect(), None)
  assert_eq(scene.virtual_list_state(list.id()).unwrap().1, 75)
  assert_eq(list.validate(), [])
  assert_eq(list.row_id(99), None)
  assert_eq(list.row_id(74) is Some(_), true)
  let (first, end) = list.window()
  assert_true(first >= 0 && end <= 75 && first < end)
  assert_eq(list.mounted_rows(), end - first)
  assert_eq(graph.live_subscriptions() >= 0, true)
}

///|
/// P1-4: a window the engine refuses must cost nothing. The rows built for the
/// attempt are disposed, so no scope, no subscription and no orphan node
/// survives it.
test "a refused window commit rolls its newly built rows back" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let nodes_before = scene.live_node_count()
  let scopes_before = graph.live_scopes()
  let subs_before = graph.live_subscriptions()
  // `row_h_pt = 0.0` is rejected by `vl_check_spec` as `NonPositiveRowHeight`,
  // after this package has already built the row subtrees for the window.
  let list = @signal.mount_virtual_list(
    owner,
    root,
    0xCD02UL,
    row_h=0.0,
    viewport_h=400.0,
    () => 500,
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0xCD02UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
      // A subscription that would leak if the rollback forgot this scope.
      let s = sc.signal(row)
      cell.bind_text(() => "row \{s.get()}")
    },
  )
  assert_true(list.last_defect() is Some(NonPositiveRowHeight(_)))
  assert_eq(list.mounted_rows(), 0)
  assert_eq(list.window(), (0, 0))
  assert_eq(list.commits(), 0)
  // Only the container itself survives the attempt.
  assert_eq(scene.live_node_count(), nodes_before + 1)
  assert_eq(graph.live_scopes(), scopes_before)
  assert_eq(graph.live_subscriptions(), subs_before)
}

// ----------------------------------------------------------------- write gate

///|
/// P0-2①: `frame()` used to settle unconditionally, so calling it during a
/// `Retry` accepted the packet the host had just refused.
test "frame() does not settle a frame it did not stage" {
  let (graph, driver) = sig_driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let leaf = @signal.NodeHandle::text(
    driver.root_scope(),
    root.scene(),
    7UL,
    "x",
  )
  root.append(leaf) |> ignore
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(driver.accepted_frames(), 1)

  // Stage a second frame and have the host refuse it.
  root.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(2),
  )
  driver.on_submit_result(Retry)
  assert_true(driver.phase() is InFlight)
  let accepted_before = driver.accepted_frames()
  assert_true(driver.frame(shaper) is HeldForRetry)
  assert_true(driver.phase() is InFlight)
  assert_eq(driver.accepted_frames(), accepted_before)
  assert_true(graph.is_write_gate_closed())
}

///|
/// P0-2②: every imperative `Scene` mutator refuses while a frame is in flight,
/// so nothing outside the effect queue can tear it either.
test "imperative mutators refuse while a frame is in flight" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let list = @signal.mount_virtual_list(
    owner,
    root,
    0xEF03UL,
    row_h=20.0,
    viewport_h=400.0,
    () => 1000,
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0xEF03UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
    },
  )
  driver.track_virtual_list(list)
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(9UL, ["p"])),
    [],
  )
  assert_true(driver.frame(shaper) is Staged(1))
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(2),
  )
  driver.on_submit_result(Retry)
  assert_true(graph.is_write_gate_closed())
  // The host scrolled the list it is holding, so a bucket is owed. Converging it
  // now would move rows inside a packet that has already been encoded.
  assert_true(scene.reveal_virtual_list_row(list.id(), 900))
  assert_true(scene.virtual_list_needs_bucket(list.id()) is Some(_))
  let tree = scene.dump_tree()
  let nodes = scene.live_node_count()
  let bucket = list.rendered_bucket()
  let spare = @signal.NodeHandle::text(owner, scene, 77UL, "spare")

  assert_false(driver.revoke_proposal())
  assert_true(driver.has_proposal())
  assert_false(root.append(spare))
  // A layout that really differs: `set_layout` answers `false` for an unchanged
  // one on its own, which would hide the gate rather than exercise it.
  assert_false(
    root.write_layout(
      @engine.LayoutStyle::default().with_w(Pt(321.0)).with_h(Pt(654.0)),
    ),
  )
  assert_false(list.reveal_row(500))
  assert_eq(list.converge(), 0)
  assert_eq(list.rendered_bucket(), bucket)
  assert_false(list.set_viewport_h(600.0))
  assert_true(driver.mount_root(2UL) is None)
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(10UL, ["q"])),
    [FrameInFlight],
  )
  // A detached allocation is allowed — nothing reaches the tree until a guarded
  // attach — so the submitted tree is byte-identical either way.
  assert_eq(scene.dump_tree(), tree)

  driver.on_submit_result(Accepted)
  assert_false(graph.is_write_gate_closed())
  assert_true(list.converge() > 0)
  assert_true(list.rendered_bucket() != bucket)
  assert_true(root.append(spare))
  assert_true(scene.live_node_count() > nodes)
}

///|
/// A cleanup cannot simply be refused — that leaks the node — so it is deferred
/// and drained at the top of the next open frame.
test "teardown during a frame in flight is deferred, not dropped" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let branch = owner.child()
  let leaf = @signal.NodeHandle::text(branch, scene, 21UL, "doomed")
  root.append(leaf) |> ignore
  assert_true(driver.frame(shaper) is Staged(1))
  let nodes = scene.live_node_count()
  scene.mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(2),
  )
  driver.on_submit_result(Retry)

  branch.dispose()
  // The node is still in the tree the host is holding, but the removal is owed.
  assert_true(scene.is_valid(leaf.id()))
  assert_eq(graph.deferred_cleanups(), 1)
  assert_eq(scene.live_node_count(), nodes)

  driver.on_submit_result(Accepted)
  assert_true(driver.frame(shaper) is Staged(3))
  assert_eq(graph.deferred_cleanups(), 0)
  assert_false(scene.is_valid(leaf.id()))
  assert_eq(scene.live_node_count(), nodes - 1)
}

// ------------------------------------------------------- cost of an idle frame

///|
/// P1-1: a frame that settles to nothing is not encoded and does not go in
/// flight, so an idle application stops paying for `encode`, the whole-tree
/// trap walk and a packet hash.
test "a frame that changes nothing is skipped instead of encoded" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let label = owner.signal("a")
  let leaf = @signal.NodeHandle::text(
    owner,
    scene,
    7UL,
    "a",
    layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
  )
  leaf.bind_text(() => label.get())
  root.append(leaf) |> ignore
  assert_true(driver.frame(shaper) is Staged(1))
  let digest = driver.staged_packet_digest()
  let len = driver.staged_packet_len()

  // Nothing written, nothing converged, nothing dirty.
  assert_true(driver.frame(shaper) is Unchanged)
  assert_eq(driver.staged_frames(), 1)
  assert_eq(driver.unchanged_frames(), 1)
  assert_true(driver.phase() is Idle)
  // The packet the host already holds is still the staged one.
  assert_eq(driver.staged_packet_digest(), digest)
  assert_eq(driver.staged_packet_len(), len)

  // A real write stages again.
  label.set("b")
  assert_true(driver.frame(shaper) is Staged(2))
  assert_true(driver.staged_packet_digest() != digest)
  assert_eq(scene.text_of(leaf.id()).unwrap().0, "b")

  // So does a change to an encode input that carries no dirty bit.
  assert_true(driver.frame(shaper) is Unchanged)
  assert_true(driver.frame(shaper, scale=2.0) is Staged(3))
  assert_true(
    driver.frame(shaper, scale=2.0, clear_color=@nb.Color::rgb(9, 9, 9))
    is Staged(4),
  )
}

///|
/// Gating the focus settle must not cost a restore. Unmounting a `scope_restore`
/// scope queues the target it saved, and only `settle_focus_scopes` hands focus
/// back, so a `show_in` that drops a dialog must still return focus to its
/// opener on the frame that drops it.
test "gating the focus settle still restores focus on unmount" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver
    .mount_root(
      1UL,
      layout=sig_root_layout(),
      focus_scope_flags=@engine.scope_autofocus,
    )
    .unwrap()
  let owner = driver.root_scope()
  let show = owner.signal(false)
  let branch_ids : Array[@engine.StableId] = []
  @signal.show_in(owner, root, () => show.get(), sc => {
    let n = @signal.NodeHandle::box(
      sc,
      scene,
      31UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(20.0)),
    )
    scene.set_control_flags(n.id(), @engine.ctrl_focusable) |> ignore
    scene.set_action(n.id(), 0, 0) |> ignore
    // Saves whoever holds focus right now and autofocuses into the branch.
    scene.set_focus_scope(
      n.id(),
      @engine.scope_restore | @engine.scope_autofocus,
    )
    |> ignore
    branch_ids.push(n.id())
    n
  })
  let keeper = @signal.NodeHandle::box(
    owner,
    scene,
    32UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(20.0)),
  )
  scene.set_control_flags(keeper.id(), @engine.ctrl_focusable) |> ignore
  scene.set_action(keeper.id(), 0, 1) |> ignore
  root.append(keeper) |> ignore
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(scene.focused_id(), keeper.id())

  // Open the branch: its own autofocus takes focus off `keeper`.
  show.set(true)
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(scene.focused_id(), branch_ids[0])

  // Close it again. The restore target is queued by the unmount, so focus comes
  // back only if the gated settle still runs on this frame.
  show.set(false)
  assert_true(driver.frame(shaper) is Staged(3))
  assert_eq(scene.focused_id(), keeper.id())
  assert_true(scene.is_valid(scene.focused_id()))
  assert_eq(graph.live_scopes() >= 1, true)
}

// ------------------------------------------------------------- graph internals

///|
/// P1-2: a `batch` inside an effect used to start a second drain, which ran
/// nodes out of creation order and reset the 64-round budget.
test "a batch inside an effect does not start a nested drain" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let trigger = owner.signal(0)
  let inner = owner.signal(0)
  let order : Array[String] = []
  // Created first, so owner-first ordering must run it first on every drain.
  owner.effect(() => {
    trigger.get() |> ignore
    order.push("owner")
    graph.batch(() => inner.set(inner.peek() + 1))
  })
  owner.effect(() => {
    inner.get() |> ignore
    order.push("child")
  })
  order.clear()
  trigger.set(1)
  graph.flush() |> ignore
  assert_eq(order, ["owner", "child"])

  // A cycle through `batch` stays inside the round budget instead of spinning.
  let ping = owner.signal(0)
  let mut runs = 0
  owner.effect(() => {
    ping.get() |> ignore
    runs = runs + 1
    if runs < 500 {
      graph.batch(() => ping.set(ping.peek() + 1))
    }
  })
  graph.flush() |> ignore
  assert_true(runs <= 130)
  owner.dispose()
  assert_eq(graph.live_subscriptions(), 0)
}

///|
/// P1-3①: `Check` is resolved by asking each source to settle, so two memos
/// that end up subscribed to each other re-enter the same walk forever.
///
/// The cycle is reachable because a recompute reads through the other memo
/// while that one is itself mid-recompute: `execute` has already set the node
/// `Clean`, so the inner read is answered from the cache and both edges survive.
/// `phase` builds the two halves one at a time, then `s` repaints both `Check`
/// without making either `Dirty` — `s % 2` is 1 for both 1 and 3, so the shared
/// upstream settles to its old value and nobody is forced to run.
test "mutually referring memos do not recurse forever" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let s = owner.signal(1)
  let phase = owner.signal(0)
  let shared : @signal.Memo[Int32] = owner.memo(() => s.get() % 2)
  let later : Array[@signal.Memo[Int32]] = []
  // The cross reads are weighted zero so the cycle's values converge: the
  // subject here is the `Check` walk, not a diverging graph.
  let a : @signal.Memo[Int32] = owner.memo(() => {
    shared.get() + (if phase.get() >= 2 { later[0].get() * 0 } else { 0 })
  })
  let b : @signal.Memo[Int32] = owner.memo(() => {
    shared.get() + (if phase.get() >= 1 { a.get() * 0 } else { 0 })
  })
  later.push(b)
  let seen : Array[Int32] = []
  owner.effect(() => seen.push(a.get() * 10 + b.get()))
  assert_eq(seen, [11])

  // b subscribes to a.
  phase.set(1)
  graph.flush() |> ignore

  // a subscribes to b while b is recomputing: now a -> b -> a is a real cycle.
  phase.set(2)
  graph.flush() |> ignore
  assert_eq(a.get(), 1)
  assert_eq(b.get(), 1)

  // A shared upstream that settles back to its old value leaves both halves
  // `Check` and neither `Dirty`, which is the walk that used to never end.
  s.set(3)
  graph.flush() |> ignore
  assert_eq(a.get(), 1)
  assert_eq(b.get(), 1)
  assert_eq(seen, [11])
  owner.dispose()
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(graph.live_scopes(), 0)
}

///|
/// P1-3②: a memo torn down before it was ever read has no cached value and no
/// live node to make one. Reading it must answer, not abort.
test "a memo disposed before its first read still answers" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let branch = owner.child()
  let source = branch.signal(6)
  let derived : @signal.Memo[Int32] = branch.memo(() => source.peek() * 7)
  assert_eq(derived.computations(), 0)
  branch.dispose()
  assert_eq(derived.peek(), 42)
  assert_eq(derived.get(), 42)
  assert_eq(graph.live_subscriptions(), 0)
  owner.dispose()
  assert_eq(graph.live_scopes(), 0)
}

///|
/// P1-3③: nothing created on, or torn down by, a disposed scope may hold a
/// subscription nobody is left to release.
test "a disposed scope takes no subscriptions with it" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let source = owner.signal(1)
  let dead = owner.child()
  dead.dispose()
  // Registered on an already disposed scope: must not join the graph.
  let orphan : @signal.Memo[Int32] = dead.memo(() => source.get() + 1)
  dead.effect(() => source.get() |> ignore)
  assert_eq(orphan.peek(), 2)
  assert_eq(source.subscriber_count(), 0)
  assert_eq(graph.live_subscriptions(), 0)

  // An effect that disposes its own scope mid-body leaves nothing behind, and
  // the reads it takes afterwards join nothing either.
  let selfish = owner.child()
  selfish.effect(() => {
    source.get() |> ignore
    selfish.dispose()
    source.get() |> ignore
  })
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(source.subscriber_count(), 0)
  owner.dispose()
  assert_eq(graph.live_scopes(), 0)
}

// ----------------------------------------------------- parents, slots and lists

///|
/// P1-5: a proposal validates its parent before releasing the one in place.
test "admit_proposal refuses a bad parent without disturbing the live one" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(
    driver.admit_proposal(root, @signal.ProposalSpec::benign(1UL, ["live"])),
    [],
  )
  let installed = scene.dump_tree()
  let nodes = scene.live_node_count()
  let scopes = graph.live_scopes()

  // A dead parent.
  let doomed_scope = owner.child()
  let doomed = @signal.NodeHandle::box(doomed_scope, scene, 44UL)
  doomed_scope.dispose()
  assert_eq(
    driver.admit_proposal(doomed, @signal.ProposalSpec::benign(2UL, ["x"])),
    [InvalidParent],
  )
  // A parent from another `Scene`. Its own graph, so this assertion is about
  // the proposal's scopes and not about the second driver owning a root.
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  let foreign = other.mount_root(1UL, layout=sig_root_layout()).unwrap()
  assert_eq(
    driver.admit_proposal(foreign, @signal.ProposalSpec::benign(3UL, ["x"])),
    [InvalidParent],
  )
  assert_eq(scene.dump_tree(), installed)
  assert_eq(scene.live_node_count(), nodes)
  assert_eq(graph.live_scopes(), scopes)
  assert_true(driver.has_proposal())
}

///|
/// P1-5: moving a proposal to another parent has to empty the region it left.
/// The old parent's child list is already committed, so a slot still naming the
/// released container would hold a dead id until that parent next writes.
test "a proposal moved to another parent leaves no stale id behind" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let host_a = @signal.NodeHandle::box(owner, scene, 51UL)
  let host_b = @signal.NodeHandle::box(owner, scene, 52UL)
  root.append(host_a) |> ignore
  root.append(host_b) |> ignore
  assert_true(driver.frame(shaper) is Staged(1))

  assert_eq(
    driver.admit_proposal(host_a, @signal.ProposalSpec::benign(60UL, ["a"])),
    [],
  )
  assert_eq(scene.children_ids(host_a.id()).length(), 1)
  assert_eq(scene.children_ids(host_b.id()).length(), 0)

  assert_eq(
    driver.admit_proposal(host_b, @signal.ProposalSpec::benign(61UL, ["b"])),
    [],
  )
  assert_eq(scene.children_ids(host_a.id()), [])
  assert_eq(scene.children_ids(host_b.id()).length(), 1)
  for id in scene.children_ids(host_b.id()) {
    assert_true(scene.is_valid(id))
  }
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(scene.children_ids(host_a.id()), [])

  // The region the proposal left must also be gone from the parent's own slot
  // registry, not merely filtered out of the engine's child list: the next write
  // to `host_a` recommits every region it holds.
  let later = @signal.NodeHandle::text(owner, scene, 53UL, "later")
  assert_true(host_a.append(later))
  assert_eq(scene.children_ids(host_a.id()), [later.id()])
}

///|
/// P1-5: `append` refuses a child from another `Scene` or a dead node.
test "append refuses a foreign or dead node" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  let foreign = @signal.NodeHandle::text(
    other.root_scope(),
    other.scene(),
    5UL,
    "f",
  )
  assert_false(root.append(foreign))
  assert_eq(scene.children_ids(root.id()).length(), 0)
  let dead_scope = owner.child()
  let dead = @signal.NodeHandle::text(dead_scope, scene, 6UL, "d")
  dead_scope.dispose()
  assert_false(root.append(dead))
  assert_eq(scene.children_ids(root.id()).length(), 0)
  let good = @signal.NodeHandle::text(owner, scene, 7UL, "g")
  assert_true(root.append(good))
  assert_eq(scene.children_ids(root.id()), [good.id()])
}

///|
/// P1-6: a `VirtualList` container's children and height belong to its handle.
test "a VirtualList container refuses outside structure and layout writes" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(800.0)),
    )
    .unwrap()
  let owner = driver.root_scope()
  let list = @signal.mount_virtual_list(
    owner,
    root,
    0x1234UL,
    row_h=20.0,
    viewport_h=200.0,
    () => 1000,
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0x1234UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
    },
  )
  driver.track_virtual_list(list)
  assert_true(driver.frame(shaper) is Staged(1))
  assert_true(list.node().is_virtual_list())
  let rows_before = list.mounted_rows()
  let intruder = @signal.NodeHandle::text(owner, scene, 99UL, "intruder")

  assert_false(list.node().append(intruder))
  assert_false(list.node().write_layout(@engine.LayoutStyle::default()))
  @signal.show_in(owner, list.node(), () => true, sc => {
    @signal.NodeHandle::text(sc, scene, 98UL, "sneaky")
  })
  assert_eq(list.mounted_rows(), rows_before)
  assert_eq(list.validate(), [])

  // The handle is the one writer that may grow it, and the window follows.
  assert_true(list.set_viewport_h(600.0))
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(list.validate(), [])
  assert_true(list.mounted_rows() > rows_before)
  let (first, end) = list.window()
  assert_true(end - first == list.mounted_rows())
}

///|
/// P1-6: a list whose scope is gone must not keep being converged.
test "a disposed VirtualList unregisters itself from the driver" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let holder = owner.child()
  let list = @signal.mount_virtual_list(
    holder,
    root,
    0x4321UL,
    row_h=20.0,
    viewport_h=400.0,
    () => 300,
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0x4321UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
    },
  )
  driver.track_virtual_list(list)
  // Registering twice must not converge it twice.
  driver.track_virtual_list(list)
  assert_eq(driver.tracked_virtual_lists(), 1)
  assert_true(driver.frame(shaper) is Staged(1))
  holder.dispose()
  assert_eq(driver.tracked_virtual_lists(), 0)
  assert_true(driver.frame(shaper) is Staged(2))
}

///|
/// P1-7: recomputing the same key order is not a structural change, and must
/// not empty the measurement cache or rebuild the accepted tables.
test "an unchanged key order does not reach replace_children" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let keys = owner.signal([1UL, 2UL, 3UL])
  let tick = owner.signal(0)
  @signal.for_each_in(
    owner,
    root,
    () => {
      tick.get() |> ignore
      keys.get()
    },
    (sc, k) => {
      @signal.NodeHandle::text(
        sc,
        scene,
        k,
        "row \{k}",
        layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
      )
    },
  )
  assert_true(driver.frame(shaper) is Staged(1))
  let children = scene.children_ids(root.id())
  assert_eq(children.length(), 3)
  let layouts = driver.layout_runs()
  let hits = scene.accepted_hits_rebuilds()
  let keymaps = scene.accepted_keymap_rebuilds()

  // Re-run the control flow effect with an identical key order.
  tick.set(1)
  assert_eq(graph.flush(), 1)
  assert_eq(scene.children_ids(root.id()), children)
  assert_eq(driver.layout_runs(), layouts)
  assert_eq(scene.accepted_hits_rebuilds(), hits)
  assert_eq(scene.accepted_keymap_rebuilds(), keymaps)
  // And the frame it produces has nothing to show.
  assert_true(driver.frame(shaper) is Unchanged)
  assert_eq(scene.accepted_hits_rebuilds(), hits)
}
