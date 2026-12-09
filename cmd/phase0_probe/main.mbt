///|
struct ProbeState {
  mut active : Bool
  mut ticks : Int32
}

///|
let app_state : ProbeState = { active: false, ticks: 0, }

///|
fn view_quads(s : ProbeState) -> Array[@macos.UberQuad] {
  let card_bg = @nb.Color::rgb(24, 28, 40)
  let card_border = @nb.Color::rgb(64, 76, 108)
  let shadow = @nb.Color::rgba(0, 0, 0, 140)
  let btn_bg = if s.active {
    @nb.Color::rgb(34, 197, 94)
  } else {
    @nb.Color::rgb(59, 130, 246)
  }
  let btn_border = @nb.Color::rgba(255, 255, 255, 90)
  [
    // Main card with rounded corners, border, and analytic SDF shadow
    {
      rect: @nb.Rect::new(120.0, 120.0, 1360.0, 760.0),
      corners: @nb.Corners::all(36.0),
      fill: card_bg,
      border: card_border,
      border_width: 3.0,
      shadow_blur: 32.0,
      shadow,
      shadow_offset_y: 14.0,
    },
    // Interactive toggle pill (also used as dirty-rect target)
    {
      rect: @nb.Rect::new(220.0, 520.0, 360.0, 112.0),
      corners: @nb.Corners::all(56.0),
      fill: btn_bg,
      border: btn_border,
      border_width: 2.0,
      shadow_blur: 16.0,
      shadow,
      shadow_offset_y: 6.0,
    },
  ]
}

///|
fn on_host_event(kind : Int32, a : Double, b : Double) -> Int32 {
  app_state.ticks = app_state.ticks + 1
  match @macos.ProbeEvent::from_raw(kind, a, b) {
    MouseDown(_, _) | RunLoopTick(_) => {
      app_state.active = !app_state.active
      let quads = @macos.encode_quads(view_quads(app_state))
      @macos.render_offscreen_dirty_quads(quads, 180, 480, 440, 200) catch {
        _ => ()
      }
    }
    KeyDown(_, _) | InsertText(_) | SetMarkedText(_, _) | Unknown(_, _, _) => ()
  }
  app_state.ticks
}

///|
fn run_probe() -> Unit raise @macos.ProbeError {
  println("=== NativeBit Phase 0 Probe ===")
  @macos.print_gpu_info()
  let arc = @macos.has_objc_arc()
  let uma = @macos.gpu_is_uma()
  let compile_ms = @macos.shader_compile_ms()
  println("objc_arc=\{arc} uma=\{uma} msl_compile_ms=\{compile_ms}")

  // 1. Register FuncRef callback
  @macos.register_probe_cb((kind, a, b) => on_host_event(kind, a, b))
  println("funcref_registered=true")

  // 2. Full offscreen render (1600x1000 Retina) with Uber-Quad + CoreText UTF-16 (CJK + Emoji)
  let quads0 = @macos.encode_quads(view_quads(app_state))
  let text = "NativeBit 原生自绘 🚀 120Hz Metal + CoreText"
  let text_color = @nb.Color::rgb(241, 245, 249)
  let glyphs = @macos.render_offscreen_full(
    1600, 1000, quads0, text, 220.0, 340.0, 52.0, text_color,
  )
  let px_card = @macos.read_offscreen_pixel(300, 200)
  let px_btn_before = @macos.read_offscreen_pixel(400, 576)
  println(
    "full_render: glyphs=\{glyphs} text_ms=\{@macos.last_text_ms()} gpu_ms=\{@macos.last_full_gpu_ms()}",
  )
  println(
    "pixel_card=\{px_card.to_uint()} pixel_btn_before=\{px_btn_before.to_uint()}",
  )

  // 3. Dirty-rect incremental redraw (only toggle button region)
  app_state.active = true
  let quads1 = @macos.encode_quads(view_quads(app_state))
  @macos.render_offscreen_dirty_quads(quads1, 180, 480, 440, 200)
  let px_card_after = @macos.read_offscreen_pixel(300, 200)
  let px_btn_after = @macos.read_offscreen_pixel(400, 576)
  println(
    "dirty_render: ok=true gpu_ms=\{@macos.last_dirty_gpu_ms()} card_unchanged=\{px_card == px_card_after} btn_changed=\{px_btn_before != px_btn_after}",
  )

  // 4. Save PNG to a portable temporary path for optional visual inspection
  let png_path : Bytes = b"/tmp/nativebit_phase0_probe.png"
  @macos.save_offscreen_png(png_path)
  println("png_saved=true path=/tmp/nativebit_phase0_probe.png")

  // 5. Micro-benchmark: 120 frames full vs 120 frames dirty-rect
  let mut full_sum = 0.0
  for i = 0; i < 120; i = i + 1 {
    let _ = @macos.render_offscreen_full(
      1600, 1000, quads1, text, 220.0, 340.0, 52.0, text_color,
    )
    full_sum = full_sum + @macos.last_full_gpu_ms()
  }
  let mut dirty_sum = 0.0
  for i = 0; i < 120; i = i + 1 {
    @macos.render_offscreen_dirty_quads(quads1, 180, 480, 440, 200)
    dirty_sum = dirty_sum + @macos.last_dirty_gpu_ms()
  }
  println(
    "bench_120f: avg_full_gpu_ms=\{full_sum / 120.0} avg_dirty_gpu_ms=\{dirty_sum / 120.0}",
  )

  // 6. Live AppKit Window + CAMetalLayer + RunLoop FuncRef probe (auto-closes after 3 ticks)
  @macos.run_window_probe(800, 500, 200)
  println("appkit_window_probe: ok=true runloop_cb_ticks=\{app_state.ticks}")
}

///|
fn main {
  run_probe() catch {
    err => {
      println("phase0_probe failed: \{@debug.to_string(err)}")
      abort("phase0_probe failed")
    }
  }
}
