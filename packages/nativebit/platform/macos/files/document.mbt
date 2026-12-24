///|
#derive(Eq, Debug)
pub suberror DocumentError {
  Conflict
  InvalidPath
  NotRegular
  InvalidText
  TooLarge
  ReadOnly
  Io(String)
}

///|
let document_limit : Int32 = 128 * 1024

///|
// document_native.h stores three identities in order: root, parent and file.
let identity_words = 5

///|
let document_signature_words : Int32 = 3 * identity_words

///|
#borrow(root, path, buffer, signature)
extern "c" fn document_open_native(
  root : Bytes,
  path : Bytes,
  buffer : FixedArray[Byte],
  signature : FixedArray[UInt64],
) -> Int32 = "nb_document_open"

///|
#borrow(root, path, previous, signature, next, output)
extern "c" fn document_save_native(
  root : Bytes,
  path : Bytes,
  previous : Bytes,
  signature : FixedArray[UInt64],
  next : Bytes,
  output : FixedArray[UInt64],
) -> Int32 = "nb_document_save"

///|
fn document_error(code : Int32) -> DocumentError {
  match code {
    -1 => Conflict
    -2 => InvalidPath
    -3 => NotRegular
    -4 => TooLarge
    -5 => ReadOnly
    _ => Io(os_error(-code - 1024))
  }
}

///|
/// Immutable baseline for a regular UTF-8 file. Text includes any initial
/// BOM and original line endings. Each successful save supplies a new baseline.
struct DocumentFile {
  root : Bytes
  path : Bytes
  original : Bytes
  signature : FixedArray[UInt64]
  content : String
}

///|
/// Open a file relative to a caller-selected root. Directory components below
/// the root and the file itself must not be symlinks. The limit is 128 KiB.
pub fn DocumentFile::open(
  root : String,
  path : String,
) -> DocumentFile raise DocumentError {
  guard root != "" &&
    path != "" &&
    root.length() < 1024 &&
    path.length() < 1024 &&
    !root.contains("\u0000") &&
    !path.contains("\u0000") else {
    raise InvalidPath
  }
  let root = @utf8.encode(root) + b"\x00"
  let path = @utf8.encode(path) + b"\x00"
  let buffer = FixedArray::make(document_limit + 1, b'\x00')
  let signature = FixedArray::make(document_signature_words, 0UL)
  let result = document_open_native(root, path, buffer, signature)
  guard result >= 0 else { raise document_error(result) }
  document_from_snapshot(
    root,
    path,
    Bytes::from_array(buffer[:result]),
    signature,
  )
}

///|
fn document_from_snapshot(
  root : Bytes,
  path : Bytes,
  original : Bytes,
  signature : FixedArray[UInt64],
) -> DocumentFile raise DocumentError {
  let content = @utf8.decode(original) catch { _ => raise InvalidText }
  guard !content.contains("\u0000") else { raise InvalidText }
  { root, path, original, signature, content, }
}

///|
pub fn DocumentFile::text(self : DocumentFile) -> String {
  self.content
}

///|
/// Compare the captured file identities, including aliases and renames.
/// Use version() when a change to the bytes or parent must also invalidate a hit.
pub fn DocumentFile::same_file(
  self : DocumentFile,
  other : DocumentFile,
) -> Bool {
  for i in (2 * identity_words)..<document_signature_words {
    if self.signature[i] != other.signature[i] {
      return false
    }
  }
  true
}

///|
/// Replace the file atomically in its directory after checking its identity
/// and exact original bytes under an advisory lock. Callers sharing the file
/// must cooperate with the lock to exclude edits between validation and rename.
pub fn DocumentFile::save(
  self : DocumentFile,
  text : String,
) -> DocumentFile raise DocumentError {
  guard text.length() <= document_limit else { raise TooLarge }
  guard !text.contains("\u0000") else { raise InvalidText }
  let next = @utf8.encode(text)
  guard next.length() <= document_limit else { raise TooLarge }
  let decoded = @utf8.decode(next) catch { _ => raise InvalidText }
  guard decoded == text else { raise InvalidText }
  let signature = FixedArray::make(document_signature_words, 0UL)
  let result = document_save_native(
    self.root,
    self.path,
    self.original,
    self.signature,
    next,
    signature,
  )
  guard result == 0 else { raise document_error(result) }
  { ..self, original: next, signature, content: text, }
}

///|
#borrow(signature, original)
extern "c" fn document_version_native(
  signature : FixedArray[UInt64],
  original : Bytes,
) -> Bytes = "nb_document_version"

///|
/// Opaque persisted comparison token for the file's identity and exact bytes.
pub fn DocumentFile::version(self : DocumentFile) -> String {
  @utf8.decode_lossy(document_version_native(self.signature, self.original))
}

///|
extern "c" fn error_text(code : Int32) -> Bytes = "nb_files_error"

///|
fn os_error(code : Int32) -> String {
  @utf8.decode_lossy(error_text(code))
}
