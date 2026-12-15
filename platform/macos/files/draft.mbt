///|
#derive(Eq, Debug)
pub suberror DraftError {
  InvalidPath
  UnsafeStore
  WrongProject
  InvalidPayload
  TooLarge
  Busy
  Conflict
  Closed
  Io(String)
}

///|
let draft_limit : Int32 = 12 * 1024 * 1024

///|
priv type DraftHandle

///|
#borrow(root, path, outcome)
extern "c" fn draft_open_native(
  root : Bytes,
  path : Bytes,
  outcome : FixedArray[Int32],
) -> DraftHandle = "nb_draft_open"

///|
#borrow(handle, outcome)
extern "c" fn draft_load_native(
  handle : DraftHandle,
  outcome : FixedArray[Int32],
) -> Bytes = "nb_draft_load"

///|
#borrow(handle, bytes)
extern "c" fn draft_save_native(handle : DraftHandle, bytes : Bytes) -> Int32 = "nb_draft_save"

///|
#borrow(handle)
extern "c" fn draft_close_native(handle : DraftHandle) -> Unit = "nb_draft_close"

///|
fn draft_error(code : Int32) -> DraftError {
  match code {
    -1 => InvalidPath
    -2 => UnsafeStore
    -3 => WrongProject
    -4 => InvalidPayload
    -5 => TooLarge
    -6 => Busy
    -7 => Conflict
    -8 => Closed
    _ => Io(os_error(-code - 1024))
  }
}

///|
/// One exclusive session for a private recovery file outside the project.
pub struct DraftStore {
  priv handle : DraftHandle
}

///|
/// The absolute store path needs an existing parent outside the project.
/// A private sidecar lock at `absolute_path + ".lock"` remains in that
/// directory so concurrent sessions always lock the same object.
pub fn DraftStore::open(
  root : String,
  absolute_path : String,
) -> DraftStore raise DraftError {
  guard root != "" &&
    root.length() < 1024 &&
    absolute_path.has_prefix("/") &&
    absolute_path.length() < 1024 &&
    !root.contains("\u0000") &&
    !absolute_path.contains("\u0000") else {
    raise InvalidPath
  }
  let outcome = FixedArray::make(1, 0)
  let handle = draft_open_native(
    @utf8.encode(root) + b"\x00",
    @utf8.encode(absolute_path) + b"\x00",
    outcome,
  )
  guard outcome[0] == 0 else { raise draft_error(outcome[0]) }
  let store = { handle, }
  errdefer store.dispose()
  ignore(store.load())
  store
}

///|
pub fn DraftStore::load(self : DraftStore) -> String? raise DraftError {
  let outcome = FixedArray::make(1, 0)
  let bytes = draft_load_native(self.handle, outcome)
  if outcome[0] == 1 {
    return None
  }
  guard outcome[0] == 0 else { raise draft_error(outcome[0]) }
  let payload = @utf8.decode(bytes) catch { _ => raise InvalidPayload }
  Some(payload)
}

///|
/// Atomically publish up to 12 MiB of UTF-8. The caller owns its payload codec.
pub fn DraftStore::save(
  self : DraftStore,
  payload : String,
) -> Unit raise DraftError {
  guard payload.length() <= draft_limit else { raise TooLarge }
  let bytes = @utf8.encode(payload)
  guard bytes.length() <= draft_limit else { raise TooLarge }
  let decoded = @utf8.decode(bytes) catch { _ => raise InvalidPayload }
  guard decoded == payload else { raise InvalidPayload }
  let outcome = draft_save_native(self.handle, bytes)
  guard outcome == 0 else { raise draft_error(outcome) }
}

///|
/// Release the lock and directory descriptor. Calling twice is safe.
pub fn DraftStore::dispose(self : DraftStore) -> Unit {
  draft_close_native(self.handle)
}
