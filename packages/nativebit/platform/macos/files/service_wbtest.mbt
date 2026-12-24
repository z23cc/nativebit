///|
extern "C" fn fixture_pid() -> Int32 = "getpid"

///|
extern "C" fn fixture_random() -> UInt32 = "arc4random"

///|
#borrow(path)
extern "C" fn fixture_mkdir(path : Bytes, mode : UInt16) -> Int32 = "mkdir"

///|
#borrow(path)
extern "C" fn fixture_rmdir(path : Bytes) -> Int32 = "rmdir"

///|
#borrow(path)
extern "C" fn fixture_creat(path : Bytes, mode : UInt16) -> Int32 = "creat"

///|
extern "C" fn fixture_close(fd : Int32) -> Int32 = "close"

///|
#borrow(path)
extern "C" fn fixture_unlink(path : Bytes) -> Int32 = "unlink"

///|
#borrow(target, path)
extern "C" fn fixture_symlink(target : Bytes, path : Bytes) -> Int32 = "symlink"

///|
#borrow(from_path, to_path)
extern "C" fn fixture_rename(from_path : Bytes, to_path : Bytes) -> Int32 = "rename"

///|
extern "C" fn fixture_usleep(usec : UInt32) -> Int32 = "usleep"

///|
#borrow(buffer)
extern "C" fn fixture_proc_pidinfo(
  pid : Int32,
  flavor : Int32,
  arg : UInt64,
  buffer : FixedArray[Byte],
  size : Int32,
) -> Int32 = "proc_pidinfo"

///|
fn open_descriptor_bytes() -> Int32 raise {
  let proc_pidlistfds = 1
  let buffer = FixedArray::make(16_384, b'\x00')
  let length = fixture_proc_pidinfo(
    fixture_pid(),
    proc_pidlistfds,
    0UL,
    buffer,
    buffer.length(),
  )
  assert_true(length > 0 && length < buffer.length())
  length
}

///|
fn c_path(path : String) -> Bytes {
  @utf8.encode(path + "\u0000")
}

///|
fn new_fixture() -> String raise {
  let root = "/private/tmp/nativebit-files-\{fixture_pid()}-\{fixture_random()}"
  assert_eq(fixture_mkdir(c_path(root), 0o700), 0)
  root
}

///|
fn create_file(path : String) -> Unit raise {
  let fd = fixture_creat(c_path(path), 0o600)
  assert_true(fd >= 0)
  assert_eq(fixture_close(fd), 0)
}

///|
fn wait_until(description : String, ready : () -> Bool raise) -> Unit raise {
  let start = @bench.monotonic_clock_start()
  while @bench.monotonic_clock_end(start) < 5_000_000.0 {
    if ready() {
      return
    }
    ignore(fixture_usleep(1_000U))
  }
  fail("timed out waiting for \{description}")
}

///|
fn pump_until(
  service : Service,
  tree : @filetree.Tree,
  description : String,
  ready : () -> Bool,
) -> Unit raise {
  wait_until(description, () => {
    ignore(service.pump(tree))
    ready()
  })
}

///|
test "macOS Files scans real entries and refreshes an expanded directory after FSEvents notifications" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let folder = c_path(root + "/folder")
  assert_eq(fixture_mkdir(folder, 0o700), 0)
  defer ignore(fixture_rmdir(folder))
  let link = c_path(root + "/alias")
  assert_eq(fixture_symlink(c_path("folder"), link), 0)
  defer ignore(fixture_unlink(link))
  let leaf = root + "/folder/文档.txt"
  create_file(leaf)
  defer ignore(fixture_unlink(c_path(leaf)))

  let tree = @filetree.Tree::new()
  let service = Service::new(root)
  defer service.dispose()
  pump_until(service, tree, "initial root listing", () => {
    tree.rows().any(row => row.path == "alias")
  })
  assert_true(
    tree.rows().any(row => row.path == "alias" && row.kind is Symlink),
  )
  assert_true(
    tree.rows().any(row => row.path == "folder" && row.kind is Directory),
  )
  assert_false(tree.toggle("alias"))
  assert_true(tree.toggle("folder"))
  pump_until(service, tree, "expanded directory listing", () => {
    tree.rows().any(row => row.path == "folder/文档.txt")
  })
  assert_true(
    tree.rows().any(row => row.path == "folder/文档.txt" && row.kind is File),
  )
  assert_true(
    tree
    .rows()
    .any(row => {
      row.path == "folder" &&
      row.folder is Some(Ready(truncated=false, watch_error=None))
    }),
  )
  let added = root + "/folder/added.txt"
  defer ignore(fixture_unlink(c_path(added)))
  create_file(added)
  pump_until(service, tree, "watch refresh after file creation", () => {
    tree.rows().any(row => row.path == "folder/added.txt")
  })
  assert_true(tree.select("folder/added.txt"))
  assert_eq(fixture_unlink(c_path(added)), 0)
  pump_until(service, tree, "watch refresh after file deletion", () => {
    !tree.rows().any(row => row.path == "folder/added.txt")
  })
  assert_true(tree.selected() is None)
}

