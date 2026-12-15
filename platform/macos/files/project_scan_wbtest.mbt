///|
fn collect_project_scan(
  scan : ProjectScan,
) -> (Array[(String, DocumentFile)], (Int32, Int32, Bool)) raise {
  let hits = []
  let mut summary = (0, 0, false)
  wait_until("project scan to finish", () => {
    match scan.poll() {
      Waiting => false
      Found(path, document) => {
        hits.push((path, document))
        false
      }
      Finished(scanned~, skipped~, truncated~) => {
        summary = (scanned, skipped, truncated)
        true
      }
      Failed => fail("project scan failed")
    }
  })
  (hits, summary)
}

///|
fn project_scan_start_error(root : String, query : String) -> DocumentError? {
  try {
    let scan = ProjectScan::start(root, query)
    scan.dispose()
    None
  } catch {
    error => Some(error)
  }
}

///|
test "project scan finds exact UTF-8 matches and skips excluded and invalid files" {
  let root = new_fixture()
  let directories = [
    "src", "src/deep", ".hidden", "_build", "node_modules", ".mooncakes",
  ]
  let query = "中é"
  let nested_text = "\uFEFF\{query}\r\n\{query}\r\n"
  let query_bytes = @utf8.encode(query)
  let at_limit = query_bytes +
    Bytes::makei(128 * 1024 - query_bytes.length(), _ => b'x')
  let files = [
    ("top.txt", at_limit),
    ("src/deep/nested.txt", @utf8.encode(nested_text)),
    ("src/case.txt", @utf8.encode("中É")),
    ("src/decomposed.txt", @utf8.encode("中e\u0301")),
    (".hidden.txt", query_bytes),
    (".hidden/match.txt", query_bytes),
    ("_build/match.txt", query_bytes),
    ("node_modules/match.txt", query_bytes),
    (".mooncakes/match.txt", query_bytes),
    ("bad-utf8.txt", query_bytes + b"\xff"),
    ("has-nul.txt", query_bytes + b"\x00"),
    ("oversize.txt", at_limit + b"x"),
  ]
  defer {
    ignore(fixture_unlink(c_path(root + "/linked.txt")))
    ignore(fixture_unlink(c_path(root + "/linked-dir")))
    for file in files {
      ignore(fixture_unlink(c_path(root + "/" + file.0)))
    }
    for directory in directories.rev_iter() {
      ignore(fixture_rmdir(c_path(root + "/" + directory)))
    }
    ignore(fixture_rmdir(c_path(root)))
  }
  for directory in directories {
    assert_eq(fixture_mkdir(c_path(root + "/" + directory), 0o700), 0)
  }
  for file in files {
    let (path, bytes) = file
    put_document_fixture(root + "/" + path, bytes)
  }
  assert_eq(fixture_symlink(c_path("top.txt"), c_path(root + "/linked.txt")), 0)
  assert_eq(fixture_symlink(c_path("src"), c_path(root + "/linked-dir")), 0)

  let scan = ProjectScan::start(root, query)
  defer scan.dispose()
  let (hits, (scanned, skipped, truncated)) = collect_project_scan(scan)
  let paths = hits.map(hit => hit.0)
  assert_eq(paths.length(), 2)
  assert_true(paths.contains("top.txt"))
  assert_true(paths.contains("src/deep/nested.txt"))
  assert_eq(scanned, 4)
  assert_eq(skipped, 10)
  assert_false(truncated)
  let (path, baseline) = if hits[0].0 == "src/deep/nested.txt" {
    hits[0]
  } else {
    hits[1]
  }
  assert_eq(baseline.text(), nested_text)
  assert_eq(baseline.version(), DocumentFile::open(root, path).version())
  let saved = baseline.save("updated after project scan")
  assert_eq(saved.text(), "updated after project scan")
  assert_eq(
    read_document_fixture(root + "/" + path),
    b"updated after project scan",
  )
}

