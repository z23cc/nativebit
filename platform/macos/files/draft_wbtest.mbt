///|
fn draft_fixture_project(path : String) -> String raise {
  assert_eq(fixture_mkdir(c_path(path), 0o700), 0)
  path
}

///|
fn remove_draft_fixture(path : String) -> Unit {
  ignore(fixture_unlink(c_path(path)))
  ignore(fixture_unlink(c_path(path + ".lock")))
}

///|
fn draft_fixture_file_id(path : String) -> (UInt32, UInt32) raise {
  // Darwin ATTR_CMN_FILEID returns the 64-bit inode after the buffer length.
  let attributes : FixedArray[UInt32] = [5U, 0x02000000U, 0U, 0U, 0U, 0U]
  let output : FixedArray[UInt32] = [0U, 0U, 0U]
  assert_eq(
    document_fixture_getattrlist(c_path(path), attributes, output, 12UL, 0UL),
    0,
  )
  assert_eq(output[0], 12U)
  (output[1], output[2])
}

///|
fn capture_draft_failure(action : () -> Unit raise DraftError) -> DraftError? {
  try {
    action()
    None
  } catch {
    error => Some(error)
  }
}

///|
fn draft_open_failure(root : String, path : String) -> DraftError? {
  capture_draft_failure(() => {
    let store = DraftStore::open(root, path)
    store.dispose()
  })
}

///|
test "draft store atomically saves opaque UTF-8 and distinguishes empty from missing" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let draft = fixture + "/draft"
  defer remove_draft_fixture(draft)
  let first = DraftStore::open(root, draft)
  defer first.dispose()
  assert_eq(first.load(), None)

  let payload = "\uFEFFbefore\r\n草稿\u0000end"
  first.save(payload)
  assert_eq(first.load(), Some(payload))
  assert_eq(document_fixture_permissions(draft), 0o600U)
  let saved_file = draft_fixture_file_id(draft)
  first.dispose()

  let reopened = DraftStore::open(root, draft)
  defer reopened.dispose()
  assert_eq(reopened.load(), Some(payload))
  reopened.save("")
  assert_eq(reopened.load(), Some(""))
  assert_eq(document_fixture_permissions(draft), 0o600U)
  assert_not_eq(draft_fixture_file_id(draft), saved_file)
  reopened.dispose()

  let empty = DraftStore::open(root, draft)
  defer empty.dispose()
  assert_eq(empty.load(), Some(""))
  empty.dispose()
  assert_eq(fixture_unlink(c_path(draft)), 0)
  assert_eq(fixture_unlink(c_path(draft + ".lock")), 0)
  assert_eq(fixture_rmdir(c_path(root)), 0)
  assert_eq(fixture_rmdir(c_path(fixture)), 0)
}

///|
test "draft store keeps one private lock inode across saves, disposal, and reopen" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let draft = fixture + "/draft"
  let lock = draft + ".lock"
  defer remove_draft_fixture(draft)
  let first = DraftStore::open(root, draft)
  defer first.dispose()
  assert_eq(document_fixture_permissions(lock), 0o600U)
  let lock_id = draft_fixture_file_id(lock)
  let fd = document_fixture_open(c_path(lock), 0)
  assert_true(fd >= 0)
  defer ignore(fixture_close(fd))
  let lock_ex = 0x02
  let lock_nb = 0x04
  let lock_un = 0x08
  assert_eq(document_fixture_flock(fd, lock_ex | lock_nb), -1)
  assert_true(draft_open_failure(root, draft) is Some(Busy))

  first.save("first")
  first.save("second")
  assert_eq(draft_fixture_file_id(lock), lock_id)
  assert_true(draft_open_failure(root, draft) is Some(Busy))
  first.dispose()
  assert_eq(document_fixture_permissions(lock), 0o600U)
  assert_eq(draft_fixture_file_id(lock), lock_id)
  assert_eq(document_fixture_flock(fd, lock_ex | lock_nb), 0)
  assert_true(draft_open_failure(root, draft) is Some(Busy))
  assert_eq(document_fixture_flock(fd, lock_un), 0)
  assert_true(capture_draft_failure(() => ignore(first.load())) is Some(Closed))
  assert_true(capture_draft_failure(() => first.save("closed")) is Some(Closed))

  let next = DraftStore::open(root, draft)
  defer next.dispose()
  first.dispose()
  assert_eq(next.load(), Some("second"))
  assert_eq(draft_fixture_file_id(lock), lock_id)
  assert_true(draft_open_failure(root, draft) is Some(Busy))
}

///|
test "draft store refuses leaves and parent aliases that resolve inside the project" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let nested = draft_fixture_project(root + "/nested")
  defer ignore(fixture_rmdir(c_path(nested)))
  let outside = draft_fixture_project(fixture + "/outside")
  defer ignore(fixture_rmdir(c_path(outside)))
  let project_link = fixture + "/project_link"
  let leaf = outside + "/leaf-link"
  let safe_target = outside + "/target"
  defer ignore(fixture_unlink(c_path(safe_target)))
  put_document_fixture(safe_target, b"leave me")
  assert_eq(fixture_symlink(c_path(nested), c_path(project_link)), 0)
  defer ignore(fixture_unlink(c_path(project_link)))
  assert_eq(fixture_symlink(c_path(safe_target), c_path(leaf)), 0)
  defer remove_draft_fixture(leaf)
  defer remove_draft_fixture(root + "/draft")
  defer remove_draft_fixture(nested + "/draft")

  for
    path in [
      root + "/draft",
      project_link + "/draft",
      outside + "/../project/nested/draft",
    ] {
    assert_true(draft_open_failure(root, path) is Some(InvalidPath))
  }
  assert_true(draft_open_failure(root, leaf) is Some(UnsafeStore))
  assert_eq(read_document_fixture(safe_target), b"leave me")
  assert_eq(fixture_rmdir(c_path(nested)), 0)
  assert_eq(fixture_rmdir(c_path(root)), 0)
}

