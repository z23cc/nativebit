///|
/// A window's file dialog port as its driver sees it. `DialogCompleted` names only the request,
/// so the group records which window and file session began each one, and forgets it when the
/// request is cancelled or completes, or the window goes.
priv struct GroupDialogPort {
  routes : Map[UInt64, (UInt32, UInt64)]
  wid : UInt32
  driver : @signal.SceneDriver
  inner : &@host.DialogPort
}

///|
impl @host.DialogPort for GroupDialogPort with fn begin_file_dialog(
  self,
  window_id,
  kind,
  spec,
) {
  let begun = self.inner.begin_file_dialog(window_id, kind, spec)
  if begun is Ok(req) {
    self.routes[req] = (self.wid, self.driver.window_serial())
  }
  begun
}

///|
impl @host.DialogPort for GroupDialogPort with fn cancel_file_dialog(
  self,
  req_id,
) {
  self.routes.remove(req_id)
  self.inner.cancel_file_dialog(req_id)
}
