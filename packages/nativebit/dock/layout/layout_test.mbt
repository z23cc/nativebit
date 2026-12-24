///|
fn assert_dock_rejected(
  operation : () -> @layout.DockLayout raise @layout.DockError,
  reason : String,
) -> Unit raise {
  let result = Some(operation()) catch { _ => None }
  assert_true(result is None, msg=reason)
}

///|
test "dock layout accepts empty groups, ratio endpoints, and separate ID namespaces" {
  let root : @layout.DockNode = Split(
    "outer",
    Horizontal,
    0.1,
    Tabs("left", ["outer"], Some("outer")),
    Split(
      "inner",
      Vertical,
      0.9,
      Tabs("middle", [], None),
      Tabs("right", ["left"], Some("left")),
    ),
  )
  assert_eq(@layout.DockLayout::new(root).root(), root)
}

///|
test "dock layout rejects invalid IDs and active tabs" {
  let invalid : Array[(String, @layout.DockNode)] = [
    (
      "empty split ID",
      Split("", Horizontal, 0.5, Tabs("a", [], None), Tabs("b", [], None)),
    ),
    ("empty group ID", Tabs("", [], None)),
    ("empty tab ID", Tabs("group", [""], Some(""))),
    (
      "node ID shared across split and group",
      Split("a", Horizontal, 0.5, Tabs("b", [], None), Tabs("a", [], None)),
    ),
    (
      "duplicate tab ID across groups",
      Split(
        "split",
        Horizontal,
        0.5,
        Tabs("a", ["same"], Some("same")),
        Tabs("b", ["same"], Some("same")),
      ),
    ),
    ("duplicate tab ID within group", Tabs("a", ["same", "same"], Some("same"))),
    ("active tab missing from group", Tabs("a", ["valid"], Some("missing"))),
    ("nonempty group with no active tab", Tabs("a", ["valid"], None)),
    ("empty group with active tab", Tabs("a", [], Some("missing"))),
  ]
  for (reason, root) in invalid {
    assert_dock_rejected(() => @layout.DockLayout::new(root), reason)
  }
}

///|
test "dock layout rejects nonfinite and out-of-range split ratios" {
  for ratio in [0.09, 0.91, 0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_dock_rejected(
      () => {
        @layout.DockLayout::new(
          Split(
            "split",
            Horizontal,
            ratio,
            Tabs("left", [], None),
            Tabs("right", [], None),
          ),
        )
      },
      "accepted split ratio \{ratio}",
    )
  }
}

///|
test "dock layout copies nested tab arrays on construction and snapshot access" {
  let tabs = ["one", "two"]
  let layout = @layout.DockLayout::new(
    Split(
      "split",
      Vertical,
      0.4,
      Tabs("left", [], None),
      Tabs("right", tabs, Some("one")),
    ),
  )
  tabs[0] = "changed input"
  guard layout.root() is Split(_, _, _, _, Tabs(_, snapshot, _)) else {
    fail("expected a nested tab group")
  }
  assert_eq(snapshot, ["one", "two"])
  snapshot[0] = "changed snapshot"
  assert_true(
    layout.root()
    is Split(_, _, _, _, Tabs("right", ["one", "two"], Some("one"))),
  )
  assert_true(
    layout.select("two").root()
    is Split(_, _, _, _, Tabs("right", ["one", "two"], Some("two"))),
  )
}

///|
fn dock_test_layout() -> @layout.DockLayout raise {
  @layout.DockLayout::new(
    Split(
      "split",
      Horizontal,
      0.5,
      Tabs("left", ["one", "two", "three"], Some("two")),
      Split(
        "inner",
        Vertical,
        0.75,
        Tabs("middle", ["four", "five"], Some("four")),
        Tabs("right", [], None),
      ),
    ),
  )
}

///|
test "select updates a nested group and resize clamps the requested split" {
  let original = dock_test_layout()
  let before = original.root()
  let selected = original.select("five")
  let resized = selected.resize("inner", 3.0).resize("split", -1.0)
  assert_eq(
    resized.root(),
    Split(
      "split",
      Horizontal,
      0.1,
      Tabs("left", ["one", "two", "three"], Some("two")),
      Split(
        "inner",
        Vertical,
        0.9,
        Tabs("middle", ["four", "five"], Some("five")),
        Tabs("right", [], None),
      ),
    ),
  )
  assert_eq(original.root(), before)
}

///|
test "moving tabs preserves order and chooses successor then predecessor when the active tab leaves" {
  let original = dock_test_layout()
  let moved = original.move_tab("two", "middle", 1)
  assert_true(
    moved.root()
    is Split(
      _,
      _,
      _,
      Tabs("left", ["one", "three"], Some("three")),
      Split(_, _, _, Tabs("middle", ["four", "two", "five"], Some("two")), _),
    ),
  )
  let moved_again = moved.move_tab("three", "right", 0)
  assert_true(
    moved_again.root()
    is Split(
      _,
      _,
      _,
      Tabs("left", ["one"], Some("one")),
      Split(_, _, _, _, Tabs("right", ["three"], Some("three"))),
    ),
  )
  let emptied = moved_again.move_tab("one", "right", 1)
  assert_true(
    emptied.root()
    is Split(_, _, _, _, Tabs("right", ["three", "one"], Some("one"))),
  )
  assert_true(
    original.root()
    is Split(_, _, _, Tabs("left", ["one", "two", "three"], Some("two")), _),
  )
}

