///|
/// Win32 virtual keys for the letters the check types.
fn letter_vk(ch : Char) -> UInt32 raise {
  match ch {
    'h' => 0x48U
    'i' => 0x49U
    _ => fail("signal_min_win: no virtual key for \{ch}")
  }
}

///|
/// Drain the dispatch ledger into the Signal host, acknowledging any focus barrier.
fn pump(ctx : @win.AppContext, sig : @signal_host.SignalHost) -> Int32 raise {
  let batch = ctx.poll_dispatch(wait_ms=0)
  ctx.ack_barrier(sig.process(batch))
  batch.items.length()
}

///|
/// The NBAX node a TextField publishes, by `packed_id`.
fn field_packed_id(ax : FixedArray[Byte]) -> UInt64 raise {
  guard @host.decode_nbax_v5(ax) is Ok(p) else {
    fail("signal_min_win: the last NBAX packet does not decode as v5")
  }
  for n in p.nodes {
    if n.role is TextField {
      return n.packed_id
    }
  }
  fail("signal_min_win: no TextField in the NBAX tree")
}

///|
/// `--ci-smoke`: the shared check on a WARP logical window. Frames go through D3D11 and
/// DirectWrite, typing through the Win32 key encoder and the ledger, NBAX v5 through the UIA
/// bridge; TSF reports the composing session and UIA the field's bounds.
fn ci_smoke() -> @app.CheckReport raise {
  @host.check_host_protocol(@win.host_protocol_versions())
  let ctx = @win.AppContext::new_warp()
  defer ctx.destroy()
  guard ctx.is_warp() else {
    fail("signal_min_win: not rendering through WARP")
  }
  @host.check_nbax_v5(ctx.shell_caps())
  let win = ctx.test_create_logical_window(
    @app.check_width_pt, @app.check_height_pt, 1.0,
  )
  defer win.destroy()
  let wid = win.window_id()
  let shaper = @win.WinTextShaper::for_window(ctx, win)
  let app = @app.MinApp::load(platform="windows")
  defer app.host().close() |> ignore
  let d = app.host().driver()
  d.set_primary_mod(ctx.primary_mod())
  let port = @app.CheckPort::new(@win_signal.SignalWinWindow::new(win))
  let sig = @signal_host.SignalHost::new(
    app.host(),
    port,
    width_pt=Float::from_int(@app.check_width_pt),
    height_pt=Float::from_int(@app.check_height_pt),
  )
  guard ctx.test_enqueue_focus_barrier(0U, wid) != 0UL else {
    fail("signal_min_win: focus barrier not armed")
  }
  pump(ctx, sig) |> ignore
  let type_text : (String) -> Unit raise = text => {
    for ch in text {
      let vk = letter_vk(ch)
      guard ctx.test_enqueue_key(wid, vk, false, 0U, 0, ch.to_string()) &&
        ctx.test_enqueue_key(wid, vk, false, 0U, 1, "") else {
        fail("signal_min_win: key injection failed")
      }
    }
    guard pump(ctx, sig) > 0 else {
      fail("signal_min_win: typed keys produced no dispatch items")
    }
  }
  let composed : () -> Unit raise = () => {
    // The marked text was flushed in an Accepted frame, so TSF answers for its session.
    guard win.test_query_tsf_caret_screen_rect()
      is Some((_, _, _, _, session, _)) else {
      fail("signal_min_win: TSF has no caret rect while composing")
    }
    guard session == d.ime_session() else {
      fail(
        "signal_min_win: TSF session \{session} differs from the driver's \{d.ime_session()}",
      )
    }
  }
  let idle : () -> Unit raise = () => {
    let batch = ctx.poll_dispatch(wait_ms=16)
    ctx.ack_barrier(sig.process(batch))
  }
  let report = @app.run_check(
    app,
    sig,
    port,
    shaper,
    type_text~,
    composed~,
    idle~,
  )
  // The pick moved focus to the list: TSF was deactivated with the current session, so it has
  // no caret left to report.
  guard win.test_query_tsf_caret_screen_rect() is None else {
    fail("signal_min_win: TSF still reports a caret after focus left the field")
  }
  guard port.last_ax() is Some(ax) else {
    fail("signal_min_win: no NBAX packet")
  }
  let field = field_packed_id(ax)
  guard win.test_query_uia_node_screen_rect(field) is Some(_) else {
    fail("signal_min_win: UIA has no bounds for the text field")
  }
  report
}

///|
fn main {
  let args = @env.args()
  if args.length() > 1 && args[1] == "--ci-smoke" {
    let report = ci_smoke() catch {
      e => {
        println("WIN_SIGNAL_SMOKE_FAIL \{e}")
        @env.exit(1)
        return
      }
    }
    if report.digest() != @app.expected_digest {
      println(report.digest())
      println("WIN_SIGNAL_SMOKE_FAIL digest differs from expected_digest")
      @env.exit(1)
    }
    println("WIN_SIGNAL_SMOKE_PASS \{report.summary()}")
    return
  }
  let run = () => {
    let app = @app.MinApp::load(platform="windows")
    @win_signal.run_signal(
      app.host(),
      title="NativeBit Signal",
      width=@app.check_width_pt,
      height=@app.check_height_pt,
    )
  }
  run() catch {
    e => {
      println("signal_min_win: \{e}")
      @env.exit(1)
    }
  }
}
