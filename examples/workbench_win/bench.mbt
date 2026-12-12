///|
/// The WARP gate reuses the live workload with a small logical window and never
/// publishes timing data. The live path stops the clock on return from Present.
fn run_windows_bench(name : String, smoke~ : Bool) -> Unit raise {
  let app = if smoke {
    @win_host.AppContext::new_warp()
  } else {
    @win_host.AppContext::new()
  }
  defer app.destroy()
  guard smoke || !app.is_warp() else { fail("WARP cannot supply live timings") }
  let (width, height) = if name == "W5" && !smoke {
    (2560, 1440)
  } else {
    (1080, 700)
  }
  let win = if smoke {
    app.test_create_logical_window(width, height, 1.0)
  } else {
    @win_host.NativeWindow::new(
      app,
      utf8_bytes("NativeBit Workbench"),
      width,
      height,
    )
  }
  defer win.destroy()
  if !smoke {
    win.show()
  }
  let wid = win.window_id()
  let device = app.device_gen()
  let (stable, gen, w, h, scale, tb, left) = read_window_metrics_snapshot(win)
  guard stable && w > 0 && h > 0 else { fail("missing initial viewport") }
  let shaper = @win_host.WinTextShaper::for_window(app, win)
  let icons = @win_host.WinIconPort::for_window(app, win)
  let host = WorkbenchHostAdapter::{ win, }
  let clip = @element.MemoryClipboard::new()
  let initial = WorkbenchState::initial(
    w_px=w,
    h_px=h,
    scale~,
    titlebar_h=tb,
    safe_left=left,
    primary_mod=app.primary_mod(),
    unified_titlebar=true,
  )
  let rt = @element.Runtime::new(
    workbench_app(),
    initial,
    Float::from_int(w) / scale,
    Float::from_int(h) / scale,
    scale,
    clear_color=initial.theme().bg_surface,
  )
  defer rt.dispose(shaper, icons)
  configure_runtime(rt, app)
  fn frame(events : Array[@engine.HostEvent], now : UInt64) -> Unit raise {
    let result = rt.frame_with_host_ext(
      events,
      now,
      shaper,
      icons,
      host,
      clip,
      fn(b, s) { win.submit_packet_ext(b, s) },
    )
    guard result is Some(Accepted) else {
      fail("frame rejected: \{@debug.to_string(result)}")
    }
  }
  frame([], @win_host.host_now_ns())
  if name == "W5" {
    let key = rt.scene().find_unique_by_key(@wb_app.wb_search_key)
    guard rt.scene().abs_rect(key) is Some(r) else {
      fail("missing search field")
    }
    let t = @win_host.host_now_ns()
    let x = r.x + r.w - 12.0
    let y = r.y + r.h / 2.0
    frame(
      [
        Pointer(wid, t, 1U, Down, Primary, 0U, x, y),
        Pointer(wid, t, 1U, Up, Primary, 0U, x, y),
      ],
      t,
    )
  }
  let before = rt.state().search.edit.edit.text
  let alpha = ["e", "t", "a", "o", "i", "n", "s", "r"]
  let steps = if smoke {
    2
  } else if name == "W2" {
    240
  } else if name == "W5" {
    60
  } else {
    0
  }
  let samples : Array[Double] = []
  let mut progress = 0
  let mut expected = before
  for i in 0..<steps {
    if !smoke {
      // Drain the Win32 queue between samples. Only scripted input is measured.
      let (batch, close) = filter_batch(app.poll_dispatch(wait_ms=0), wid)
      if batch.max_barrier_serial != 0UL {
        app.ack_barrier(batch.max_barrier_serial)
      }
      guard !close && win.is_key() else { fail("window closed or focus lost") }
    }
    let sy = 4000 + i * 420
    let ch = alpha[i % alpha.length()]
    let start = @win_host.host_now_ns()
    if name == "W2" {
      rt.request_scroll(@wb_app.wb_vl_key, 0.0, sy.to_double())
      frame([], start)
    } else {
      frame(
        [
          Key(
            wid,
            start,
            0U,
            0U,
            Down,
            false,
            false,
            rt.ime_session_id(),
            (i + 1).to_uint64(),
            ch,
            [InsertText(-1, 0, ch)],
          ),
        ],
        start,
      )
    }
    let end = @win_host.host_now_ns()
    if name == "W2" {
      let list = rt.scene().find_unique_by_key(@wb_app.wb_vl_key)
      guard rt.scene().scroll_offset_d(list) is Some((_, actual)) &&
        actual == sy.to_double() else {
        fail("scroll did not reach \{sy}")
      }
      progress = sy
    } else {
      expected += ch
      let text = rt.state().search.edit.edit.text
      guard text == expected else { fail("search edit mismatch at step \{i}") }
      progress = text.length() - before.length()
    }
    if !smoke {
      guard end > start else { fail("non-positive sample") }
      samples.push((end - start).to_double() / 1.0e6)
    }
  }
  guard app.device_gen() == device && win.metrics_gen() == gen else {
    fail("device or window metrics changed")
  }
  if !smoke {
    guard !app.is_warp() else { fail("switched to WARP") }
    let report : Json = {
      "engine": "nativebit",
      "workload": name,
      "warp": false,
      "width_px": w,
      "height_px": h,
      "scale": scale,
      "progress": progress,
      "samples_ms": samples,
    }
    println("BENCH_JSON:\{report.stringify()}")
    @win_host.host_flush_stdout()
  }
}
