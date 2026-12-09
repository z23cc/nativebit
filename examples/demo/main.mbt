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
  .w_pt(800.0)
  .h_pt(500.0)
  .bg(@nb.Color::rgb(20, 24, 34))
  .child(
    @element.div()
    .key_str("demo-btn")
    .w_pt(180.0)
    .h_pt(44.0)
    .radius(8.0)
    .bg(fill)
    .on_click(Toggle)
    .child(@element.text("NativeBit M1.1")),
  )
}

///|
fn main {
  try {
    let app = @macos_host.AppContext::new()
    let arena = @engine.FrameArena::new()
    let scene = @engine.Scene::new()
    let actions = @element.lower(demo_view(false), arena)
    scene.reconcile(arena)
    println(
      "NativeBit M1.1 demo: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} uma=\{app.gpu_is_uma()} nodes=\{arena.node_count()} actions=\{actions.length()}",
    )
    app.destroy()
  } catch {
    err => {
      println("demo failed: \{@debug.to_string(err)}")
      abort("demo host initialization failed")
    }
  }
}