///|
test "draft store rejects insecure permissions and unrelated or malformed files" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let draft = fixture + "/draft"
  defer remove_draft_fixture(draft)
  put_document_fixture(draft, b"unrelated file")
  assert_true(draft_open_failure(root, draft) is Some(UnsafeStore))
  assert_eq(read_document_fixture(draft), b"unrelated file")
  assert_eq(fixture_unlink(c_path(draft)), 0)

  let store = DraftStore::open(root, draft)
  defer store.dispose()
  store.save("existing draft")
  store.dispose()
  assert_eq(document_fixture_chmod(c_path(draft), 0o644), 0)
  assert_true(draft_open_failure(root, draft) is Some(UnsafeStore))
  assert_eq(document_fixture_chmod(c_path(draft), 0o600), 0)

  let bytes = read_document_fixture(draft)
  let last = bytes.length() - 1
  assert_true(last > 0)
  let wrong_length = Bytes::makei(last, index => bytes[index])
  put_document_fixture(draft, wrong_length)
  assert_true(draft_open_failure(root, draft) is Some(InvalidPayload))

  let bad_checksum = Bytes::makei(bytes.length(), index => {
    if index == last {
      b'X'
    } else {
      bytes[index]
    }
  })
  put_document_fixture(draft, bad_checksum)
  assert_true(draft_open_failure(root, draft) is Some(InvalidPayload))
}

///|
test "draft store refuses to open a different project's valid draft" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let first_root = draft_fixture_project(fixture + "/first")
  defer ignore(fixture_rmdir(c_path(first_root)))
  let second_root = draft_fixture_project(fixture + "/second")
  defer ignore(fixture_rmdir(c_path(second_root)))
  let draft = fixture + "/draft"
  defer remove_draft_fixture(draft)
  let first = DraftStore::open(first_root, draft)
  defer first.dispose()
  first.save("first project draft")
  first.dispose()

  assert_true(draft_open_failure(second_root, draft) is Some(WrongProject))
  let reopened = DraftStore::open(first_root, draft)
  defer reopened.dispose()
  assert_eq(reopened.load(), Some("first project draft"))
}

///|
test "draft store refuses to overwrite an externally replaced or removed record" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let draft = fixture + "/draft"
  let replacement = fixture + "/replacement"
  defer remove_draft_fixture(draft)
  defer remove_draft_fixture(replacement)
  let current = DraftStore::open(root, draft)
  defer current.dispose()
  current.save("original draft")
  let staged = DraftStore::open(root, replacement)
  defer staged.dispose()
  staged.save("replacement draft")
  staged.dispose()

  assert_eq(fixture_rename(c_path(replacement), c_path(draft)), 0)
  assert_true(
    capture_draft_failure(() => ignore(current.load())) is Some(Conflict),
  )
  assert_true(
    capture_draft_failure(() => current.save("stale writer")) is Some(Conflict),
  )
  current.dispose()

  let reopened = DraftStore::open(root, draft)
  defer reopened.dispose()
  assert_eq(reopened.load(), Some("replacement draft"))
  assert_eq(fixture_unlink(c_path(draft)), 0)
  assert_true(
    capture_draft_failure(() => ignore(reopened.load())) is Some(Conflict),
  )
  assert_true(
    capture_draft_failure(() => reopened.save("recreate")) is Some(Conflict),
  )
  reopened.dispose()
  assert_eq(fixture_unlink(c_path(draft + ".lock")), 0)
  assert_eq(fixture_unlink(c_path(replacement + ".lock")), 0)
  assert_eq(fixture_rmdir(c_path(root)), 0)
  assert_eq(fixture_rmdir(c_path(fixture)), 0)
}

///|
test "draft store caps the UTF-8 payload at exactly 12 MiB" {
  let fixture = new_fixture()
  defer ignore(fixture_rmdir(c_path(fixture)))
  let root = draft_fixture_project(fixture + "/project")
  defer ignore(fixture_rmdir(c_path(root)))
  let draft = fixture + "/draft"
  defer remove_draft_fixture(draft)
  let store = DraftStore::open(root, draft)
  defer store.dispose()

  let payload = "é".repeat(6 * 1024 * 1024)
  store.save(payload)
  assert_true(store.load() == Some(payload))
  assert_true(
    capture_draft_failure(() => store.save(payload + "x")) is Some(TooLarge),
  )
  assert_true(store.load() == Some(payload))
}

///|
test "document version is repeatable and changes with file bytes or file identity" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let document = root + "/notes.txt"
  let staged = root + "/staged.txt"
  defer ignore(fixture_unlink(c_path(document)))
  defer ignore(fixture_unlink(c_path(staged)))
  put_document_fixture(document, b"one")
  let first = DocumentFile::open(root, "notes.txt")
  assert_true(first.version() != "")
  assert_eq(DocumentFile::open(root, "notes.txt").version(), first.version())

  put_document_fixture(document, b"two")
  let edited = DocumentFile::open(root, "notes.txt")
  assert_not_eq(edited.version(), first.version())

  put_document_fixture(staged, b"two")
  assert_eq(fixture_rename(c_path(staged), c_path(document)), 0)
  let replaced = DocumentFile::open(root, "notes.txt")
  assert_eq(replaced.text(), edited.text())
  assert_not_eq(replaced.version(), edited.version())
  assert_eq(DocumentFile::open(root, "notes.txt").version(), replaced.version())

  let saved = replaced.save("three")
  assert_not_eq(saved.version(), replaced.version())
  assert_eq(DocumentFile::open(root, "notes.txt").version(), saved.version())
}