///|
test "project scan stops at twelve directory levels and reports truncation" {
  let root = new_fixture()
  let query = "match"
  let mut parent = root
  let directories = []
  defer {
    for directory in directories.rev_iter() {
      ignore(fixture_unlink(c_path(directory + "/match.txt")))
      ignore(fixture_rmdir(c_path(directory)))
    }
    ignore(fixture_rmdir(c_path(root)))
  }
  for _ in 0..<13 {
    parent = parent + "/d"
    assert_eq(fixture_mkdir(c_path(parent), 0o700), 0)
    directories.push(parent)
  }
  put_document_fixture(directories[11] + "/match.txt", b"match at depth twelve")
  put_document_fixture(
    directories[12] + "/match.txt",
    b"match at depth thirteen",
  )

  let scan = ProjectScan::start(root, query)
  defer scan.dispose()
  let (hits, (scanned, skipped, truncated)) = collect_project_scan(scan)
  assert_eq(hits.map(hit => hit.0), ["d/".repeat(12) + "match.txt"])
  assert_eq(scanned, 1)
  assert_eq(skipped, 1)
  assert_true(truncated)
}

///|
test "project scan can dispose while matches remain and never yields after disposal" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let names = ["first.txt", "second.txt", "third.txt"]
  defer (for name in names {
    ignore(fixture_unlink(c_path(root + "/" + name)))
  })
  for name in names {
    put_document_fixture(root + "/" + name, b"match")
  }

  let scan = ProjectScan::start(root, "match")
  defer scan.dispose()
  wait_until("first project scan match", () => {
    match scan.poll() {
      Waiting => false
      Found(path, _) => {
        assert_true(names.contains(path))
        true
      }
      _ => fail("scan terminated before delivering a match")
    }
  })
  scan.dispose()
  scan.dispose()
  assert_true(scan.poll() is Failed)
  assert_true(scan.poll() is Failed)
}

///|
test "project scan rejects invalid queries synchronously and reports a missing root asynchronously" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let missing = root + "/missing"
  let at_limit = "é".repeat(65_536)
  for query in ["", "a\u0000b"] {
    assert_true(project_scan_start_error(root, query) is Some(InvalidText))
  }
  assert_true(project_scan_start_error(root, at_limit + "x") is Some(TooLarge))
  assert_true(project_scan_start_error("", "match") is Some(InvalidPath))
  let scan = ProjectScan::start(missing, at_limit)
  defer scan.dispose()
  wait_until("failure to open a missing project root", () => {
    match scan.poll() {
      Waiting => false
      Failed => true
      _ => fail("missing root unexpectedly produced scan results")
    }
  })
}

///|
fn acquire_project_scan_slot(
  root : String,
  query : String,
  busy_message : String,
) -> ProjectScan raise {
  let mut acquired = None
  wait_until("a project scan worker slot", () => {
    try {
      acquired = Some(ProjectScan::start(root, query))
      true
    } catch {
      Io(message) if message == busy_message => false
      error => raise error
    }
  })
  guard acquired is Some(scan) else { fail("expected a project scan") }
  scan
}

///|
test "project scan caps active workers across roots and releases a slot on disposal" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let names = ["first.txt", "second.txt"]
  defer (for name in names {
    ignore(fixture_unlink(c_path(root + "/" + name)))
  })
  for name in names {
    put_document_fixture(root + "/" + name, b"match")
  }
  let other_root = new_fixture()
  defer ignore(fixture_rmdir(c_path(other_root)))
  let other_path = other_root + "/replacement.txt"
  defer ignore(fixture_unlink(c_path(other_path)))
  put_document_fixture(other_path, b"match")

  let ebusy = 16
  let busy_message = os_error(ebusy)
  let held : Array[ProjectScan] = []
  defer held.each(scan => scan.dispose())
  for _ in 0..<4 {
    let scan = acquire_project_scan_slot(root, "match", busy_message)
    held.push(scan)
    wait_until("first hit from an active scan", () => {
      match scan.poll() {
        Waiting => false
        Found(_, _) => true
        _ => fail("scan terminated before its first hit")
      }
    })
    // Leave the second hit unconsumed so the worker cannot finish.
  }

  assert_eq(
    project_scan_start_error(other_root, "match"),
    Some(Io(busy_message)),
  )
  held[0].dispose()

  let replacement = acquire_project_scan_slot(other_root, "match", busy_message)
  defer replacement.dispose()
  let (hits, summary) = collect_project_scan(replacement)
  assert_eq(hits.map(hit => hit.0), ["replacement.txt"])
  assert_eq(summary, (1, 0, false))
}
