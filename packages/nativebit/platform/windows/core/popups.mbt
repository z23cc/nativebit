///|
pub fn NativeWindow::install_popups(
  self : NativeWindow,
  runtime : @runtime_abi.RuntimeHost,
) -> Unit {
  self.popups = Some(
    @popups.Session::new(self.handle, runtime, screen_points=false),
  )
}

///|
pub fn NativeWindow::sync_popups(self : NativeWindow) -> Unit {
  if self.popups is Some(p) {
    p.sync()
  }
}

///|
fn NativeWindow::with_popups(
  self : NativeWindow,
  draw : () -> @engine.SubmitResult,
) -> @engine.SubmitResult {
  match self.popups {
    Some(p) => p.submit(draw)
    None => draw()
  }
}
