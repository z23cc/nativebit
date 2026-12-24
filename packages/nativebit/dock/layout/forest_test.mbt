///|
test "same group split, no-op and last tab out of a closed dock" {
  let a = @layout.DockLayout::new(Tabs("home", ["a", "b"], Some("b")))
  assert_eq(a.drop_tab("a", Join("home")).to_json(), a.to_json())
  assert_eq(a.drop_tab("a", At("home", 0)).to_json(), a.to_json())
  let b = a.drop_tab("a", Beside("home", Vertical, true))
  assert_true(
    b.root()
    is Split(_, Vertical, 0.5, Tabs(_, ["a"], _), Tabs("home", ["b"], _)),
  )
  assert_eq(
    b.drop_tab("b", Beside("home", Horizontal, false)).to_json(),
    b.to_json(),
  )
  let c = b.drop_tab("a", ToEdge(Left)).set_edge(Left, size=137, open=false)
  assert_true(c.edge(Left) is Some({ size: 137.0, open: false, .. }))
  assert_true(
    c.drop_tab("a", ToEdge(Left)).edge(Left)
    is Some({ size: 137.0, open: true, .. }),
  )
  assert_true(c.drop_tab("a", Join("home")).edge(Left) is None)
  assert_eq(c.close("a").root(), Tabs("home", ["b"], Some("b")))
  for size in [0.0, 95.99, 1.0 / 0.0, 0.0 / 0.0, 1000001.0] {
    assert_dock_rejected(() => c.set_edge(Left, size~), "bad size")
  }
  let root : Json = {
    "kind": "tabs",
    "id": "home",
    "tabs": ["a"],
    "active": "a",
  }
  assert_eq(
    @layout.DockLayout::from_json({ "version": 1, "root": root }).root(),
    Tabs("home", ["a"], Some("a")),
  )
  for
    item in [
      ({ "root": root, "open": true, "size": 128 } : Json),
      { "root": root, "open": 1, "size": 128 },
      Json::number(2),
    ] {
    assert_dock_rejected(
      () => {
        @layout.DockLayout::from_json({
          "version": 2,
          "root": root,
          "left": item,
          "right": null,
          "bottom": null,
        })
      },
      "bad edge",
    )
  }
}

///|
fn check_node(
  t : @layout.DockNode,
  groups : Array[String],
  tabs : Set[String],
  splits : Array[String],
) -> Unit raise {
  match t {
    Tabs(g, ids, active) => {
      groups.push(g)
      assert_true(ids.length() > 0 && active is Some(a) && ids.contains(a))
      for id in ids {
        assert_false(tabs.contains(id))
        tabs.insert(id)
      }
    }
    Split(id, _, v, a, b) => {
      splits.push(id)
      assert_true(v >= 0.1 && v <= 0.9)
      check_node(a, groups, tabs, splits)
      check_node(b, groups, tabs, splits)
    }
  }
}

///|
test "100 panels survive 2000 random placements and JSON round trips" {
  let ids = Array::makei(100, i => i.to_string())
  let mut layout = @layout.DockLayout::new(Tabs("home", ids, Some("0")))
  let mut seed = 19U
  let pick = (n : Int32) => {
    seed = seed * 1664525U + 1013904223U
    (seed >> 8).reinterpret_as_int() % n
  }
  let edges : Array[@layout.Edge] = [Left, Right, Bottom]
  for _ in 0..<2000 {
    let groups = []
    let tabs = Set([])
    let splits = []
    check_node(layout.root(), groups, tabs, splits)
    for k in edges {
      if layout.edge(k) is Some(v) {
        check_node(v.root, groups, tabs, splits)
      }
    }
    assert_true(tabs.length() == 100 && ids.iter().all(id => tabs.contains(id)))
    let tab = ids[pick(100)]
    let g = groups[pick(groups.length())]
    layout = match pick(7) {
      0 if groups.length() < 16 =>
        layout.drop_tab(
          tab,
          Beside(
            g,
            if pick(2) == 0 {
              Horizontal
            } else {
              Vertical
            },
            pick(2) == 0,
          ),
        )
      1 => layout.drop_tab(tab, ToEdge(edges[pick(3)]))
      2 => layout.drop_tab(tab, At(g, 0))
      3 if !splits.is_empty() =>
        layout.resize(
          splits[pick(splits.length())],
          pick(200).to_double() / 100.0,
        )
      4 => layout.select(tab)
      _ => layout.drop_tab(tab, Join(g))
    }
    let json = layout.to_json()
    layout = @layout.DockLayout::from_json(json)
    assert_eq(json, layout.to_json())
  }
}

///|
test "the 32-level limit applies to drops and every decoded edge" {
  let mut tree : @layout.DockNode = Tabs("base", ["a", "b"], Some("a"))
  for i in 0..<31 {
    tree = Split(
      "s\{i}",
      Vertical,
      0.5,
      tree,
      Tabs("g\{i}", ["t\{i}"], Some("t\{i}")),
    )
  }
  let layout = @layout.DockLayout::new(tree)
  assert_dock_rejected(
    () => layout.drop_tab("a", Beside("base", Horizontal, false)),
    "too deep",
  )
  guard layout.to_json() is { "root": root, .. } else { fail("missing root") }
  let leaf : Json = {
    "kind": "tabs",
    "id": "other",
    "tabs": ["x"],
    "active": "x",
  }
  let extra : Json = {
    "kind": "tabs",
    "id": "edge",
    "tabs": ["z"],
    "active": "z",
  }
  let deeper : Json = {
    "kind": "split",
    "id": "split",
    "axis": "vertical",
    "ratio": 0.5,
    "first": root,
    "second": extra,
  }
  assert_dock_rejected(
    () => {
      @layout.DockLayout::from_json({
        "version": 2,
        "root": leaf,
        "left": null,
        "right": null,
        "bottom": { "root": deeper, "open": false, "size": 96 },
      })
    },
    "deep closed edge",
  )
}
