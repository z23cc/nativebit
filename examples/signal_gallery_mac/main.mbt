///|
fn main {
  let run = () => {
    let g = @gallery.Gallery::load(platform="macos", width=960, height=720)
    @mac.run_signal(
      g.host(),
      title="NativeBit Signal Gallery",
      width=960,
      height=720,
    )
  }
  run() catch {
    e => {
      println("signal_gallery_mac: \{e}")
      @env.exit(1)
    }
  }
}