///|
test "same-group moves use the index after removal and select the moved tab" {
  let original = dock_test_layout()
  let reordered = original.move_tab("one", "left", 2)
  assert_true(
    reordered.root()
    is Split(_, _, _, Tabs("left", ["two", "three", "one"], Some("one")), _),
  )
}

///|
test "moving an inactive tab keeps the source selection" {
  let original = dock_test_layout()
  let moved = original.move_tab("one", "right", 0)
  assert_true(
    moved.root()
    is Split(
      _,
      _,
      _,
      Tabs("left", ["two", "three"], Some("two")),
      Split(_, _, _, _, Tabs("right", ["one"], Some("one"))),
    ),
  )
}

///|
test "invalid dock transitions leave the layout unchanged" {
  let layout = dock_test_layout()
  let before = layout.to_json()
  assert_dock_rejected(() => layout.select("missing"), "unknown tab")
  assert_dock_rejected(() => layout.resize("missing", 0.5), "unknown split")
  assert_dock_rejected(
    () => layout.resize("left", 0.5),
    "resize targeted a group",
  )
  for ratio in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_dock_rejected(
      () => layout.resize("split", ratio),
      "nonfinite resize \{ratio}",
    )
  }
  assert_dock_rejected(
    () => layout.move_tab("missing", "left", 0),
    "unknown source tab",
  )
  assert_dock_rejected(
    () => layout.move_tab("one", "missing", 0),
    "unknown destination",
  )
  assert_dock_rejected(
    () => layout.move_tab("one", "inner", 0),
    "destination is a split",
  )
  assert_dock_rejected(
    () => layout.move_tab("one", "middle", -1),
    "negative index",
  )
  assert_dock_rejected(
    () => layout.move_tab("one", "middle", 3),
    "index past destination length",
  )
  assert_dock_rejected(
    () => layout.move_tab("one", "left", 3),
    "index past post-removal length",
  )
  assert_eq(layout.to_json(), before)
}

///|
test "dock v1 JSON restores a nested layout and saves its full state" {
  let persisted : Json = {
    "version": 1,
    "root": {
      "kind": "split",
      "id": "split",
      "axis": "horizontal",
      "ratio": 0.5,
      "first": {
        "kind": "tabs",
        "id": "left",
        "tabs": ["one", "two", "three"],
        "active": "two",
      },
      "second": {
        "kind": "split",
        "id": "inner",
        "axis": "vertical",
        "ratio": 0.75,
        "first": {
          "kind": "tabs",
          "id": "middle",
          "tabs": ["four", "five"],
          "active": "four",
        },
        "second": { "kind": "tabs", "id": "right", "tabs": [], "active": null },
      },
    },
  }
  let layout = @layout.DockLayout::from_json(persisted)
  let updated = layout.move_tab("two", "right", 0).resize("inner", 0.3)
  assert_eq(layout.root(), dock_test_layout().root())
  assert_true(layout.to_json() is { "version": Number(2.0, ..), .. })
  let restored = @layout.DockLayout::from_json(updated.to_json())
  guard restored.root()
    is Split(
      "split",
      Horizontal,
      _,
      Tabs("left", ["one", "three"], Some("three")),
      Split(
        "inner",
        Vertical,
        ratio,
        Tabs("middle", ["four", "five"], Some("four")),
        Tabs("right", ["two"], Some("two")),
      ),
    ) else {
    fail("expected the persisted move to retain tab order and active tabs")
  }
  assert_eq(ratio, 0.3)
}

///|
test "dock JSON rejects unsupported versions, malformed fields, and invalid trees" {
  let valid_root : Json = {
    "kind": "tabs",
    "id": "left",
    "tabs": ["one"],
    "active": "one",
  }
  let invalid : Array[(String, Json)] = [
    ("unsupported version", { "version": 3, "root": valid_root }),
    ("v2 missing edges", { "version": 2, "root": valid_root }),
    ("missing version", { "root": valid_root }),
    ("wrong version type", { "version": "1", "root": valid_root }),
    ("missing root", { "version": 1 }),
    (
      "unknown kind",
      { "version": 1, "root": { "kind": "panel", "id": "left" } },
    ),
    (
      "wrong tab ID type",
      {
        "version": 1,
        "root": { "kind": "tabs", "id": "left", "tabs": [1], "active": null },
      },
    ),
    (
      "unknown active tab",
      {
        "version": 1,
        "root": {
          "kind": "tabs",
          "id": "left",
          "tabs": ["one"],
          "active": "missing",
        },
      },
    ),
    (
      "duplicate IDs across decoded branches",
      {
        "version": 1,
        "root": {
          "kind": "split",
          "id": "split",
          "axis": "horizontal",
          "ratio": 0.5,
          "first": valid_root,
          "second": valid_root,
        },
      },
    ),
  ]
  for (reason, persisted) in invalid {
    assert_dock_rejected(() => @layout.DockLayout::from_json(persisted), reason)
  }
}
