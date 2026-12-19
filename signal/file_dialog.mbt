///|
priv struct DialogRequest {
  id : UInt64
  scope : Scope
  on_done : (@host.DialogResult) -> Unit
  mut live : Bool
}

///|
/// The driver's file dialog port. Fixed by the first request for the driver's lifetime,
/// so a late completion from one port can never collide with a request id of another.
priv struct FileDialogs {
  mut port : &@host.DialogPort
  mut locked : Bool
  requests : Array[DialogRequest]
}

///|
/// Binds the file dialog port. Refused once any request has been made, even after every
/// request completed or was cancelled.
pub fn SceneDriver::set_dialog_port(
  self : SceneDriver,
  port : &@host.DialogPort,
) -> Bool {
  match self.dialogs {
    Some(st) if st.locked => false
    Some(st) => {
      st.port = port
      true
    }
    None => {
      self.dialogs = Some({ port, locked: false, requests: [], })
      true
    }
  }
}

///|
/// The id of the host window this driver draws into, for `begin_file_dialog`; `0` until a
/// host attaches a window. A desktop host's port refuses any other id.
pub fn SceneDriver::window_id(self : SceneDriver) -> UInt32 {
  self.window_id
}

///|
/// Called by the host that owns the window, before the app mounts.
pub fn SceneDriver::set_window_id(self : SceneDriver, id : UInt32) -> Unit {
  self.window_id = id
}

///|
/// Cancels every pending file dialog and drops its completion, as disposing each owner
/// would. A host calls it before the window and its port go away.
pub fn SceneDriver::cancel_file_dialogs(self : SceneDriver) -> Unit {
  guard self.dialogs is Some(st) else { return }
  for req in st.requests.copy() {
    req.scope.dispose()
  }
}

///|
/// Asks the host for a file dialog on `window_id`. `on_done` runs once, as application
/// code, when the completion arrives and `owner` is still alive; disposing `owner` first
/// cancels a pending request and drops its completion.
pub fn SceneDriver::begin_file_dialog(
  self : SceneDriver,
  owner : Scope,
  window_id : UInt32,
  kind : @host.FileDialogKind,
  spec : @host.FileDialogSpec,
  on_done : (@host.DialogResult) -> Unit,
) -> Result[UInt64, String] {
  guard self.dialogs is Some(st) else { return Err("no dialog port") }
  guard self.owns_scope(owner) else { return Err("owner not alive") }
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
/// Arriving while a frame is in flight, it waits in line with the other input.
pub fn SceneDriver::push_dialog_completed(
  self : SceneDriver,
  req_id : UInt64,
  result : @host.DialogResult,
) -> Bool {
  guard self.begin_consume(
    Deliver(() => self.apply_dialog_completed(req_id, result) |> ignore),
  ) else {
    return true
  }
  let delivered = self.apply_dialog_completed(req_id, result)
  self.end_consume()
  delivered
}

///|
fn SceneDriver::apply_dialog_completed(
  self : SceneDriver,
  req_id : UInt64,
  result : @host.DialogResult,
) -> Bool {
  guard self.dialogs is Some(st) else { return false }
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
priv struct DropTarget {
  scope : Scope
  on_drop : (Array[String]) -> Unit
}

///|
/// Takes the files dropped on the window while `scope` is alive. Only the newest live
/// registration receives a drop; when it goes, the one before it receives again. Paths are
/// handed over as the host reported them, unchecked. Refused for a scope this driver does
/// not own.
pub fn SceneDriver::on_files_dropped(
  self : SceneDriver,
  scope : Scope,
  on_drop : (Array[String]) -> Unit,
) -> Bool {
  guard self.owns_scope(scope) else { return false }
  let target : DropTarget = { scope, on_drop, }
  self.drops.push(target)
  scope.on_cleanup(() => {
    if self.drops.search_by(t => physical_equal(t, target)) is Some(i) {
      self.drops.remove(i) |> ignore
    }
  })
  true
}

///|
/// Whether any live registration takes drops: the host accepts drops on the window only then.
pub fn SceneDriver::accepts_file_drops(self : SceneDriver) -> Bool {
  self.drop_target() is Some(_)
}

///|
fn SceneDriver::drop_target(self : SceneDriver) -> DropTarget? {
  for i = self.drops.length() - 1; i >= 0; i = i - 1 {
    if self.owns_scope(self.drops[i].scope) {
      return Some(self.drops[i])
    }
  }
  None
}

///|
/// Files dropped on this driver's window. The receiver is chosen when the drop's turn comes
/// in the input queue, so input ahead of it that swaps the registration is seen; with no
/// live registration then, the drop is discarded. Returns whether it was delivered, `true`
/// when it was queued.
pub fn SceneDriver::push_files_dropped(
  self : SceneDriver,
  paths : Array[String],
) -> Bool {
  let paths = paths.copy()
  guard self.begin_consume(
    Deliver(() => self.apply_files_dropped(paths) |> ignore),
  ) else {
    return true
  }
  let delivered = self.apply_files_dropped(paths)
  self.end_consume()
  delivered
}

///|
fn SceneDriver::apply_files_dropped(
  self : SceneDriver,
  paths : Array[String],
) -> Bool {
  guard self.drop_target() is Some(target) else { return false }
  self.invoke_app(() => (target.on_drop)(paths))
  true
}
