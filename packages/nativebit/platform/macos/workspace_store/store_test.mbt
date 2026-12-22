///|
fn make_snapshot(
  tab_id : String,
  width_pt : Int32,
) -> @workspace.WorkspaceSnapshot raise {
  let layout = @dock.DockLayout::new(Tabs("editors", [tab_id], Some(tab_id)))
  let geometry = @workspace.WindowGeometry::new(width_pt~, height_pt=600)
  @workspace.WorkspaceSnapshot::new(layout, geometry)
}

///|
async test "workspace store returns defaults for an absent file without creating it" {
  let directory = @fs.tmpdir(prefix="nativebit-workspace")
  defer @fs.remove(directory, recursive=true)
  let path = "\{directory}/workspace.json"
  let store = @workspace_store.WorkspaceStore::new(path)
  let defaults = make_snapshot("notes", 800)
  assert_true(store.load() is None)
  guard store.restore(defaults) is Defaults(snapshot, None) else {
    fail("expected defaults with no error for a missing file")
  }
  assert_eq(snapshot.encode(), defaults.encode())
  assert_false(@fs.exists(path))
}

///|
async test "workspace store saves and replaces snapshots that a fresh store can restore" {
  let directory = @fs.tmpdir(prefix="nativebit-workspace")
  defer @fs.remove(directory, recursive=true)
  let path = "\{directory}/工作区 state.json"
  let store = @workspace_store.WorkspaceStore::new(path)
  let initial = make_snapshot("工作区草稿", 1440)
  store.save(initial)
  guard @workspace_store.WorkspaceStore::new(path).load() is Some(loaded) else {
    fail("expected a saved snapshot")
  }
  assert_eq(loaded.encode(), initial.encode())

  let replacement = make_snapshot("notes", 960)
  store.save(replacement)
  let defaults = make_snapshot("outline", 800)
  let reopened = @workspace_store.WorkspaceStore::new(path)
  guard reopened.restore(defaults) is Restored(restored) else {
    fail("expected to restore the replacement snapshot")
  }
  assert_eq(
    restored.layout().root(),
    Tabs("editors", ["outline"], Some("outline")),
  )
  assert_eq(restored.geometry(), replacement.geometry())
  assert_eq(@fs.read_text(path), replacement.encode())
}

///|
async test "workspace store reports malformed JSON and invalid UTF-8 without changing the file" {
  let directory = @fs.tmpdir(prefix="nativebit-workspace")
  defer @fs.remove(directory, recursive=true)
  let path = "\{directory}/workspace.json"
  let store = @workspace_store.WorkspaceStore::new(path)
  let defaults = make_snapshot("notes", 800)

  @fs.write_text(path, "{")
  let malformed = Ok(store.load()) catch { error => Err(error) }
  assert_true(
    malformed
    is Err(@workspace_store.StoreError::InvalidSnapshot(InvalidSnapshot)),
  )
  guard store.restore(defaults)
    is Defaults(restored, Some(InvalidSnapshot(InvalidSnapshot))) else {
    fail("expected defaults and a malformed snapshot error")
  }
  assert_eq(restored.encode(), defaults.encode())
  assert_eq(@fs.read_text(path), "{")

  let invalid_utf8 = b"\xff"
  @fs.write_binary(path, invalid_utf8[:])
  let invalid = Ok(store.load()) catch { error => Err(error) }
  assert_true(invalid is Err(@workspace_store.StoreError::InvalidUtf8))
  guard store.restore(defaults) is Defaults(restored, Some(InvalidUtf8)) else {
    fail("expected defaults and an invalid UTF-8 error")
  }
  assert_eq(restored.encode(), defaults.encode())
  assert_eq(@fs.read_binary(path), invalid_utf8)
}

///|
async test "workspace store caps reads and writes at one MiB of UTF-8" {
  let directory = @fs.tmpdir(prefix="nativebit-workspace")
  defer @fs.remove(directory, recursive=true)
  let path = "\{directory}/workspace.json"
  let store = @workspace_store.WorkspaceStore::new(path)
  let snapshot = make_snapshot("草稿", 1024)
  let encoded = snapshot.encode()
  let padded = encoded + " ".repeat(1048576 - @utf8.encode(encoded).length())
  @fs.write_text(path, padded)
  guard store.load() is Some(loaded) else {
    fail("expected a snapshot at the byte limit")
  }
  assert_eq(loaded.encode(), encoded)

  let oversized_file = padded + " "
  @fs.write_text(path, oversized_file)
  let read = Ok(store.load()) catch { error => Err(error) }
  assert_true(read is Err(@workspace_store.StoreError::TooLarge))
  guard store.restore(snapshot) is Defaults(_, Some(TooLarge)) else {
    fail("expected defaults and an oversized file error")
  }
  assert_true(@fs.read_text(path) == oversized_file)

  store.save(snapshot)
  let oversized_snapshot = make_snapshot("草".repeat(180000), 1024)
  let write = Ok(store.save(oversized_snapshot)) catch { error => Err(error) }
  assert_true(write is Err(@workspace_store.StoreError::TooLarge))
  assert_eq(@fs.read_text(path), encoded)
}
