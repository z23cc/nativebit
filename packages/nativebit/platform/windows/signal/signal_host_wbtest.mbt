///|
#cfg(platform="windows")
test "Signal dialogs and drops on a detached Windows window" {
  let ctx = @win.AppContext::new()
  defer ctx.destroy()
  let win = @win.NativeWindow::test_detached(7U)
  let window : &@signal_host.SignalWindowPort = SignalWinWindow::new(win)
  assert_eq(window.window_id(), 7U)
  window.set_file_drop(true)
  window.set_file_drop(false)
  let port : &@host.DialogPort = SignalDialogPort::{ ctx, win, }
  let spec = @host.FileDialogSpec::new()
  for id in [0U, 8U] {
    assert_eq(port.begin_file_dialog(id, OpenOne, spec), Err("unknown_window"))
  }
  assert_eq(
    port.begin_file_dialog(7U, OpenOne, spec),
    Err("dialog_begin_failed"),
  )
  let zero : &@host.DialogPort = SignalDialogPort::{
    ctx,
    win: @win.NativeWindow::test_detached(0U),
  }
  assert_eq(zero.begin_file_dialog(0U, OpenOne, spec), Err("unknown_window"))
}
