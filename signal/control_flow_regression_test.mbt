///|
test "nested show and keyed builds leave text dependencies to their bindings" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL).unwrap()
  let owner = driver.root_scope()
  let shown = owner.signal(true)
  let keys = owner.signal([20UL])
  let outer_text = owner.signal("outer")
  let row_text = owner.signal("row")
  let inner_text = owner.signal("inner")
  let mut checks = (0, 0, 0)
  @signal.show_in(
    owner,
    root,
    () => {
      checks = (checks.0 + 1, checks.1, checks.2)
      shown.get()
    },
    branch => {
      let parent = @signal.NodeHandle::box(branch, scene, 10UL)
      let label = @signal.NodeHandle::text(
        branch,
        scene,
        11UL,
        outer_text.get(),
      )
      label.bind_text(() => outer_text.get())
      parent.append(label) |> ignore
      @signal.for_each_in(
        branch,
        parent,
        () => {
          checks = (checks.0, checks.1 + 1, checks.2)
          keys.get()
        },
        (row_scope, key) => {
          let row = @signal.NodeHandle::box(row_scope, scene, key)
          let label = @signal.NodeHandle::text(
            row_scope,
            scene,
            21UL,
            row_text.get(),
          )
          label.bind_text(() => row_text.get())
          row.append(label) |> ignore
          @signal.show_in(
            row_scope,
            row,
            () => {
              checks = (checks.0, checks.1, checks.2 + 1)
              shown.get()
            },
            inner => {
              let node = @signal.NodeHandle::text(
                inner,
                scene,
                30UL,
                inner_text.get(),
              )
              node.bind_text(() => inner_text.get())
              node
            },
          )
          row
        },
      )
      parent
    },
  )
  let branch = scene.children_ids(root.id())[0]
  let branch_children = scene.children_ids(branch)
  let row_children = scene.children_ids(branch_children[1])
  assert_eq(checks, (1, 1, 1))
  let before = graph.total_effect_runs()
  outer_text.set("outer changed")
  row_text.set("row changed")
  inner_text.set("inner changed")
  assert_eq(graph.pending_effects(), 3)
  assert_eq(graph.flush(), 3)
  assert_eq(graph.total_effect_runs(), before + 3)
  assert_eq(checks, (1, 1, 1))
  assert_eq(scene.text_of(branch_children[0]).unwrap().0, "outer changed")
  assert_eq(scene.text_of(row_children[0]).unwrap().0, "row changed")
  assert_eq(scene.text_of(row_children[1]).unwrap().0, "inner changed")
}

///|
fn live_counts(
  graph : @signal.Graph,
  scene : @engine.Scene,
) -> (Int32, Int32, Int32) {
  (graph.live_scopes(), graph.live_subscriptions(), scene.live_node_count())
}

///|
test "keyed and nested control flow recover all resources after every teardown" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL).unwrap()
  let owner = driver.root_scope()
  let shown = owner.signal(false)
  let keys : @signal.Signal[Array[UInt64]] = owner.signal([])
  let text = owner.signal("bound")
  @signal.for_each_in(owner, root, () => keys.get(), (sc, key) => {
    let leaf = @signal.NodeHandle::text(sc, scene, key, "")
    leaf.bind_text(() => text.get())
    leaf
  })
  @signal.show_in(owner, root, () => shown.get(), branch => {
    let parent = @signal.NodeHandle::box(branch, scene, 30UL)
    @signal.for_each_in(branch, parent, () => keys.get(), (row_scope, key) => {
      let row = @signal.NodeHandle::box(row_scope, scene, key + 100UL)
      @signal.show_in(row_scope, row, () => shown.get(), inner => {
        let leaf = @signal.NodeHandle::text(inner, scene, key + 200UL, "")
        leaf.bind_text(() => text.get())
        leaf
      })
      row
    })
    parent
  })
  let baseline = live_counts(graph, scene)
  for _ in 0..<100 {
    keys.set([10UL, 11UL, 12UL])
    graph.flush() |> ignore
    let keyed = live_counts(graph, scene)
    assert_eq(keyed, (baseline.0 + 3, baseline.1 + 3, baseline.2 + 3))

    shown.set(true)
    graph.flush() |> ignore
    let outer = scene.children_ids(root.id())[3]
    let nested = scene.children_ids(outer)
    assert_eq(nested.length(), 3)
    for row in nested {
      let leaf = scene.children_ids(row)[0]
      assert_eq(scene.text_of(leaf).unwrap().0, "bound")
    }
    assert_eq(
      live_counts(graph, scene),
      (keyed.0 + 7, keyed.1 + 7, keyed.2 + 7),
    )
    shown.set(false)
    graph.flush() |> ignore
    assert_eq(live_counts(graph, scene), keyed)
    assert_false(scene.is_valid(outer))

    keys.set([])
    graph.flush() |> ignore
    assert_eq(live_counts(graph, scene), baseline)
    assert_eq(scene.children_ids(root.id()), [])
  }
}

///|
test "adjacent show regions keep their positions through interleaved toggles" {
  let (graph, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL).unwrap()
  let owner = driver.root_scope()
  let head = @signal.NodeHandle::text(owner, scene, 10UL, "head")
  assert_true(root.append(head))
  let first = owner.signal(false)
  let second = owner.signal(false)
  let third = owner.signal(false)
  @signal.show_in(owner, root, () => first.get(), sc => {
    @signal.NodeHandle::text(sc, scene, 20UL, "first")
  })
  @signal.show_in(owner, root, () => second.get(), sc => {
    @signal.NodeHandle::text(sc, scene, 30UL, "second")
  })
  @signal.show_in(owner, root, () => third.get(), sc => {
    @signal.NodeHandle::text(sc, scene, 40UL, "third")
  })
  let tail = @signal.NodeHandle::text(owner, scene, 50UL, "tail")
  assert_true(root.append(tail))
  let baseline = live_counts(graph, scene)
  for round in 0..<100 {
    let first_on = round % 2 == 0
    let second_on = round % 3 == 0
    let third_on = round % 5 == 0
    graph.batch(() => {
      third.set(third_on)
      second.set(second_on)
      first.set(first_on)
    })
    let children = scene.children_ids(root.id())
    assert_eq(children[0], head.id())
    assert_eq(children[children.length() - 1], tail.id())
    let actual = children.map(id => scene.text_of(id).unwrap().0)
    let expected = ["head"]
    if first_on {
      expected.push("first")
    }
    if second_on {
      expected.push("second")
    }
    if third_on {
      expected.push("third")
    }
    expected.push("tail")
    assert_eq(actual, expected)
  }
  graph.batch(() => {
    first.set(false)
    second.set(false)
    third.set(false)
  })
  assert_eq(scene.children_ids(root.id()), [head.id(), tail.id()])
  assert_eq(live_counts(graph, scene), baseline)
}
