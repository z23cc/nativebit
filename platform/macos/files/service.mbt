///|
#borrow(root, path)
extern "c" fn start(root : Bytes, path : Bytes) -> Int64 = "nb_files_start"

///|
extern "c" fn cancel(handle : Int64) -> Unit = "nb_files_cancel"

///|
extern "c" fn release(handle : Int64) -> Unit = "nb_files_release"

///|
extern "c" fn status(handle : Int64) -> Int32 = "nb_files_status"

///|
extern "c" fn count(handle : Int64) -> Int32 = "nb_files_count"

///|
extern "c" fn truncated(handle : Int64) -> Int32 = "nb_files_truncated"

///|
extern "c" fn watch_error(handle : Int64) -> Int32 = "nb_files_watch_error"

///|
extern "c" fn error_text(code : Int32) -> Bytes = "nb_files_error"

///|
extern "c" fn kind(handle : Int64, index : Int32) -> Int32 = "nb_files_kind"

///|
extern "c" fn name(handle : Int64, index : Int32) -> Bytes = "nb_files_name"

///|
extern "c" fn take_watch(handle : Int64) -> Int64 = "nb_files_take_watch"

///|
extern "c" fn watch_changed(handle : Int64) -> Int32 = "nb_files_watch_changed"

///|
extern "c" fn close_watch(handle : Int64) -> Unit = "nb_files_watch_close"

///|
priv struct Watch {
  folder_id : Int64
  handle : Int64
}

///|
/// One nonblocking filesystem session. Use with one tree on the window
/// thread, and dispose it when the window exits.
pub struct Service {
  priv root : Bytes
  priv watches : Map[String, Watch]
  priv mut job : (@filetree.Scan, Int64)?
  priv mut disposed : Bool
}

///|
pub fn Service::new(root : String) -> Service {
  { root: @utf8.encode(root), watches: Map([]), job: None, disposed: false, }
}

///|
fn Service::remove_watch(self : Service, path : String) -> Unit {
  if self.watches.get(path) is Some(watch) {
    close_watch(watch.handle)
    self.watches.remove(path)
  }
}

///|
/// Stop delivering results and release watches. An outstanding system call
/// can finish on the worker without blocking disposal.
pub fn Service::dispose(self : Service) -> Unit {
  self.disposed = true
  if self.job is Some((_, handle)) {
    release(handle)
    self.job = None
  }
  self.watches.each((_, watch) => close_watch(watch.handle))
  self.watches.clear()
}

///|
/// True while either a scan or a live watch needs to be polled.
pub fn Service::active(self : Service) -> Bool {
  self.job is Some(_) || !self.watches.is_empty()
}

///|
fn os_error(code : Int32) -> String {
  @utf8.decode_lossy(error_text(code))
}

///|
fn read_entries(handle : Int64) -> @filetree.Listing {
  let entries : Array[@filetree.Entry] = []
  let mut omitted = truncated(handle) != 0
  for i in 0..<count(handle) {
    let bytes = name(handle, i)
    let name = @utf8.decode(bytes) catch {
      _ => {
        omitted = true
        continue
      }
    }
    let kind = match kind(handle, i) {
      0 => @filetree.Directory
      1 => @filetree.File
      2 => @filetree.Symlink
      _ => @filetree.Other
    }
    entries.push({ name, kind, })
  }
  let code = watch_error(handle)
  {
    entries,
    truncated: omitted,
    watch_error: if code == 0 {
      None
    } else {
      Some(os_error(code))
    },
  }
}

///|
fn Watch::refresh_if_changed(
  self : Watch,
  tree : @filetree.Tree,
  path : String,
) -> Bool {
  match watch_changed(self.handle) {
    0 => false
    1 => {
      ignore(tree.refresh(path))
      false
    }
    _ => {
      tree.refresh_subtree(path)
      true
    }
  }
}

///|
fn Service::reap_watches(self : Service, tree : @filetree.Tree) -> Unit {
  let retired = []
  for path, watch in self.watches {
    if tree.folder_id(path) != Some(watch.folder_id) ||
      watch.refresh_if_changed(tree, path) {
      retired.push(path)
    }
  }
  for path in retired {
    self.remove_watch(path)
  }
}

///|
fn Service::complete_job(self : Service, tree : @filetree.Tree) -> Bool {
  guard self.job is Some((scan, handle)) else { return false }
  if tree.folder_id(scan.path) != Some(scan.folder_id) {
    cancel(handle)
  }
  let code = status(handle)
  guard code != 0 else { return false }
  self.job = None
  defer release(handle)
  let result = if code > 0 {
    Ok(read_entries(handle))
  } else {
    Err(os_error(-code))
  }
  guard tree.complete(scan, result) else { return false }
  // The new watch is registered by now. Drain the old one before closing it
  // so a rename during enumeration can still invalidate open descendants.
  if self.watches.get(scan.path) is Some(previous) {
    ignore(previous.refresh_if_changed(tree, scan.path))
  }
  self.remove_watch(scan.path)
  if code > 0 {
    let watch = take_watch(handle)
    if watch != 0L {
      self.watches[scan.path] = { folder_id: scan.folder_id, handle: watch, }
    }
  }
  true
}

///|
/// Check watches, consume at most one completed listing and start at most
/// one scan. The return value indicates a new visible snapshot.
pub fn Service::pump(self : Service, tree : @filetree.Tree) -> Bool {
  guard !self.disposed else { return false }
  let changed = self.complete_job(tree)
  self.reap_watches(tree)
  guard self.job is None && tree.next_scan() is Some(scan) else {
    return changed
  }
  let handle = start(self.root, @utf8.encode(scan.path))
  if handle < 0L {
    tree.complete(scan, Err(os_error((-handle).to_int()))) || changed
  } else {
    self.job = Some((scan, handle))
    changed
  }
}
