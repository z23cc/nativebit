///|
#borrow(path)
extern "C" fn document_fixture_open(path : Bytes, flags : Int32) -> Int32 = "open"

///|
extern "C" fn document_fixture_flock(fd : Int32, operation : Int32) -> Int32 = "flock"

///|
#borrow(buffer)
extern "C" fn document_fixture_read(
  fd : Int32,
  buffer : FixedArray[Byte],
  length : UInt64,
) -> Int64 = "read"

///|
#borrow(bytes)
extern "C" fn document_fixture_write(
  fd : Int32,
  bytes : Bytes,
  length : UInt64,
) -> Int64 = "write"

///|
#borrow(path)
extern "C" fn document_fixture_chmod(path : Bytes, mode : UInt16) -> Int32 = "chmod"

///|
#borrow(path)
extern "C" fn document_fixture_chflags(path : Bytes, flags : UInt32) -> Int32 = "chflags"

///|
#borrow(command)
extern "C" fn document_fixture_system(command : Bytes) -> Int32 = "system"

///|
#borrow(path, attributes, output)
extern "C" fn document_fixture_getattrlist(
  path : Bytes,
  attributes : FixedArray[UInt32],
  output : FixedArray[UInt32],
  length : UInt64,
  options : UInt64,
) -> Int32 = "getattrlist"

///|
fn put_document_fixture(path : String, bytes : Bytes) -> Unit raise {
  let fd = fixture_creat(c_path(path), 0o600)
  assert_true(fd >= 0)
  defer ignore(fixture_close(fd))
  let count = document_fixture_write(fd, bytes, bytes.length().to_uint64())
  assert_eq(count, bytes.length().to_int64())
}

///|
fn read_document_fixture(path : String) -> Bytes raise {
  let fd = document_fixture_open(c_path(path), 0)
  assert_true(fd >= 0)
  defer ignore(fixture_close(fd))
  let capacity = 128 * 1024 + 1
  let buffer = FixedArray::make(capacity, b'\x00')
  let count = document_fixture_read(fd, buffer, capacity.to_uint64())
  assert_true(count >= 0L)
  Bytes::makei(count.to_int(), index => buffer[index])
}

///|
fn document_fixture_permissions(path : String) -> UInt32 raise {
  // Darwin attrlist has a 16-bit bitmap count of five, then the access-mask selector.
  let attributes : FixedArray[UInt32] = [5U, 0x00020000U, 0U, 0U, 0U, 0U]
  let output : FixedArray[UInt32] = [0U, 0U]
  assert_eq(
    document_fixture_getattrlist(c_path(path), attributes, output, 8UL, 0UL),
    0,
  )
  assert_eq(output[0], 8U)
  output[1] & 0o777U
}

///|
fn assert_document_fixture_flags(
  path : String,
  expected : UInt32,
) -> Unit raise {
  // The path comes from new_fixture and a fixed filename, so it contains no quotes.
  let command = "flags=$(/usr/bin/stat -f %f '\{path}') && " +
    "if [ \"$((flags & \{expected}))\" -ne \{expected} ]; then " +
    "/usr/bin/printf 'expected flags %s, got %s\\n' '\{expected}' \"$flags\" >&2; exit 1; fi"
  assert_eq(document_fixture_system(c_path(command)), 0)
}

///|
fn capture_document_failure(
  action : () -> DocumentFile raise DocumentError,
) -> DocumentError? {
  try {
    ignore(action())
    None
  } catch {
    error => Some(error)
  }
}

