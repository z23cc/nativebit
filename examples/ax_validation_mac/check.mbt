///|
extern "C" fn start() -> Int32 = "nb_validation_start"

///|
extern "C" fn inspect_and_press(step : Int32) -> Int32 = "nb_validation_step"

///|
fn check_window(host : @runtime_abi.RuntimeHost) -> Unit raise {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let win = @mac.NativeWindow::new(ctx, b"NativeBit AX", 500, 450)
  defer win.destroy()
  win.show()
  let (w, h, scale) = win.metrics()
  guard w > 0 && h > 0 && scale > 0.0 else { fail("Window has no size") }
  let shaper = @mac.MacosTextShaper::for_window(ctx, win)
  let sig = @signal_host.SignalHost::new(
    host,
    win,
    width_pt=Float::from_int(w) / scale,
    height_pt=Float::from_int(h) / scale,
    scale~,
  )
  defer sig.shutdown() |> ignore
  guard start() == 1 && win.ax_is_active() else {
    fail("AX query did not activate window")
  }
  for step in 0..<5 {
    // AX publication is throttled. Wait for a fresh snapshot after each press.
    let previous = sig.stat(8)
    let deadline = @mac.host_now_ns() + 5000000000UL
    while sig.stat(8) == previous {
      guard @mac.host_now_ns() < deadline else {
        fail("AX timeout at step \{step}")
      }
      ctx.ack_barrier(sig.process(ctx.poll_dispatch(wait_ms=16)))
      let report = sig.step_report(shaper)
      guard report.error == 0 && sig.stat(9) == 0 else {
        fail(
          "Step \{step} failed, host error \{report.error}, AX refusals \{sig.stat(9)}",
        )
      }
      sig.check_stall()
    }
    guard inspect_and_press(step) == 1 else {
      fail("AX mismatch at step \{step}")
    }
  }
}
