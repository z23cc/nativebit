///|
extern "C" fn boundary() -> Int32 = "loopback_boundary"

///|
extern "C" fn peak() -> Int64 = "loopback_peak"

///|
extern "C" fn redirect_rules() -> Int32 = "loopback_redirect_rules"

///|
extern "C" fn woke() -> Int32 = "loopback_woke"

///|
extern "C" fn sleep(us : Int32) = "loopback_sleep"

///|
fn require(ok : Bool, message : String) -> Unit {
  if !ok {
    abort(message)
  }
}

///|
fn check_sse(bus : @desktop.Desktop, drain : () -> Unit, url : String) -> Unit {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let scope = driver.root_scope()
  let port = @desktop_http.port(bus)
  defer port.close()
  let mut received = false
  let mut ended = false
  let stop = @http.subscribe(
    port.bind(work, scope).unwrap(),
    driver,
    scope,
    url,
    e => {
      require(!received && e.id == "值" && e.data == "👋", "bad SSE event")
      received = true
    },
    r => {
      require(received && r is Ok(_), "bad SSE resume")
      ended = true
    },
  )
  defer stop()
  for i in 1..<500 {
    sleep(10000)
    drain()
    driver.set_frame_time((i * 10).to_uint64())
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    if ended {
      return
    }
  }
  abort("SSE timed out")
}

///|
priv struct Suite {
  bus : @desktop.Desktop
  port : @http.Port
  drain : () -> Unit
  base : String
  tls : String
  binary : Bytes
  windowed : Bool
  mut id : Int32
}

///|
fn Suite::run(
  self : Suite,
  path : String,
  expected : Result[Unit, @http.Failure],
  size : Int32,
  idle~ : Int32 = 4000,
  total~ : Int32 = 8000,
  limit~ : Int32 = 16777216,
  head~ : Int32 = 32768,
  hold~ : Int32 = 0,
  hops~ : Int32 = 5,
  upload~ : Int32 = 8388608,
  source? : @http.Upload,
  sent? : Int64,
) -> Unit {
  let { bus, port, drain, base, tls, binary, .. } = self
  println("loopback " + path)
  let echo = path == "/echo"
  let post = path is ("/post303" | "/post307" | "/cross307")
  let request = @http.Call::new(
    if echo || post || source is Some(_) {
      @http.Method::post()
    } else {
      @http.Method::get()
    },
    if path == "/tls" {
      "https://127.0.0.1:" + tls + path
    } else {
      base + path
    },
    body=if echo { binary } else if post { b"abc" } else { b"" },
    headers=if path.has_prefix("/identity") {
      [("Accept-Encoding", "identity")]
    } else if post || path == "/cross" {
      [
        ("Authorization", "Bearer test"),
        ("X-Token", "test"),
        ("Last-Event-ID", "cursor"),
        ("Content-Type", "text/plain"),
        ("Accept", "image/png"),
      ]
    } else {
      []
    },
    max_upload=upload,
    upload?=source,
    idle_ms=idle,
    total_ms=total,
    max_download=limit,
    max_headers=head,
    redirects=hops,
  )
  self.id += 1
  let id = self.id
  let start = @bench.monotonic_clock_start()
  port
  .start(
    id,
    if path is ("/manual" | "/up/manual") {
      request.manual()
    } else {
      request
    },
  )
  .unwrap()
  let mut frames = 0
  let mut bytes = 0
  let mut uploaded = 0L
  let mut goal = None
  let mut downloaded = 0L
  let mut chunks = 0
  let mut headed = false
  let tickets = []
  if path == "/big" && size > 0 && hold == 0 {
    // One live transfer and 63 unrelated operations leave zero free seats.
    for _ in 0..<63 {
      bus.pump.submit(i => tickets.push(i), n => Ok(n), _ => ()) |> ignore
    }
    require(tickets.length() == 63, "leaked service seat")
  }
  while @bench.monotonic_clock_end(start) <
        (if source is Some(_) { 120000000.0 } else { 10000000.0 }) {
    frames += 1
    let wait = frames * 16000 - @bench.monotonic_clock_end(start).to_int()
    if wait > 0 {
      sleep(wait)
    }
    if woke() == 0 {
      continue
    }
    drain()
    while port.poll() is Some((ticket, u)) {
      require(ticket == id, "stale update")
      match u {
        Data(1UL, Head(status, headers)) => {
          if path is ("/manual" | "/up/manual") {
            require(
              !headed &&
              status == 307 &&
              @http.Head(status, headers).location() == Some("../notes?id=7"),
              "manual target",
            )
          } else if path == "/unchanged" {
            require(
              !headed &&
              status == 304 &&
              headers
              .iter()
              .any(h => h.0.to_lower() == "content-length" && h.1 == "5"),
              "304 headers",
            )
          } else {
            require(status == 200 && !headed, "bad head")
          }
          require(
            !headers.iter().any(h => h.0.to_lower() == "set-cookie"),
            "cookie",
          )
          headed = true
          if hold > 0 {
            sleep(hold * 1000)
          }
          port.ack(id)
        }
        Data(_, Chunk(chunk)) => {
          require(headed && chunk.length() <= 262144, "chunk")
          if echo {
            for i, b in chunk {
              require(b == binary[bytes + i], "echo mismatch")
            }
          }
          if path == "/overflow" {
            require(
              chunk[0] == (bytes / 1048576).to_byte() &&
              chunk[chunk.length() - 1] ==
              ((bytes + chunk.length() - 1) / 1048576).to_byte(),
              "wrong prefix",
            )
          }
          chunks += 1
          bytes += chunk.length()
          if path == "/endless" || path == "/paced" {
            port.cancel(id)
            return
          }
          if path == "/cut" {
            sleep(100000)
          }
          port.ack(id)
        }
        Data(_, OpaqueRedirect) => abort("desktop must expose the target")
        Data(_, Head(_, _)) => abort("duplicate head")
        Progress(progress) => {
          if self.windowed && path == "/overflow" && downloaded == 0L {
            require(progress.downloaded == 1048576L, "read-ahead window")
          }
          require(progress.downloaded >= downloaded, "progress regressed")
          downloaded = progress.downloaded
          uploaded = progress.uploaded.unwrap_or(0L)
          goal = progress.upload_total
        }
        End(result) => {
          if sent is Some(n) {
            require(
              goal == Some(n) && uploaded == n,
              "missing total or progress \{uploaded}, want \{n}",
            )
          }
          let us = @bench.monotonic_clock_end(start)
          if !tickets.is_empty() {
            let speed = bytes.to_double() / us
            println(
              "HTTP_SPEED bytes=\{bytes} frames=\{frames} chunks=\{chunks} us=\{us} MBps=\{speed}",
            )
            // One 256 KiB block a frame gives 16 MB/s. Hosted machines vary from 47 to 91.
            require(speed >= 20.0, "throughput")
            for t in tickets {
              bus.pump.finish(t, 0)
            }
          }
          require(
            bytes == size,
            "wrong byte count \{bytes} headed=\{headed} " +
            @debug.to_string(result),
          )
          if echo {
            require(
              uploaded == size.to_int64() && downloaded == uploaded,
              "progress",
            )
          }
          if path == "/identity" {
            require(!headed, "encoded response reached client")
          }
          if path == "/bad" {
            require(
              !headed && result is Err(Protocol | Network),
              "malformed head",
            )
          } else if result != expected {
            abort("wrong terminal " + @debug.to_string(result))
          }
          require(port.poll() is None, "duplicate end")
          drain()
          return
        }
      }
    }
  }
  abort("loopback timeout")
}