///|
test "document saves BOM and CRLF verbatim and returns a new immutable baseline" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer ignore(fixture_unlink(c_path(path)))
  let original_text = "\uFEFFbefore\r\n第二行\r\n"
  put_document_fixture(path, @utf8.encode(original_text))

  let original = DocumentFile::open(root, "notes.txt")
  assert_eq(original.text(), original_text)

  let edited_text = "\uFEFFafter\r\n新内容\r\n"
  let edited = original.save(edited_text)
  assert_eq(edited.text(), edited_text)
  assert_eq(original.text(), original_text)
  assert_eq(read_document_fixture(path), @utf8.encode(edited_text))
  assert_true(
    capture_document_failure(() => original.save("stale overwrite"))
    is Some(Conflict),
  )
  assert_eq(read_document_fixture(path), @utf8.encode(edited_text))

  let final_text = "\uFEFFsecond save\r\n"
  let final_document = edited.save(final_text)
  assert_eq(final_document.text(), final_text)
  assert_eq(edited.text(), edited_text)
  assert_eq(DocumentFile::open(root, "notes.txt").text(), final_text)
  assert_eq(read_document_fixture(path), @utf8.encode(final_text))

  // Removing the only document must leave an empty directory after both save outcomes.
  assert_eq(fixture_unlink(c_path(path)), 0)
  assert_eq(fixture_rmdir(c_path(root)), 0)
}

///|
test "document refuses an external same-inode edit with the original byte count" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer ignore(fixture_unlink(c_path(path)))
  put_document_fixture(path, b"abc")
  let original = DocumentFile::open(root, "notes.txt")

  // creat truncates the existing file in place.
  put_document_fixture(path, b"xyz")
  assert_true(
    capture_document_failure(() => original.save("overwrite")) is Some(Conflict),
  )
  assert_eq(read_document_fixture(path), b"xyz")
}

///|
test "document refuses a replacement with identical bytes and refuses a missing file" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  let replacement = root + "/staged.txt"
  defer ignore(fixture_unlink(c_path(path)))
  defer ignore(fixture_unlink(c_path(replacement)))
  put_document_fixture(path, b"same bytes")
  put_document_fixture(replacement, b"same bytes")
  let original = DocumentFile::open(root, "notes.txt")

  assert_eq(fixture_rename(c_path(replacement), c_path(path)), 0)
  assert_true(
    capture_document_failure(() => original.save("overwrite")) is Some(Conflict),
  )
  assert_eq(read_document_fixture(path), b"same bytes")

  let current = DocumentFile::open(root, "notes.txt")
  assert_eq(fixture_unlink(c_path(path)), 0)
  assert_true(
    capture_document_failure(() => current.save("recreate")) is Some(Conflict),
  )
  assert_eq(fixture_rmdir(c_path(root)), 0)
}

///|
test "document save refuses an advisory lock and succeeds after release" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer ignore(fixture_unlink(c_path(path)))
  put_document_fixture(path, b"before")
  let original = DocumentFile::open(root, "notes.txt")
  let fd = document_fixture_open(c_path(path), 0)
  assert_true(fd >= 0)
  defer ignore(fixture_close(fd))
  let lock_ex = 0x02
  let lock_nb = 0x04
  let lock_un = 0x08

  assert_eq(document_fixture_flock(fd, lock_ex | lock_nb), 0)
  assert_true(
    capture_document_failure(() => original.save("after")) is Some(Conflict),
  )
  assert_eq(read_document_fixture(path), b"before")

  assert_eq(document_fixture_flock(fd, lock_un), 0)
  let edited = original.save("after")
  assert_eq(edited.text(), "after")
  assert_eq(read_document_fixture(path), b"after")
}

