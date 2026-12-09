///|
enum DemoMsg {
  Toggle
}

///|
fn demo_view(active : Bool) -> @element.Element[DemoMsg] {
  let fill = if active {
    @nb.Color::rgb(34, 197, 94)
  } else {
    @nb.Color::rgb(59, 130, 246)
  }
  @element.div()
  .key_str("demo-root")
  .w_pt(640.0)
  .h_pt(360.0)
  .padding(32.0)
  .gap(20.0)
  .bg(@nb.Color::rgb(18, 22, 32))
  .child(
    @element.div()
    .key_str("demo-card")
    .w_pt(576.0)
    .h_pt(296.0)
    .padding(28.0)
    .gap(18.0)
    .radius(18.0)
    .bg(@nb.Color::rgba(30, 36, 52, 220))
    .border(1.5, @nb.Color::rgba(148, 163, 184, 90))
    .shadow(
      @nb.Color::rgba(0, 0, 0, 180),
      16.0,
      offset_x_pt=0.0,
      offset_y_pt=10.0,
    )
    .child(
      @element.text(
        "NativeBit M1.1 原生自绘 🚀 Metal + CoreText",
        size_pt=24.0,
        color=@nb.Color::rgb(241, 245, 249),
      ),
    )
    .child(
      @element.text(
        "64B Single-Quad Cutout Shadow · Linear Premul sRGB · Dual Atlas (R8 + BGRA8)",
        size_pt=14.0,
        color=@nb.Color::rgb(148, 163, 184),
      ),
    )
    .child(
      @element.div()
      .key_str("demo-btn")
      .w_pt(190.0)
      .h_pt(44.0)
      .radius(10.0)
      .align_items(Center)
      .justify_content(Center)
      .bg(fill)
      .shadow(
        @nb.Color::rgba(0, 0, 0, 140),
        8.0,
        offset_x_pt=0.0,
        offset_y_pt=4.0,
      )
      .on_click(Toggle)
      .child(
        @element.text(
          if active {
            "Active ✓"
          } else {
            "Click to Toggle"
          },
          size_pt=15.0,
          color=@nb.Color::rgb(255, 255, 255),
        ),
      ),
    ),
  )
}

///|
fn main {
  try {
    let app = @macos_host.AppContext::new()
    let shaper = @macos_host.MacosTextShaper::new(app)
    let target = @macos_host.OffscreenTarget::new(app, 1280, 720)
    let rt = @element.Runtime::new(
      {
        update: fn(active, msg) {
          match msg {
            Toggle => !active
          }
        },
        view: demo_view,
        on_host: fn(_sig) { None },
      },
      false,
      640.0,
      360.0,
      2.0,
      clear_color=@nb.Color::rgb(18, 22, 32),
    )
    let res = rt.frame([], 1000UL, shaper, fn(pkt) { target.submit_packet(pkt) })
    target.save_png(b"/tmp/nativebit_m1_1_demo.png")
    println(
      "NativeBit M1.1 demo: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} uma=\{app.gpu_is_uma()} submit=\{@debug.to_string(res)} png=/tmp/nativebit_m1_1_demo.png",
    )
    target.destroy()
    app.destroy()
  } catch {
    err => {
      println("demo failed: \{@debug.to_string(err)}")
      abort("demo execution failed")
    }
  }
}
