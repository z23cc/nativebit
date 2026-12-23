///|
fn main {
  let run = () => {
    let app = @app.ImageDemo::load(platform="macos")
    @mac.run_signal(
      app.host(),
      title="NativeBit Images",
      width=@app.width_pt,
      height=@app.height_pt,
    )
  }
  run() catch {
    e => {
      println("image_demo_mac: \{e}")
      @env.exit(1)
    }
  }
}