///|
pub fn run(windows~ : Bool, linux~ : Bool = false) -> Unit {
  if @env.args() is [_, "--proxy", addr, peer, socks] {
    return proxy_check(addr, peer, socks, windows, linux)
  }
  if @env.args() is [_, "--source", addr] {
    return generated(addr, windows)
  }
  if @env.args() is [_, "--tcp", addr] {
    tcp_checks(addr.iter().fold(init=0, (p, c) => p * 10 + c.to_int() - 48))
    return
  }
  if @env.args() is [_, "--socket", addr, tls] {
    let bus = @desktop.Desktop::new(f => f())
    let (drain, stop) = bus.attach(1L)
    defer stop()
    for mode in 0..<(if windows { 20 } else { 28 }) {
      if mode == 12 {
        continue
      }
      println("socket \{mode}")
      let base = if mode == 14 {
        "wss://127.0.0.1:" + tls
      } else {
        "ws://127.0.0.1:" + addr
      }
      let frame = @socket.scenario(
        @desktop_http.sockets(bus),
        base,
        mode,
        web=false,
        mac=!windows && !linux,
      )
      for i in 1..<800 {
        sleep(10000)
        drain()
        if frame(i * 10) {
          break
        }
      } nobreak {
        abort("socket timeout")
      }
    }
    println("SOCKET_DESKTOP_PASS")
    return
  }
  run_http(windowed=windows || linux)
}

