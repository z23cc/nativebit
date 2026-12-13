///|
extern "C" fn nb_host_window_set_file_drop(
  window_handle : Int64,
  enabled : Int32,
) -> Int32 = "nb_host_window_set_file_drop"

///|
/// Most paths one pick or drop may deliver.
let file_inbox_max_paths : Int32 = 8

///|
/// One window's opt-in file picker and file drop target. Only the window it is bound to by
/// `run_with_commands` accepts drops, and only the newest unread result is kept.
pub struct FileInbox {
  priv mut ctx : AppContext?
  priv mut win : NativeWindow?
  priv mut pending_req : UInt64
  priv mut result : Result[Array[String], Unit]?
  // Set when a result arrives with no OS event behind it, so the loop polls once more.
  priv mut wake : Bool
}

///|
pub fn FileInbox::new() -> FileInbox {
  { ctx: None, win: None, pending_req: 0UL, result: None, wake: false, }
}

///|
/// Open the system multi-file picker owned by the bound window, on a worker thread so the UI
/// thread keeps running. UI thread only. Does nothing while a picker is already open; an unbound
/// inbox or a picker that cannot open yields `Err`.
pub fn FileInbox::choose(self : FileInbox) -> Unit {
  guard self.ctx is Some(ctx) && self.win is Some(win) else {
    self.deliver(Err(()))
    return
  }
  if self.pending_req != 0UL {
    return
  }
  let req = ctx.begin_file_dialog(win, OpenMany, @element.FileDialogSpec::new()) catch {
    _ => {
      self.deliver(Err(()))
      return
    }
  }
  self.pending_req = req
}

///|
/// The newest unread pick or drop: `None` when there is nothing new or the picker was cancelled,
/// `Some(Err(()))` on failure or too many files, otherwise 1 to 8 absolute paths.
pub fn FileInbox::take(self : FileInbox) -> Result[Array[String], Unit]? {
  let out = self.result
  self.result = None
  out
}

///|
fn FileInbox::deliver(
  self : FileInbox,
  res : Result[Array[String], Unit],
) -> Unit {
  self.result = Some(res)
  self.wake = true
}

///|
/// `X:\...` or `X:/...` drive paths and `\\server\share` or `\\?\` paths.
fn file_inbox_is_absolute(path : String) -> Bool {
  if path.has_prefix("\\\\") {
    return true
  }
  guard path.length() >= 3 else { return false }
  let drive = path.code_unit_at(0).to_int()
  (
    (drive >= 'A'.to_int() && drive <= 'Z'.to_int()) ||
    (drive >= 'a'.to_int() && drive <= 'z'.to_int())
  ) &&
  path.code_unit_at(1).to_int() == ':'.to_int() &&
  (
    path.code_unit_at(2).to_int() == '\\'.to_int() ||
    path.code_unit_at(2).to_int() == '/'.to_int()
  )
}

///|
fn file_inbox_accept(paths : Array[String]) -> Result[Array[String], Unit] {
  guard !paths.is_empty() && paths.length() <= file_inbox_max_paths else {
    return Err(())
  }
  for path in paths {
    guard file_inbox_is_absolute(path) else { return Err(()) }
  }
  Ok(paths)
}

///|
fn FileInbox::bind(
  self : FileInbox,
  ctx : AppContext,
  win : NativeWindow,
) -> Unit {
  self.detach()
  self.result = None
  self.wake = false
  self.ctx = Some(ctx)
  self.win = Some(win)
  let _ = nb_host_window_set_file_drop(win.handle, 1)
}

///|
/// Stop accepting drops and close an open picker; an unread result stays readable.
fn FileInbox::detach(self : FileInbox) -> Unit {
  if self.ctx is Some(ctx) && self.pending_req != 0UL {
    let _ = ctx.cancel_file_dialog(self.pending_req)
  }
  if self.win is Some(win) {
    let _ = nb_host_window_set_file_drop(win.handle, 0)
  }
  self.ctx = None
  self.win = None
  self.pending_req = 0UL
}

///|
/// Pick this inbox's picker result and its window's drops out of a dispatch batch. The batch
/// is left intact so its barrier is still acknowledged.
fn FileInbox::route(self : FileInbox, batch : @element.DispatchBatch) -> Unit {
  guard self.win is Some(win) else { return }
  for item in batch.items {
    match item {
      Command(DialogCompleted(req, res)) if req != 0UL &&
        req == self.pending_req => {
        self.pending_req = 0UL
        match res {
          Selected(paths) => self.deliver(file_inbox_accept(paths))
          Cancelled => ()
          Failed(_) => self.deliver(Err(()))
        }
      }
      Command(FilesDropped(wid, _, _, paths)) if wid == win.window_id() =>
        self.deliver(file_inbox_accept(paths))
      _ => ()
    }
  }
}

///|
/// Zero once after a result that no OS event will follow, otherwise `wait_ms` unchanged.
fn FileInbox::cap_wait_ms(self : FileInbox, wait_ms : Int32) -> Int32 {
  if self.wake {
    self.wake = false
    if self.result is Some(_) {
      return 0
    }
  }
  wait_ms
}