///|
test "document refuses a directory and symlinks in document paths" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let directory = root + "/directory"
  let path = directory + "/notes.txt"
  let leaf_link = root + "/leaf-link"
  let directory_link = root + "/directory-link"
  assert_eq(fixture_mkdir(c_path(directory), 0o700), 0)
  defer ignore(fixture_rmdir(c_path(directory)))
  defer ignore(fixture_unlink(c_path(path)))
  put_document_fixture(path, b"target")
  defer ignore(fixture_unlink(c_path(leaf_link)))
  put_document_fixture(leaf_link, b"target")
  let original = DocumentFile::open(root, "leaf-link")
  assert_eq(fixture_unlink(c_path(leaf_link)), 0)
  assert_eq(
    fixture_symlink(c_path("directory/notes.txt"), c_path(leaf_link)),
    0,
  )
  assert_eq(fixture_symlink(c_path("directory"), c_path(directory_link)), 0)
  defer ignore(fixture_unlink(c_path(directory_link)))

  assert_true(
    capture_document_failure(() => DocumentFile::open(root, "directory"))
    is Some(NotRegular),
  )
  assert_true(
    capture_document_failure(() => original.save("overwrite")) is Some(Conflict),
  )
  assert_true(
    capture_document_failure(() => DocumentFile::open(root, "leaf-link"))
    is Some(InvalidPath),
  )
  assert_true(
    capture_document_failure(() => {
      DocumentFile::open(root, "directory-link/notes.txt")
    })
    is Some(InvalidPath),
  )
  assert_true(
    capture_document_failure(() => DocumentFile::open(root, "../notes.txt"))
    is Some(InvalidPath),
  )
  assert_eq(read_document_fixture(path), b"target")
}

///|
test "document preserves permissions on save and refuses to save a read-only file" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer ignore(fixture_unlink(c_path(path)))
  put_document_fixture(path, b"before")
  assert_eq(document_fixture_chmod(c_path(path), 0o640), 0)
  assert_eq(document_fixture_permissions(path), 0o640U)
  let original = DocumentFile::open(root, "notes.txt")
  let edited = original.save("after")
  assert_eq(edited.text(), "after")
  assert_eq(document_fixture_permissions(path), 0o640U)

  assert_eq(document_fixture_chmod(c_path(path), 0o440), 0)
  let read_only = DocumentFile::open(root, "notes.txt")
  assert_eq(read_only.text(), "after")
  assert_true(
    capture_document_failure(() => read_only.save("blocked")) is Some(ReadOnly),
  )
  assert_eq(read_document_fixture(path), b"after")
  assert_eq(document_fixture_permissions(path), 0o440U)
}

///|
test "document save preserves the macOS hidden and nodump flags" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer {
    ignore(document_fixture_chflags(c_path(path), 0U))
    ignore(fixture_unlink(c_path(path)))
  }
  put_document_fixture(path, b"before")
  let uf_hidden = 0x00008000U
  let uf_nodump = 0x00000001U
  let flags = uf_hidden | uf_nodump
  assert_eq(document_fixture_chflags(c_path(path), flags), 0)
  assert_document_fixture_flags(path, flags)

  let original = DocumentFile::open(root, "notes.txt")
  let saved = original.save("after")
  assert_eq(saved.text(), "after")
  assert_eq(read_document_fixture(path), b"after")
  assert_document_fixture_flags(path, flags)
}

///|
test "document enforces an exact 128 KiB UTF-8 limit on open and save" {
  let root = new_fixture()
  defer ignore(fixture_rmdir(c_path(root)))
  let path = root + "/notes.txt"
  defer ignore(fixture_unlink(c_path(path)))
  let max_text = "é".repeat(65_536)
  let max_bytes = @utf8.encode(max_text)
  let oversized = max_text + "x"
  assert_eq(max_bytes.length(), 128 * 1024)
  put_document_fixture(path, max_bytes)
  let exact = DocumentFile::open(root, "notes.txt")
  assert_true(exact.text() == max_text)

  let other_max_text = "ö".repeat(65_536)
  let edited = exact.save(other_max_text)
  assert_true(edited.text() == other_max_text)
  assert_true(
    capture_document_failure(() => edited.save(oversized)) is Some(TooLarge),
  )
  assert_true(read_document_fixture(path) == @utf8.encode(other_max_text))

  put_document_fixture(path, @utf8.encode(oversized))
  assert_true(
    capture_document_failure(() => DocumentFile::open(root, "notes.txt"))
    is Some(TooLarge),
  )
  put_document_fixture(path, b"\xff")
  assert_true(
    capture_document_failure(() => DocumentFile::open(root, "notes.txt"))
    is Some(InvalidText),
  )
}
