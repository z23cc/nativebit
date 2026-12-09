///|
struct ProbeState {
  mut active : Bool
  mut ticks : Int32
}

///|
let app_state : ProbeState = { active: false, ticks: 0, }

///|
fn view_quads(s : ProbeState) -> Array[@macos.UberQuad] {
  let card_bg = @macos.pack_rgba(24, 28, 40, 255)
  let card_border = @macos.pack_rgba(64, 76, 108, 255)
  let shadow = @macos.pack_rgba(0, 0, 0, 140)
  let btn_bg = if s.active {
    @macos.pack_rgba(34, 197, 94, 255)
  } else {
    @macos.pack_rgba(59, 130, 246, 255)
  }
  let btn_border = @macos.pack_rgba(255, 255, 255, 90)
  [
    // Main card with rounded corners, border, and analytic SDF shadow
    {
      x: 120.0,
      y: 120.0,
      w: 1360.0,
      h: 760.0,
      r_tl: 36.0,
      r_tr: 36.0,
      r_br: 36.0,
      r_bl: 36.0,
      fill_rgba: card_bg,
      border_rgba: card_border,
      border_width: 3.0,
      shadow_blur: 32.0,
      shadow_rgba: shadow,
      shadow_offset_y: 14.0,
    },
    // Interactive toggle pill (also used as dirty-rect target)
    {
      x: 220.0,
      y: 520.0,
      w: 360.0,
      h: 112.0,
      r_tl: 56.0,
      r_tr: 56.0,
      r_br: 56.0,
      r_bl: 56.0,
      fill_rgba: btn_bg,
      border_rgba: btn_border,
      border_width: 2.0,
      shadow_blur: 16.0,
      shadow_rgba: shadow,
      shadow_offset_y: 6.0,
    },
  ]
}

///|
fn on_host_event(kind : Int32, _a : Double, _b : Double) -> Int32 {
  app_state.ticks = app_state.ticks + 1
  if kind == 1 || kind == 10 {
    app_state.active = !app_state.active
    let quads = @macos.encode_quads(view_quads(app_state))
    let _ = @macos.render_offscreen_dirty_quads(quads, 180, 480, 440, 200)
  }
  app_state.ticks
}

///|
fn main {
  println("=== NativeBit Phase 0 Probe ===")
  @macos.print_gpu_info()
  let arc = @macos.has_objc_arc()
  let uma = @macos.gpu_is_uma()
  let compile_ms = @macos.shader_compile_ms()
  println("objc_arc=\{arc} uma=\{uma} msl_compile_ms=\{compile_ms}")

  // 1. Register FuncRef callback
  let reg_ok = @macos.register_probe_cb((kind, a, b) => {
    on_host_event(kind, a, b)
  })
  println("funcref_registered=\{reg_ok}")

  // 2. Full offscreen render (1600x1000 Retina) with Uber-Quad + CoreText UTF-16 (CJK + Emoji)
  let quads0 = @macos.encode_quads(view_quads(app_state))
  let text = "NativeBit 原生自绘 🚀 120Hz Metal + CoreText"
  let glyphs = @macos.render_offscreen_full(
    1600,
    1000,
    quads0,
    text,
    220.0,
    340.0,
    52.0,
    @macos.pack_rgba(241, 245, 249, 255),
  )
  let px_card = @macos.read_offscreen_pixel_rgba(300, 200)
  let px_btn_before = @macos.read_offscreen_pixel_rgba(400, 576)
  println(
    "full_render: glyphs=\{glyphs} text_ms=\{@macos.last_text_ms()} gpu_ms=\{@macos.last_full_gpu_ms()}",
  )
  println("pixel_card=\{px_card} pixel_btn_before=\{px_btn_before}")

  // 3. Dirty-rect incremental redraw (only toggle button region)
  app_state.active = true
  let quads1 = @macos.encode_quads(view_quads(app_state))
  let dirty_ok = @macos.render_offscreen_dirty_quads(quads1, 180, 480, 440, 200)
  let px_card_after = @macos.read_offscreen_pixel_rgba(300, 200)
  let px_btn_after = @macos.read_offscreen_pixel_rgba(400, 576)
  println(
    "dirty_render: ok=\{dirty_ok} gpu_ms=\{@macos.last_dirty_gpu_ms()} card_unchanged=\{px_card == px_card_after} btn_changed=\{px_btn_before != px_btn_after}",
  )

  // 4. Save PNG for visual inspection
  let png_path : Bytes = b"/Users/duange/.gemini/dcode-agy/brain/4797bb41-8cd0-4235-ad6b-29434458f2ef/scratch/phase0_probe.png"
  let saved = @macos.save_offscreen_png(png_path)
  println("png_saved=\{saved}")

  // 5. Micro-benchmark: 120 frames full vs 120 frames dirty-rect
  let mut full_sum = 0.0
  for i = 0; i < 120; i = i + 1 {
    let _ = @macos.render_offscreen_full(
      1600,
      1000,
      quads1,
      text,
      220.0,
      340.0,
      52.0,
      @macos.pack_rgba(241, 245, 249, 255),
    )
    full_sum = full_sum + @macos.last_full_gpu_ms()
  }
  let mut dirty_sum = 0.0
  for i = 0; i < 120; i = i + 1 {
    let _ = @macos.render_offscreen_dirty_quads(quads1, 180, 480, 440, 200)
    dirty_sum = dirty_sum + @macos.last_dirty_gpu_ms()
  }
  println(
    "bench_120f: avg_full_gpu_ms=\{full_sum / 120.0} avg_dirty_gpu_ms=\{dirty_sum / 120.0}",
  )

  // 6. Live AppKit Window + CAMetalLayer + RunLoop FuncRef re-entrancy probe (auto-closes after 3 ticks)
  let win_ok = @macos.run_window_probe(800, 500, 200)
  println(
    "appkit_window_probe: ok=\{win_ok} runloop_cb_ticks=\{app_state.ticks}",
  )
}
