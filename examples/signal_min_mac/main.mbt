///|
/// Runs the shared check in an on-screen window. The window's own AX bridge takes every NBAX
/// v5 packet the check publishes.
fn check() -> @app.CheckReport raise {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let win = @mac.NativeWindow::new(
    ctx, b"NativeBit Signal check", @app.check_width_pt, @app.check_height_pt,
  )
  defer win.destroy()
  let shaper = @mac.MacosTextShaper::for_window(ctx, win)
  let app = @app.MinApp::load(platform="macos")
  defer app.host().close() |> ignore
  app.host().driver().set_primary_mod(ctx.primary_mod())
  win.show()
  let (w_px, h_px, s) = win.metrics()
  guard w_px > 0 && h_px > 0 && s > 0.0 else {
    fail("signal_min_mac: window has no size")
  }
  let port = @app.CheckPort::new(win)
  let sig = @signal_host.SignalHost::new(
    app.host(),
    port,
    width_pt=Float::from_int(w_px) / s,
    height_pt=Float::from_int(h_px) / s,
    scale=s,
  )
  // A window without a drawable asks for a retry; wait a display interval as `run_signal` does.
  let idle : () -> Unit raise = () => {
    let batch = ctx.poll_dispatch(wait_ms=16)
    ctx.ack_barrier(sig.process(batch))
  }
  @app.run_check(app, sig, port, shaper, idle~)
}

///|
fn main {
  let args = @env.args()
  if args.length() > 1 && args[1] == "--check" {
    let report = check() catch {
      e => {
        println("MAC_SIGNAL_CHECK_FAIL \{e}")
        @env.exit(1)
        return
      }
    }
    if report.digest() != @app.expected_digest {
      println(report.digest())
      println("MAC_SIGNAL_CHECK_FAIL digest differs from expected_digest")
      @env.exit(1)
    }
    println("MAC_SIGNAL_CHECK_PASS \{report.summary()}")
    return
  }
  let run = () => {
    let app = @app.MinApp::load(platform="macos")
    @mac.run_signal(
      app.host(),
      title="NativeBit Signal",
      width=@app.check_width_pt,
      height=@app.check_height_pt,
    )
  }
  run() catch {
    e => {
      println("signal_min_mac: \{e}")
      @env.exit(1)
    }
  }
}
