///|
fn main {
  if !@http_desktop.run_tcp() {
    @http_desktop.run(windows=false)
  }
}
