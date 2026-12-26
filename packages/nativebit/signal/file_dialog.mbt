///|
priv struct DialogRequest {
  id : UInt64
  scope : Scope
  on_done : (@host.DialogResult) -> Unit
  mut live : Bool
}

///|
/// A session's file dialog port. Fixed by the session's first request, so a late completion
/// from one port can never collide with a request id of another.
priv struct FileDialogs {
  mut port : &@host.DialogPort
  mut locked : Bool
  requests : Array[DialogRequest]
}

///|
priv struct DropTarget {
  scope : Scope
  on_drop : (Array[String]) -> Unit
}

///|
/// Rule K: the file events of one window binding. Its dialog port and requests, its drop
/// registrations and the file events queued for it end with it, so a driver reused for a
/// later window starts with none of them. Sessions are told apart by identity and `serial`,
/// never by window id, which a later window may repeat.
///
/// A driver starts with an unbound session. Tests and replays without a window use it as is;
/// the first window adopts it, and every later window gets a fresh one.
priv struct FileSession {
  /// `0` for the unbound session a driver starts with.
  mut serial : UInt64
  mut window_id : UInt32
  /// Bound to a host window.
  mut bound : Bool
  /// A host loop drives the bound window.
  mut attached : Bool
  mut live : Bool
  mut dialogs : FileDialogs?
  mut info : ((String) -> PasteFile?)?
  mut save : ((String, Bytes, (ClipboardResult) -> Unit) -> Unit)?
  drops : Array[DropTarget]
  zones : Array[FileZone]
  promises : Array[Scope]
  exports : Array[Scope]
  mut over : FileZone?
  mut types : String
  mut closing : (Scope, () -> Unit)?
}

///|
fn FileSession::new(serial : UInt64) -> FileSession {
  {
    serial,
    window_id: 0U,
    bound: false,
    attached: false,
    live: true,
    dialogs: None,
    info: None,
    save: None,
    drops: [],
    zones: [],
    promises: [],
    exports: [],
    over: None,
    types: "",
    closing: None,
  }
}

///|
/// Whether `s` is the session file events currently go to.
fn SceneDriver::file_session_current(
  self : SceneDriver,
  s : FileSession,
) -> Bool {
  s.live && physical_equal(self.files, s)
}

///|
/// Binds this driver to a host window before it is shown, with the window's file dialog
/// port. Refused while another bound window is still open (a driver drives at most one). The
/// first window adopts what was set up before it; a later one starts a fresh session with no
/// port, request or drop registration of an earlier window.
pub fn SceneDriver::bind_window(
  self : SceneDriver,
  window_id : UInt32,
  dialogs? : &@host.DialogPort,
) -> Bool {
  let cur = self.files
  guard !(cur.live && cur.bound) else { return false }
  let s = if cur.live && cur.serial == 0UL {
    // The unbound session is adopted in place: its registrations' cleanups hold it.
    if dialogs is Some(_) && cur.dialogs is Some(st) && st.locked {
      return false
    }
    cur.serial = self.next_file_serial()
    cur
  } else {
    FileSession::new(self.next_file_serial())
  }
  s.window_id = window_id
  s.bound = true
  self.files = s
  if dialogs is Some(port) {
    self.set_dialog_port(port) |> ignore
  }
  true
}

///|
fn SceneDriver::next_file_serial(self : SceneDriver) -> UInt64 {
  self.file_serial = self.file_serial + 1UL
  self.file_serial
}

///|
/// Called by the host loop for its window: takes the session `bind_window` opened for
/// `window_id`, or binds one now when none is open. `None` while another host loop drives a
/// live window. Returns the session's serial, which `detach_window` takes.
pub fn SceneDriver::attach_window(
  self : SceneDriver,
  window_id : UInt32,
) -> UInt64? {
  let cur = self.files
  if cur.live && cur.bound {
    guard !cur.attached && cur.window_id == window_id else { return None }
  } else if !self.bind_window(window_id) {
    return None
  }
  self.files.attached = true
  Some(self.files.serial)
}

///|
/// The serial of the open window session, `0` when no window is bound.
pub fn SceneDriver::window_serial(self : SceneDriver) -> UInt64 {
  if self.files.live && self.files.bound {
    self.files.serial
  } else {
    0UL
  }
}

