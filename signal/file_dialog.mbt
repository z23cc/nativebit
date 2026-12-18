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
  guard self.begin_consume() else {
    self.pending_input.push(
      Deliver(() => self.apply_dialog_completed(req_id, result) |> ignore),
    )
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