///|
fn run_http(windowed~ : Bool) -> Unit {
  require(redirect_rules() == 1, "redirect policy")
  if @env.args() is [_, "--upload", addr] {
    require(boundary() == 1, "boundary spanning blocks")
    let file = "附件"
    let bus = @desktop.Desktop::new(f => f())
    let (drain, stop) = bus.attach(1L)
    defer stop()
    let port = @desktop_http.port(bus)
    defer port.close()
    let suite = {
      windowed,
      bus,
      port,
      drain,
      base: "http://127.0.0.1:" + addr,
      tls: "",
      binary: b"",
      id: 0,
    }
    suite.run("/up/manual", Ok(()), 9, source=File(file), sent=5L)
    suite.run("/up/empty", Ok(()), 0, source=Range(file, 5L, 0))
    suite.run("/up/file", Ok(()), 0, source=File(file), sent=5L)
    suite.run("/up/range", Ok(()), 0, source=Range(file, 1L, 3), sent=3L)
    suite.run(
      "/up/form",
      Ok(()),
      0,
      source=Form([Field("x\n\"", "a\rb"), File("pic", "a\"\n", file)]),
    )
    suite.run("/up/get", Ok(()), 0, source=File(file))
    suite.run("/up/replay", Ok(()), 0, source=File(file), sent=10L)
    suite.run("/up/replay", Err(Limit), 0, source=File(file), upload=8)
    suite.run("/up/never", Err(Limit), 0, source=File(file), upload=4)
    suite.run("/up/never", Err(Invalid), 0, source=Range(file, 3L, 3))
    suite.run("/up/never", Err(Invalid), 0, source=File(file + ".missing"))
    suite.run(
      "/up/grow",
      Err(Invalid),
      0,
      source=File(file + ".grow"),
      upload=16777216,
    )
    let before = peak()
    suite.run(
      "/up/large",
      Ok(()),
      0,
      source=File(file + ".big"),
      upload=1073741824,
      sent=1073741824L,
      idle=20000,
      total=110000,
    )
    let after = peak()
    println(
      "UPLOAD_PASS sent=1073741824 peak_before=\{before} peak_after=\{after}",
    )
    require(
      before > 0L && after >= before && after - before < 67108864L,
      "unbounded memory",
    )
    return
  }
  if @env.args() is [_, "--cache", phase] {
    return check_disk(phase)
  }
  guard @env.args() is [_, addr, tls] &&
    [addr, tls]
    .iter()
    .all(p => !p.is_empty() && p.iter().all(c => c >= '0' && c <= '9')) else {
    abort("expected two loopback ports")
  }
  let base = "http://127.0.0.1:" + addr
  let bus = @desktop.Desktop::new(f => f())
  let (drain, detach) = bus.attach(1L)
  defer detach()
  let port = @desktop_http.port(bus)
  let binary = Bytes::makei(256 * 1024, i => i.to_byte())
  let big = 8 * 1024 * 1024
  let suite = { windowed, bus, port, drain, base, tls, binary, id: 0, }
  suite.run("/unchanged", Ok(()), 0)
  suite.run("/echo", Ok(()), binary.length())
  suite.run("/big", Ok(()), big)
  suite.run("/big", Ok(()), big, idle=150, hold=500)
  suite.run(
    "/overflow",
    if windowed {
      Ok(())
    } else {
      Err(Limit)
    },
    (if windowed { 70 } else { 64 }) * 1048576,
    limit=256 * 1048576,
    hold=700,
  )
  suite.run("/paced", Ok(()), 0, idle=200, hold=800)
  suite.run("/slow", Err(Timeout(Idle)), 0, idle=100)
  suite.run("/stall", Err(Timeout(Idle)), 65536, idle=100, hold=400)
  suite.run("/stall", Err(Timeout(Total)), 65536, total=150, hold=400)
  suite.run("/cut", Err(Network), 307200, hold=100)
  suite.run("/big", Err(Limit), 0, limit=50)
  suite.run("/limit", Err(Limit), 7, limit=7)
  suite.run("/headers", Err(Limit), 0, head=100)
  suite.run("/identity-ok", Ok(()), 8388608)
  suite.run("/identity", Err(Protocol), 0)
  suite.run("/field", Err(Protocol), 0)
  suite.run("/bad", Err(Protocol), 0)
  suite.run("/manual", Ok(()), 9)
  suite.run("/jump", Err(Redirect), 0, hops=0)
  suite.run("/chain/1", Ok(()), 33, hops=2)
  suite.run("/chain/1", Err(Redirect), 0, hops=1)
  suite.run("/loop", Err(Redirect), 0)
  suite.run("/cross", Ok(()), 2)
  suite.run("/cross307", Err(Redirect), 0)
  suite.run("/post303", Ok(()), 2)
  suite.run("/post307", Ok(()), 3)
  suite.run("/post307", Err(Limit), 0, upload=5)
  suite.run("/cost", Err(Limit), 0, limit=40)
  suite.run("/chain/2", Err(Limit), 0, head=240)
  suite.run("/slow-hop", Err(Timeout(Total)), 0, total=320)
  suite.run("/tls", Err(Tls), 0)
  suite.run("/endless", Ok(()), 0)
  check_sse(bus, drain, base + "/events")
  for i in 1..<7 {
    port
    .start(suite.id + i, @http.Call::new(@http.Method::get(), base + "/slow"))
    .unwrap()
  }
  sleep(50000)
  let start = @bench.monotonic_clock_start()
  port.close()
  detach()
  require(@bench.monotonic_clock_end(start) < 100000.0, "blocking close")
  sleep(600000)
  drain()
  require(port.poll() is None, "callback after close")
  println("HTTP_DESKTOP_PASS")
}
