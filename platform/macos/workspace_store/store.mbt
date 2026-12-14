///|
#derive(Debug)
pub suberror StoreError {
  InvalidPath
  ReadFailed
  WriteFailed
  TooLarge
  InvalidUtf8
  InvalidSnapshot(@workspace.WorkspaceError)
}

///|
pub enum RestoreOutcome {
  Restored(@workspace.WorkspaceSnapshot)
  Defaults(@workspace.WorkspaceSnapshot, StoreError?)
}

///|
pub struct WorkspaceStore {
  priv path : Bytes
}

///|
#borrow(path, buffer)
extern "c" fn read_file(
  path : Bytes,
  buffer : FixedArray[Byte],
  limit : Int32,
) -> Int32 = "nb_workspace_read"

///|
#borrow(path, payload)
extern "c" fn replace_file(path : Bytes, payload : Bytes, size : Int32) -> Bool = "nb_workspace_replace"

///|
pub fn WorkspaceStore::new(path : String) -> WorkspaceStore raise StoreError {
  if !path.has_prefix("/") ||
    path.has_suffix("/") ||
    path.has_suffix("/.") ||
    path.has_suffix("/..") ||
    path.contains("\u0000") {
    raise InvalidPath
  }
  { path: @utf8.encode(path) + b"\x00", }
}

///|
pub fn WorkspaceStore::save(
  self : WorkspaceStore,
  snapshot : @workspace.WorkspaceSnapshot,
) -> Unit raise StoreError {
  let data = @utf8.encode(snapshot.encode())
  if data.length() > @workspace.max_snapshot_bytes {
    raise TooLarge
  }
  if !replace_file(self.path, data, data.length()) {
    raise WriteFailed
  }
}

///|
pub fn WorkspaceStore::load(
  self : WorkspaceStore,
) -> @workspace.WorkspaceSnapshot? raise StoreError {
  let limit = @workspace.max_snapshot_bytes
  let buffer : FixedArray[Byte] = FixedArray::make(limit + 1, 0)
  let size = read_file(self.path, buffer, limit)
  match size {
    -1 => return None
    -2 => raise TooLarge
    -3 => raise ReadFailed
    _ => ()
  }
  let bytes = Bytes::from_array(buffer[:size])
  let json = @utf8.decode(bytes[:]) catch { _ => raise InvalidUtf8 }
  let snapshot = @workspace.WorkspaceSnapshot::decode(json) catch {
    error => raise InvalidSnapshot(error)
  }
  Some(snapshot)
}

///|
pub fn WorkspaceStore::restore(
  self : WorkspaceStore,
  defaults : @workspace.WorkspaceSnapshot,
) -> RestoreOutcome {
  let saved = self.load() catch {
    error => return Defaults(defaults, Some(error))
  }
  match saved {
    None => Defaults(defaults, None)
    Some(snapshot) =>
      Restored(@workspace.WorkspaceSnapshot::restore(snapshot, defaults))
  }
}
