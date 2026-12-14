///|
fn main {
  let smoke = @env.args().contains("--smoke")
  @host.run_windows(
    @pair.app(),
    manager => @pair.start(manager, smoke~),
    on_turn=@pair.route,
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
