///|
fn generated(addr : String, windows : Bool) -> Unit {
  let bus = @desktop.Desktop::new(f => f())
  let (drain, stop) = bus.attach(1L)
  defer stop()
  let port = @desktop_http.port(bus)
  defer port.close()
  let base = "http://127.0.0.1:" + addr + "/generate/"
  for
    i, mode in [
      "known", "unknown", "once", "again", "source", "short", "limit", "cancel",
      "timeout", "early", "drain",
    ] {
    println("generated " + mode)
    let ticket = i + 1
    let mut calls = 0
    let mut waiting = None
    let mut stale = () => ()
    let mut offset = 0
    let mut starts = 0
    let src = @http.Source::new(
      (at, room, wake) => {
        calls += 1
        if mode is ("known" | "unknown" | "cancel" | "timeout") && calls <= 2 {
          waiting = Some(wake)
          return Ok(None)
        }
        if mode == "source" {
          return Err(Tls)
        }
        if mode == "short" {
          return Ok(Some(b""))
        }
        if mode == "limit" {
          return Ok(Some(b"way too much"))
        }
        if mode is ("early" | "drain") {
          require(at == offset, "unexpected upload restart")
          if mode == "drain" && at == 262144 {
            return Ok(Some(b""))
          }
          offset += room
          return Ok(Some(Bytes::make(room, b'A')))
        }
        if at == 0 {
          starts += 1
          offset = 0
        }
        require(at == offset && room <= 65536, "offset/room")
        if at == 6 {
          return Ok(Some(b""))
        }
        offset += 3
        Ok(Some(if at == 0 { b"a\x00b" } else { b"\xffc!" }))
      },
      length?=if mode is ("unknown" | "early" | "drain") {
        None
      } else {
        Some(6)
      },
      replayable=mode == "again",
    )
    port
    .start(
      ticket,
      @http.Call::new(
        @http.Method::post(),
        base + mode,
        upload=Stream(src),
        idle_ms=250,
        total_ms=if mode == "timeout" { 600 } else { 7000 },
      ),
    )
    .unwrap()
    let mut status = 0
    let mut bytes = b""
    let mut uploaded = 0L
    let mut done = false
    for _ in 0..<1000 {
      sleep(10000)
      if woke() != 0 {
        drain()
        while port.poll() is Some((_, u)) {
          match u {
            Data(_, Head(n, _)) => {
              status = n
              port.ack(ticket)
            }
            Data(_, Chunk(b)) => {
              bytes = b
              port.ack(ticket)
            }
            Data(_, _) => abort("unexpected redirect")
            Progress(p) => {
              uploaded = p.uploaded.unwrap_or(0L)
              if mode == "unknown" {
                require(p.upload_total is None, "unknown total")
              }
            }
            End(result) => {
              require(!done, "duplicate end")
              if mode is ("early" | "drain") {
                println(mode + " end " + @debug.to_string(result))
              }
              let expected : Result[Unit, @http.Failure] = match mode {
                "early" if windows && result is Err(Network) => Err(Network)
                "once" => Err(Redirect)
                "short" => Err(Invalid)
                "source" => Err(Tls)
                "limit" => Err(Limit)
                "timeout" => Err(Timeout(Total))
                _ => Ok(())
              }
              require(result == expected, mode + " " + @debug.to_string(result))
              if expected is Ok(_) {
                if mode is ("early" | "drain") {
                  require(status == 413 && bytes == b"early", "response")
                } else {
                  let attempts = if mode == "again" { 2 } else { 1 }
                  require(
                    starts == attempts &&
                    uploaded == attempts.to_int64() * 6L &&
                    status == 200 &&
                    bytes == b"yes",
                    "generated payload/progress " +
                    @debug.to_string((starts, uploaded, status, bytes)),
                  )
                }
              }
              done = true
            }
          }
        }
      }
      if done {
        break
      }
      if waiting is Some(wake) && mode != "timeout" {
        waiting = None
        if mode == "cancel" {
          port.cancel(ticket)
          wake()
          require(calls == 1, "asked again after cancel")
          break
        }
        sleep(400000)
        stale()
        wake()
        wake()
        stale = wake
      }
    } nobreak {
      abort(
        "no generated end " + mode + " " + @debug.to_string((calls, offset)),
      )
    }
    stale()
  }
  println("HTTP_SOURCE_PASS")
}