///|
/// Installs the mounted application's final snapshot hook for this window.
/// It runs once, after file inputs are revoked but before the host releases
/// the application. A remount replaces the old registration.
pub fn SceneDriver::on_window_closing(
  self : SceneDriver,
  owner : Scope,
  snapshot : () -> Unit,
) -> Bool {
  let s = self.files
  guard s.live && self.owns_scope(owner) else { return false }
  let registration = (owner, snapshot)
  s.closing = Some(registration)
  owner.on_cleanup(() => {
    if s.closing is Some(current) && physical_equal(current, registration) {
      s.closing = None
    }
  })
  true
}

///|
/// Ends the window session `serial` before its window goes away: no file event reaches the
/// app from it any more, pending dialogs are cancelled through its port and the port is
/// released. Ignored for a session already closed, so an old window's cleanup never touches
/// a newer one.
pub fn SceneDriver::detach_window(self : SceneDriver, serial : UInt64) -> Bool {
  let s = self.files
  guard s.live && s.bound && s.serial == serial else { return false }
  self.unlock_pointer()
  self.lock_port = None
  s.live = false
  self.set_drag_picker(None)
  self.end_pointer(Cancel) |> ignore
  if s.dialogs is Some(st) {
    for req in st.requests.copy() {
      req.scope.dispose()
    }
  }
  s.dialogs = None
  s.info = None
  s.save = None
  s.drops.clear()
  s.zones.clear()
  for scope in s.promises.copy() {
    scope.dispose()
  }
  for scope in s.exports.copy() {
    scope.dispose()
  }
  s.over = None
  if s.closing is Some((owner, snapshot)) {
    s.closing = None
    if !owner.is_disposed() {
      snapshot()
    }
  }
  true
}

///|
/// Binds the file dialog port of the current session. Refused once the session made any
/// request, even after every request completed or was cancelled, and after the session's
/// window closed.
pub fn SceneDriver::set_dialog_port(
  self : SceneDriver,
  port : &@host.DialogPort,
) -> Bool {
  let s = self.files
  guard s.live else { return false }
  match s.dialogs {
    Some(st) if st.locked => false
    Some(st) => {
      st.port = port
      true
    }
    None => {
      s.dialogs = Some({ port, locked: false, requests: [], })
      true
    }
  }
}

///|
pub fn SceneDriver::set_web_files(
  self : SceneDriver,
  info : (String) -> PasteFile?,
  save : (String, Bytes, (ClipboardResult) -> Unit) -> Unit,
) -> Unit {
  self.files.info = Some(info)
  self.files.save = Some(save)
}

///|
pub fn SceneDriver::web_file(self : SceneDriver, key : String) -> PasteFile? {
  match self.files.info {
    Some(info) => info(key)
    None => None
  }
}

///|
pub fn SceneDriver::write_web_file(
  self : SceneDriver,
  key : String,
  bytes : Bytes,
  done : (ClipboardResult) -> Unit,
) -> Unit {
  guard self.files.save is Some(write) else { return done(Unavailable) }
  write(key, bytes, done)
}

///|
/// The id of the host window this driver draws into, for `begin_file_dialog`; `0` while no
/// window is bound or after it closed. A desktop host's port refuses any other id.
pub fn SceneDriver::window_id(self : SceneDriver) -> UInt32 {
  if self.files.live {
    self.files.window_id
  } else {
    0U
  }
}

///|
/// Asks the host for a file dialog on `window_id`. `on_done` runs once, as application
/// code, when the completion arrives and `owner` is still alive; disposing `owner` first
/// cancels a pending request and drops its completion, as does closing the window.
pub fn SceneDriver::begin_file_dialog(
  self : SceneDriver,
  owner : Scope,
  window_id : UInt32,
  kind : @host.FileDialogKind,
  spec : @host.FileDialogSpec,
  on_done : (@host.DialogResult) -> Unit,
) -> Result[UInt64, String] {
  guard self.files.live else { return Err("window closed") }
  guard self.files.dialogs is Some(st) else { return Err("no dialog port") }
  guard self.owns_scope(owner) else { return Err("owner not alive") }
  if self.lock is Some(lock) {
    (lock.finish)(System)
  }
  st.locked = true
  let id = match st.port.begin_file_dialog(window_id, kind, spec) {
    Ok(id) => id
    Err(e) => return Err(e)
  }
  let scope = owner.child()
  let req : DialogRequest = { id, scope, on_done, live: true, }
  st.requests.push(req)
  scope.on_cleanup(() => {
    if req.live {
      req.live = false
      st.requests.retain(r => !physical_equal(r, req))
      st.port.cancel_file_dialog(id) |> ignore
    }
  })
  Ok(id)
}