///|
test "macOS Files rebinds nested watches after replacing an expanded ancestor" {
  let fixture = new_fixture()
  let root = fixture + "/root"
  let current = root + "/a"
  let incoming = fixture + "/incoming"
  let retired = fixture + "/retired"
  defer {
    for ancestor in [current, incoming, retired] {
      for name in ["old.txt", "replacement.txt", "added.txt"] {
        ignore(fixture_unlink(c_path("\{ancestor}/b/\{name}")))
      }
      ignore(fixture_rmdir(c_path(ancestor + "/b")))
      ignore(fixture_rmdir(c_path(ancestor)))
    }
    ignore(fixture_rmdir(c_path(root)))
    ignore(fixture_rmdir(c_path(fixture)))
  }
  for directory in [root, current, current + "/b", incoming, incoming + "/b"] {
    assert_eq(fixture_mkdir(c_path(directory), 0o700), 0)
  }
  create_file(current + "/b/old.txt")
  create_file(incoming + "/b/replacement.txt")

  let tree = @filetree.Tree::new()
  let service = Service::new(root)
  defer service.dispose()
  pump_until(service, tree, "initial ancestor", () => {
    tree.rows().any(row => row.path == "a")
  })
  assert_true(tree.toggle("a"))
  pump_until(service, tree, "initial nested directory", () => {
    tree.rows().any(row => row.path == "a/b")
  })
  assert_true(tree.toggle("a/b"))
  pump_until(service, tree, "old nested child", () => {
    tree.rows().any(row => row.path == "a/b/old.txt")
  })

  assert_eq(fixture_rename(c_path(current), c_path(retired)), 0)
  assert_eq(fixture_rename(c_path(incoming), c_path(current)), 0)
  pump_until(service, tree, "replacement child under a/b", () => {
    tree.rows().any(row => row.path == "a/b/replacement.txt")
  })
  assert_false(tree.rows().any(row => row.path == "a/b/old.txt"))

  create_file(current + "/b/added.txt")
  pump_until(service, tree, "rebound watch to report a new child under a/b", () => {
    tree.rows().any(row => row.path == "a/b/added.txt")
  })
}

///|
test "macOS Files limits a large directory listing to 256 entries" {
  let root = new_fixture()
  defer {
    for index in 0..<260 {
      ignore(fixture_unlink(c_path("\{root}/file-\{index}")))
    }
    ignore(fixture_rmdir(c_path(root)))
  }
  for index in 0..<260 {
    create_file("\{root}/file-\{index}")
  }

  let tree = @filetree.Tree::new()
  let service = Service::new(root)
  defer service.dispose()
  pump_until(service, tree, "bounded root listing", () => {
    tree.rows().any(row => row.kind is File)
  })
  assert_eq(tree.rows().filter(row => row.kind is File).length(), 256)
  assert_true(
    tree
    .rows()
    .any(row => row.path == "" && row.folder is Some(Ready(truncated=true, ..))),
  )
}

///|
test "macOS Files releases watch descriptors and stops pumping after disposal" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let leaf = root + "/first"
  create_file(leaf)
  defer ignore(fixture_unlink(c_path(leaf)))
  let baseline = open_descriptor_bytes()
  let tree = @filetree.Tree::new()
  let service = Service::new(root)
  defer service.dispose()
  pump_until(service, tree, "watched root listing", () => {
    tree
    .rows()
    .any(row => {
      row.path == "" &&
      row.folder is Some(Ready(truncated=false, watch_error=None))
    })
  })
  assert_true(open_descriptor_bytes() > baseline)
  assert_true(tree.refresh(""))
  ignore(service.pump(tree))

  service.dispose()
  service.dispose()
  assert_false(service.active())
  assert_false(service.pump(tree))
  // A worker already in a syscall can release its descriptors after dispose returns.
  wait_until("scan and watch descriptors to close", () => {
    open_descriptor_bytes() == baseline
  })
}

///|
test "queued file reads see writes in order and a closed scope suppresses an already posted result" {
  let dir = new_fixture()
  defer ignore(fixture_rmdir(c_path(dir)))
  let path = dir + "/文档"
  defer ignore(fixture_unlink(c_path(path)))
  let pending : Array[() -> Unit] = []
  let bus = @desktop.Desktop::new(f => pending.push(f))
  let (drain, close) = bus.attach(0L)
  defer close()
  let port = @native.files(bus)
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let first = []
  let second = []
  port.write(sc, path, b"\x00\xff", r => first.push(r), max_bytes=2) |> ignore
  port.read(sc, path, r => second.push(r), max_bytes=2) |> ignore
  let child = sc.child()
  port.read(child, path, r => second.push(r), max_bytes=2) |> ignore
  wait_until("posted results", () => {
    drain()
    pending.length() == 3
  })
  child.dispose()
  for f in pending {
    f()
  }
  assert_true(first is [Ok(_)])
  assert_true(second is [Ok(b"\x00\xff")])
  assert_eq(sc.child_count(), 0)
}

///|
test "Studio never enters a child that became a symlink before enumeration" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let dir = root + "/child"
  assert_eq(fixture_mkdir(c_path(dir), 0o700), 0)
  let tree = @filetree.Tree::new()
  let service = Service::new(root)
  defer service.dispose()
  pump_until(service, tree, "child", () => {
    tree.rows().any(row => row.path == "child")
  })
  assert_true(tree.toggle("child"))
  assert_eq(fixture_rmdir(c_path(dir)), 0)
  assert_eq(fixture_symlink(c_path("."), c_path(dir)), 0)
  defer ignore(fixture_unlink(c_path(dir)))
  pump_until(service, tree, "link rejected", () => {
    tree
    .rows()
    .any(row => {
      row.path == "child" &&
      (row.folder is Some(Failed(_)) || row.kind is Symlink)
    })
  })
  assert_false(tree.rows().any(row => row.path == "child/child"))
}
