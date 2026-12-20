///|
fn main {
  let smoke = @env.args().contains("--smoke")
  let peers = @pair.Peers::new(platform="windows")
  @host.run_signal_windows(
    m => peers.start(m, smoke~),
    on_turn=m => peers.route(m),
    warp=smoke,
  ) catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
  if smoke {
    println("NATIVEBIT_PEERS_PASS")
  }
}