///|
/// A dialog completion from the host. Unknown, repeated and orphaned ids are dropped.
/// Arriving inside a frame or a callback, it waits in line with the other input; it belongs to
/// the session it arrived in and is dropped if that session closed meanwhile.
pub fn SceneDriver::push_dialog_completed(
  self : SceneDriver,
  req_id : UInt64,
  result : @host.DialogResult,
) -> Bool {
  let s = self.files
  guard self.begin_consume(
    Deliver(() => self.apply_dialog_completed(s, req_id, result) |> ignore),
  ) else {
    return true
  }
  let delivered = self.apply_dialog_completed(s, req_id, result)
  self.end_consume()
  delivered
}

///|
fn SceneDriver::apply_dialog_completed(
  self : SceneDriver,
  s : FileSession,
  req_id : UInt64,
  result : @host.DialogResult,
) -> Bool {
  guard self.file_session_current(s) && s.dialogs is Some(st) else {
    return false
  }
  guard st.requests.search_by(r => r.id == req_id) is Some(i) else {
    return false
  }
  let req = st.requests.remove(i)
  req.live = false
  req.scope.dispose()
  self.invoke_app(() => (req.on_done)(result))
  true
}

///|
/// Takes the files dropped on the window while `scope` is alive. Only the newest live
/// registration receives a drop; when it goes, the one before it receives again. Paths are
/// handed over as the host reported them, unchecked. A registration ends with the window it
/// was made for. Refused for a scope this driver does not own, and after the window closed.
pub fn SceneDriver::on_files_dropped(
  self : SceneDriver,
  scope : Scope,
  on_drop : (Array[String]) -> Unit,
) -> Bool {
  let s = self.files
  guard s.live && self.owns_scope(scope) else { return false }
  let target : DropTarget = { scope, on_drop, }
  s.drops.push(target)
  scope.on_cleanup(() => {
    if s.drops.search_by(t => physical_equal(t, target)) is Some(i) {
      s.drops.remove(i) |> ignore
    }
  })
  true
}

///|
/// Whether any live registration takes drops: the host accepts drops on the window only then.
pub fn SceneDriver::accepts_file_drops(self : SceneDriver) -> Bool {
  !self.files.promises.is_empty() ||
  !self.files.zones.is_empty() ||
  self.drop_target(self.files) is Some(_)
}

///|
/// The promises adapter reserves a drop region until its node or window closes.
pub fn SceneDriver::reserve_promises(
  self : SceneDriver,
  node : NodeHandle,
) -> Scope? {
  let s = self.files
  guard s.live && self.owns_node(node) && node.is_alive() else { return None }
  Some(file_scope(s.promises, node.scope()))
}

///|
fn file_scope(list : Array[Scope], parent : Scope) -> Scope {
  let scope = parent.child()
  list.push(scope)
  scope.on_cleanup(() => list.retain(other => !physical_equal(scope, other)))
  scope
}

///|
/// Keep a promise writer attached to both the source scope and this window session.
pub fn SceneDriver::export_scope(self : SceneDriver, parent : Scope) -> Scope? {
  guard self.window_id() != 0U && self.owns_scope(parent) else { return None }
  Some(file_scope(self.files.exports, parent))
}

///|
fn SceneDriver::drop_target(self : SceneDriver, s : FileSession) -> DropTarget? {
  guard self.file_session_current(s) else { return None }
  for i = s.drops.length() - 1; i >= 0; i = i - 1 {
    if self.owns_scope(s.drops[i].scope) {
      return Some(s.drops[i])
    }
  }
  None
}

///|
/// Files dropped on this driver's window. The receiver is chosen when the drop's turn comes
/// in the input queue, so input ahead of it that swaps the registration is seen; with no
/// live registration then, or once the window it was dropped on closed, the drop is
/// discarded. Returns whether it was delivered, `true` when it was queued.
pub fn SceneDriver::push_files_dropped(
  self : SceneDriver,
  paths : Array[String],
) -> Bool {
  let s = self.files
  let paths = paths.copy()
  guard self.begin_consume(
    Deliver(() => self.apply_files_dropped(s, paths) |> ignore),
  ) else {
    return true
  }
  let delivered = self.apply_files_dropped(s, paths)
  self.end_consume()
  delivered
}

///|
fn SceneDriver::apply_files_dropped(
  self : SceneDriver,
  s : FileSession,
  paths : Array[String],
) -> Bool {
  guard self.drop_target(s) is Some(target) else { return false }
  self.invoke_app(() => (target.on_drop)(paths))
  true
}
