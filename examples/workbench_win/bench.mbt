///|
/// The WARP gate reuses the live workload with a small logical window and never
/// publishes timing data. The live path stops the clock on return from Present.
/// W1 settles for one second, prints `BENCH_IDLE_READY` for the external CPU and Working Set
/// sampler, then blocks in `poll_dispatch` for `idle_ms` and reports ticks, submits and counters.
fn run_windows_bench(
  name : String,
  smoke~ : Bool,
  idle_ms~ : Int32 = 10000,
) -> Unit raise {
  let app = if smoke {
    @win.AppContext::new_warp()
  } else {
    @win.AppContext::new()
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
    @win.NativeWindow::new(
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
  let gen = win.metrics_gen()
  let (w, h, sc0) = win.metrics()
  guard w > 0 && h > 0 else { fail("missing initial viewport") }
  let scale : Float = if sc0 > 0.0 { sc0 } else { 1.0 }
  let (tb, left) = win.titlebar_insets()
  let w_pt = Float::from_int(w) / scale
  let h_pt = Float::from_int(h) / scale
  let shaper = @win.WinTextShaper::for_window(app, win)
  let icons = @win.WinIconPort::for_window(app, win)
  let wb = win_workbench(
    w_pt,
    h_pt,
    host_caps=app.caps(),
    icon_port=icons,
    titlebar_h=tb,
    safe_left=left,
  )
  win_mount(wb)
  let d = wb.driver()
  defer {
    d.scene().release_all_shapes(shaper)
    wb.ext().release_icons()
  }
  fn frame(now : UInt64) -> Unit raise {
    let result = win_frame(wb, shaper, now, w_pt, h_pt, scale, (b, s) => {
      win.submit_packet_ext(b, s)
    })
    guard result is Some(Accepted) else {
      fail("frame rejected: \{@debug.to_string(result)}")
    }
  }
  fn pump(wait_ms : Int32) -> Bool raise {
    let batch = app.poll_dispatch(wait_ms~)
    if batch.max_barrier_serial != 0UL {
      app.ack_barrier(batch.max_barrier_serial)
    }
    bench_closes(batch, wid)
  }
  frame(@win.host_now_ns())
  if name == "W1" {
    fn idle(ms : Int32) -> (Int32, Int32) raise {
      let mut ticks = 0
      let mut submits = 0
      let end = @win.host_now_ns() + ms.to_uint64() * 1_000_000UL
      while @win.host_now_ns() < end {
        let rem = ((end - @win.host_now_ns()) / 1_000_000UL).to_int()
        guard !pump(if rem > 1 { rem } else { 1 }) else {
          fail("window closed during idle")
        }
        if d.needs_frame() || d.ext_needs_frame() {
          ticks += 1
          let _ = win_frame(wb, shaper, @win.host_now_ns(), w_pt, h_pt, scale, (
            b,
            s,
          ) => {
            submits += 1
            win.submit_packet_ext(b, s)
          })
        }
      }
      (ticks, submits)
    }

    let _ = idle(if smoke { 50 } else { 1000 })
    let before = app.resource_counts()
    let encodes0 = d.staged_frames()
    if !smoke {
      println("BENCH_IDLE_READY")
      @win.host_flush_stdout()
    }
    let t0 = @win.host_now_ns()
    let (ticks, submits) = idle(if smoke { 200 } else { idle_ms })
    let elapsed_ms = (@win.host_now_ns() - t0).to_double() / 1.0e6
    let encodes1 = d.staged_frames()
    guard before is Some(before) &&
      app.resource_counts() is Some(after) &&
      after.atlas_mono_pages > 0U &&
      after.submits_accepted > 0U else {
      fail("host resource counters unavailable")
    }
    guard app.device_gen() == device && win.metrics_gen() == gen else {
      fail("device or window metrics changed")
    }
    if !smoke {
      guard !app.is_warp() else { fail("switched to WARP") }
      let report : Json = {
        "engine": "nativebit",
        "workload": "W1",
        "warp": false,
        "width_px": w,
        "height_px": h,
        "scale": scale,
        "idle_ms": elapsed_ms,
        "idle_ticks": ticks,
        "idle_submits": submits,
        "encodes_delta": encodes1 - encodes0,
        "counts_before": before,
        "counts_after": after,
      }
      println("BENCH_JSON:\{report.stringify()}")
      @win.host_flush_stdout()
    }
    return
  }
  if name == "W5" {
    let key = d.scene().find_unique_by_key(@wb_app.wb_search_key)
    guard d.scene().abs_rect(key) is Some(r) else {
      fail("missing search field")
    }
    let t = @win.host_now_ns()
    let x = r.x + r.w - 12.0
    let y = r.y + r.h / 2.0
    d.push_pointer(x, y, Down, now_ns=t, seq_id=1U)
    d.push_pointer(x, y, Up, now_ns=t, seq_id=1U)
    frame(t)
  }
  let before = wb.search_text()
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
      let close = pump(0)
      guard !close && win.is_key() else { fail("window closed or focus lost") }
    }
    let sy = 4000 + i * 420
    let ch = alpha[i % alpha.length()]
    let start = @win.host_now_ns()
    if name == "W2" {
      wb
      .work()
      .scroll_to(d.root_scope(), @wb_app.wb_vl_key, sy.to_double(), _ => ())
      |> ignore
    } else {
      d.push_host_key(
        Window,
        0U,
        0U,
        session=d.ime_session(),
        seq=(i + 1).to_uint64(),
        chars=ch,
        interps=[InsertText(-1, 0, ch)],
      )
    }
    frame(start)
    let end = @win.host_now_ns()
    if name == "W2" {
      let list = d.scene().find_unique_by_key(@wb_app.wb_vl_key)
      guard d.scene().scroll_offset_d(list) is Some((_, actual)) &&
        actual == sy.to_double() else {
        fail("scroll did not reach \{sy}")
      }
      progress = sy
    } else {
      expected += ch
      let text = wb.search_text()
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
    @win.host_flush_stdout()
  }
}

///|
/// Whether `batch` asks window `wid` to close.
fn bench_closes(batch : @host.DispatchBatch, wid : UInt32) -> Bool {
  for item in batch.items {
    if item is Events(w, evs) && w == wid {
      for ev in evs {
        if ev is Signal(_, _, CloseRequested) {
          return true
        }
      }
    }
  }
  false
}
