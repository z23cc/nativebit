///|
fn complete_listing(
  tree : @filetree.Tree,
  path : String,
  entries : Array[@filetree.Entry],
) -> Unit raise {
  guard tree.next_scan() is Some(scan) else {
    fail("expected scan for \{path}")
  }
  assert_eq(scan.path, path)
  assert_true(
    tree.complete(scan, Ok({ entries, truncated: false, watch_error: None, })),
  )
}

///|
fn studio_for_test(tree : @filetree.Tree, shell : Shell) -> Studio raise {
  let snapshot = defaults()
  let size = snapshot.geometry()
  {
    root: ".",
    native_toolbar: false,
    tree,
    rows: tree.rows(),
    list: @base.VirtualListModel::new(),
    documents: {},
    path: "",
    dock: @dock.DockState::new(snapshot.layout()),
    width: size.width_pt,
    height: size.height_pt,
    shell,
    command: @base.TextInputModel::new(),
    notice: "",
    file_notice: "",
    next_key: 10000UL,
    recovery: Recovery::new(),
    search: Search::new(),
    pending_close: None,
    closing_window: false,
    exit_ready: false,
    review_next: false,
    focus_editor: false,
    find_open: false,
    picker: @base.CommandPaletteModel::closed(),
  }
}

///|
test "FilesChanged remaps the active row independently from the selected row" {
  let tree = @filetree.Tree::new()
  let a : @filetree.Entry = { name: "a", kind: File, }
  let b : @filetree.Entry = { name: "b", kind: File, }
  let c : @filetree.Entry = { name: "c", kind: File, }
  complete_listing(tree, "", [b, c])
  assert_true(tree.select("c"))
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell)
  studio.list = @base.VirtualListModel::new(active=1, selected=2)

  assert_true(tree.refresh(""))
  complete_listing(tree, "", [a, b, c])
  let studio = update(studio, FilesChanged)
  assert_eq(studio.rows.get(studio.list.active).map(row => row.path), Some("b"))
  assert_eq(
    studio.rows.get(studio.list.selected).map(row => row.path),
    Some("c"),
  )

  assert_true(tree.refresh(""))
  complete_listing(tree, "", [a, c])
  let studio = update(studio, FilesChanged)
  assert_eq(studio.list.active, -1)
  assert_eq(
    studio.rows.get(studio.list.selected).map(row => row.path),
    Some("c"),
  )
}

///|
test "activating a directory beyond the open-folder limit sets a file notice" {
  let tree = @filetree.Tree::new()
  let folders : Array[@filetree.Entry] = Array::makei(
    @filetree.MAX_OPEN_FOLDERS,
    index => { name: "folder-\{index}", kind: Directory, },
  )
  complete_listing(tree, "", folders)
  let child_limit = @filetree.MAX_OPEN_FOLDERS - 1
  for index in 0..<child_limit {
    let path = "folder-\{index}"
    assert_true(tree.toggle(path))
    complete_listing(tree, path, [])
  }
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell)
  let path = "folder-\{child_limit}"
  guard studio.rows.search_by(row => row.path == path) is Some(index) else {
    fail("expected visible folder \{path}")
  }
  let studio = update(studio, Files(Activate(index), Some(path)))
  assert_true(tree.folder_id(path) is None)
  assert_true(studio.file_notice != "")
}

///|
test "shell rejects new input when it stops accepting writes" {
  let shell = Shell::new()
  defer shell.stream.dispose()
  assert_true(shell.writable)
  shell.writable = false
  assert_false(shell.enqueue("echo hello"))
  assert_eq(shell.pending, b"")
}
