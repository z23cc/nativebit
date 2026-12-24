///|
extern "C" fn bypass_table() -> Int32 = "loopback_bypass"

///|
fn proxy_check(
  addr : String,
  peer : String,
  socks : String,
  windows : Bool,
  linux : Bool,
) -> Unit {
  let failures : Array[String] = []
  fn require(ok : Bool, why : String) {
    if !ok {
      println("PROXY_FAIL " + why)
      failures.push(why)
    }
  }
  require(bypass_table() == 1, "bypass table")
  let bus = @desktop.Desktop::new(f => f())
  let (drain, stop) = bus.attach(1L)
  defer stop()
  let host = "127.0.0.1"
  let target = if linux { host } else { "origin.nativebit.invalid" }
  let url = "http://" + target + ":" + addr
  let number = (s : String) => {
    s.iter().fold(init=0, (p, c) => p * 10 + c.to_int() - 48)
  }
  let proxy = @desktop_http.Proxy::http(
    host,
    number(peer),
    username="alice",
    password="v:1",
    bypass=["localhost"],
  )
  let direct = @desktop_http.Proxy::direct()
  let socks5 = @desktop_http.Proxy::socks5(
    host,
    number(socks),
    username="alice",
    password="v:1",
  )
  let routed = @desktop_http.port(bus, proxy~)
  defer routed.close()
  let plain = @desktop_http.port(bus, proxy=direct)
  defer plain.close()
  let tunnel = @desktop_http.port(bus, proxy=socks5)
  defer tunnel.close()
  let wrong = @desktop_http.port(
    bus,
    proxy=@desktop_http.Proxy::http(
      host,
      number(peer),
      username="alice",
      password="wrong",
    ),
  )
  defer wrong.close()
  fn check(port : @http.Port, id : Int32, path : String, expected : Bytes) {
    let base = if path.has_prefix("http") { path } else { url + path }
    println("route " + path + " " + id.to_string())
    let request = if path.has_prefix("/auth-") {
      let src = @http.Source::new(
        (_, _, _) => Ok(Some(b"body")),
        length=4,
        replayable=path == "/auth-again",
      )
      @http.Call::new(
        @http.Method::post(),
        base,
        upload=Stream(src),
        idle_ms=2400,
      )
    } else {
      @http.Call::new(@http.Method::get(), base, idle_ms=2400)
    }
    let result = port.start(id, request)
    if expected == b"unsupported" {
      require(result is Err(Unsupported), "unsupported SOCKS5")
      if result is Ok(_) {
        port.cancel(id)
      }
      return
    }
    if result is Err(e) {
      require(false, base + " start " + @debug.to_string(e))
      return
    }
    let mut received = b""
    for _ in 0..<500 {
      sleep(10000)
      if woke() == 0 {
        continue
      }
      drain()
      while port.poll() is Some((_, item)) {
        match item {
          Data(_, Head(status, _)) => {
            let code = if path == "/origin-auth" { 401 } else { 200 }
            require(status == code, base + " status " + status.to_string())
            port.ack(id)
          }
          Data(_, Chunk(b)) => {
            received = b
            port.ack(id)
          }
          End(r) => {
            if expected == b"once" {
              require(r is Err(Redirect), "one-shot proxy challenge")
              return
            }
            if expected == b"auth" {
              require(
                r is Err(ProxyAuthentication),
                "wrong password " + @debug.to_string(r),
              )
              return
            }
            if expected == b"loopback" {
              require(r is Err(Unsupported), base + " explicit loopback")
              return
            }
            require(
              r is Ok(_) && received == expected,
              @debug.to_string((base, id, r, received)),
            )
            return
          }
          _ => ()
        }
      }
    }
    port.cancel(id)
    require(false, base + " proxy timeout")
  }
  check(plain, 1, "http://" + host + ":" + addr + "/route", b"local")
  check(routed, 1, "/route", b"proxy")
  check(routed, 2, "/route-switch", b"local")
  check(routed, 3, "/route", b"proxy")
  check(tunnel, 1, "/route", if windows { b"unsupported" } else { b"socks" })
  if !linux {
    check(routed, 4, "http://" + host + ":" + addr + "/route", b"loopback")
    check(routed, 5, "/redirect-local", b"loopback")
  }
  check(routed, 6, "/origin-auth", b"denied")
  check(routed, 7, "http://localhost:" + addr + "/route", b"local")
  check(wrong, 1, "/route", b"auth")
  if linux {
    for (path, expected) in [("/auth-again", b"proxy"), ("/auth-once", b"once")] {
      let first = @desktop_http.port(bus, proxy~)
      defer first.close()
      check(first, 1, path, expected)
    }
  }
  let ws = @desktop_http.sockets(bus, proxy~)
  if windows {
    let scene = @signal.SceneDriver::new(@signal.Graph::new())
    scene.mount_root(1UL).unwrap() |> ignore
    let life = scene.root_scope().child()
    defer life.dispose()
    let work = @signal_work.FrameWork::install(scene).unwrap()
    let mut blocked = false
    let socket = @http.connect(
      ws,
      work,
      life,
      "ws://127.0.0.1:" + addr + "/socket/0",
      event => blocked = event is End(Err(Unsupported)),
    )
    if socket is Ok(_) {
      for i in 1..<200 {
        sleep(10000)
        drain()
        scene.set_frame_time(i.to_uint64())
        scene.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
        if blocked {
          break
        }
      }
    }
    require(blocked, "WebSocket loopback")
  }
  if linux {
    require(
      ws("ws://127.0.0.1:" + addr + "/socket/0\n", 1024, 1024, 1000)
      is Err(Unsupported),
      "socket",
    )
  } else {
    let frame = @socket.scenario(
      ws,
      "ws://" + target + ":" + addr,
      0,
      web=false,
      mac=!windows,
    )
    for i in 1..<700 {
      sleep(10000)
      drain()
      if frame(i * 10) {
        break
      }
    } nobreak {
      require(false, "proxy socket")
    }
  }
  if !failures.is_empty() {
    abort(failures.join(", "))
  }
}
