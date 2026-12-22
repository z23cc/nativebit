///|
fn entry(name : String, kind : @filetree.Kind) -> @filetree.Entry {
  { name, kind, }
}

///|
fn finish_listing(
  tree : @filetree.Tree,
  path : String,
  entries : Array[@filetree.Entry],
) -> Unit raise {
  guard tree.next_scan() is Some(scan) else {
    fail("expected queued scan for \{path}")
  }
  assert_eq(scan.path, path)
  assert_true(
    tree.complete(scan, Ok({ entries, truncated: false, watch_error: None, })),
  )
}

///|
fn visible_paths(tree : @filetree.Tree) -> Array[String] {
  tree.rows().map(row => row.path)
}

///|
test "tree serializes directory scans and ignores a completion from before reopen" {
  let tree = @filetree.Tree::new()
  finish_listing(tree, "", [entry("a", Directory), entry("b", Directory)])
  assert_true(tree.toggle("a"))
  assert_true(tree.toggle("b"))
  guard tree.next_scan() is Some(stale) else { fail("expected scan for a") }
  assert_eq(stale.path, "a")
  assert_true(tree.next_scan() is None)

  assert_true(tree.toggle("a"))
  assert_true(tree.toggle("a"))
  assert_true(tree.next_scan() is None)
  let obsolete : @filetree.Listing = {
    entries: [entry("obsolete", File)],
    truncated: false,
    watch_error: None,
  }
  assert_false(tree.complete(stale, Ok(obsolete)))
  assert_false(visible_paths(tree).contains("a/obsolete"))
  finish_listing(tree, "b", [entry("sibling", File)])

  guard tree.next_scan() is Some(fresh) else {
    fail("expected fresh scan for a")
  }
  assert_eq(fresh.path, "a")
  assert_not_eq(fresh.folder_id, stale.folder_id)
  assert_false(tree.complete(stale, Ok(obsolete)))
  assert_true(
    tree.complete(
      fresh,
      Ok({
        entries: [entry("current", File)],
        truncated: false,
        watch_error: None,
      }),
    ),
  )
  assert_true(visible_paths(tree).contains("a/current"))
  assert_true(visible_paths(tree).contains("b/sibling"))
  assert_false(visible_paths(tree).contains("a/obsolete"))
  assert_true(tree.next_scan() is None)
}

///|
test "refresh preserves valid expansions and selection while pruning removed and changed directories" {
  let tree = @filetree.Tree::new()
  finish_listing(tree, "", [
    entry("changed", Directory),
    entry("removed", Directory),
    entry("stable", Directory),
  ])
  for path in ["changed", "removed", "stable"] {
    assert_true(tree.toggle(path))
    finish_listing(tree, path, [entry("nested", Directory)])
    let nested = "\{path}/nested"
    assert_true(tree.toggle(nested))
    finish_listing(tree, nested, [entry("leaf", File)])
  }
  assert_true(tree.select("stable/nested/leaf"))
  let stable = tree.folder_id("stable")
  let stable_nested = tree.folder_id("stable/nested")
  assert_true(tree.refresh(""))
  finish_listing(tree, "", [
    entry("changed", File),
    entry("new", Directory),
    entry("stable", Directory),
  ])

  assert_eq(tree.selected(), Some("stable/nested/leaf"))
  let paths = visible_paths(tree)
  assert_true(paths.contains("stable/nested/leaf"))
  assert_true(paths.contains("changed"))
  assert_false(paths.contains("changed/nested"))
  assert_false(paths.contains("removed"))
  assert_false(paths.contains("removed/nested"))
  assert_true(stable is Some(_))
  assert_true(stable_nested is Some(_))
  assert_eq(tree.folder_id("stable"), stable)
  assert_eq(tree.folder_id("stable/nested"), stable_nested)
  for path in ["changed", "changed/nested", "removed", "removed/nested"] {
    assert_true(tree.folder_id(path) is None)
  }
  assert_false(tree.toggle("changed"))
  assert_false(tree.refresh("removed/nested"))
}

///|
test "refresh clears selection when the selected descendant disappears" {
  let tree = @filetree.Tree::new()
  finish_listing(tree, "", [entry("folder", Directory)])
  assert_true(tree.toggle("folder"))
  finish_listing(tree, "folder", [entry("old", File)])
  assert_true(tree.select("folder/old"))

  assert_true(tree.refresh("folder"))
  finish_listing(tree, "folder", [entry("new", File)])
  assert_true(tree.selected() is None)
  assert_false(tree.select("folder/old"))
  assert_true(tree.select("folder/new"))
  assert_eq(tree.selected(), Some("folder/new"))
}

///|
test "tree counts the root toward the sixteen-folder limit and permits reopening after collapse" {
  let tree = @filetree.Tree::new()
  let folders = Array::makei(16, index => entry("folder-\{index}", Directory))
  finish_listing(tree, "", folders)
  for index in 0..<15 {
    let path = "folder-\{index}"
    assert_true(tree.toggle(path))
    finish_listing(tree, path, [])
  }
  assert_eq(tree.rows().filter(row => row.folder is Some(_)).length(), 16)
  assert_false(tree.toggle("folder-15"))
  assert_true(tree.next_scan() is None)

  assert_true(tree.toggle("folder-0"))
  assert_true(tree.toggle("folder-15"))
  finish_listing(tree, "folder-15", [])
  assert_eq(tree.rows().filter(row => row.folder is Some(_)).length(), 16)
  assert_true(tree.folder_id("folder-0") is None)
  assert_true(tree.folder_id("folder-15") is Some(_))
}

///|
test "tree marks an oversized listing as truncated and retains its watch error" {
  let tree = @filetree.Tree::new()
  guard tree.next_scan() is Some(scan) else { fail("expected root scan") }
  assert_true(
    tree.complete(
      scan,
      Ok({
        entries: Array::makei(260, index => entry("file-\{index}", File)),
        truncated: false,
        watch_error: Some("watch unavailable"),
      }),
    ),
  )
  let rows = tree.rows()
  assert_eq(rows.filter(row => row.kind is File).length(), 256)
  assert_true(
    rows.any(row => {
      row.path == "" &&
      row.folder
      is Some(Ready(truncated=true, watch_error=Some("watch unavailable")))
    }),
  )
}

///|
test "refresh during an active scan queues only one retry and a failed scan can recover" {
  let tree = @filetree.Tree::new()
  guard tree.next_scan() is Some(scan) else { fail("expected root scan") }
  assert_true(tree.refresh(""))
  assert_false(tree.refresh(""))
  assert_true(tree.next_scan() is None)

  assert_true(tree.complete(scan, Err("directory unavailable")))
  assert_true(
    tree
    .rows()
    .any(row => {
      row.path == "" && row.folder is Some(Failed("directory unavailable"))
    }),
  )
  finish_listing(tree, "", [entry("recovered", File)])
  assert_true(visible_paths(tree).contains("recovered"))
  assert_true(tree.next_scan() is None)
}
