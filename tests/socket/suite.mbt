///|
fn check(b : Bool, msg : String) -> Unit {
  if !b {
    abort(msg)
  }
}

///|
pub fn scenario(
  port : @http.SocketPort,
  base : String,
  mode : Int32,
  web~ : Bool,
  mac~ : Bool = false,
) -> (Int32) -> Bool {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let life = driver.root_scope().child()
  let url = base +
    "/socket/" +
    mode.to_string() +
    (if mode == 23 { "?left=a%2Fb&right=ok" } else { "" })
  let mut opened = false
  let mut ended = false
  let mut received = 0
  let mut live : @http.Socket? = None
  let headers = [("X-Probe", "local")]
  if web {
    check(
      @http.connect(port, work, life, url, _ => (), headers~)
      is Err(Unsupported),
      "web header",
    )
  }
  let s = @http.connect(
    port,
    work,
    life,
    url,
    e => {
      guard !ended else { abort("event after end") }
      let s = live.unwrap()
      match e {
        Open(proto) => {
          check(
            !opened && proto == (if mode == 16 { None } else { Some("chat") }),
            "negotiation",
          )
          opened = true
          check(s.send(Binary(Bytes::make(65, 0))) is Err(Limit), "limit")
          if mode != 18 {
            check(s.send(Binary(Bytes::make(33, 0))) is Err(Busy), "pending")
          }
          check(s.close(code=999) is Err(Invalid), "close validation")
          match mode {
            18 | 19 => {
              if mode == 18 {
                for i in 0..<100 {
                  s.send(Text(i.to_string())).unwrap()
                }
              }
              s.close(code=3001, reason="bye").unwrap()
            }
            0 => s.cancel()
            1 => life.dispose()
            2 => s.close(code=3001, reason="bye").unwrap()
            3 => s.send(Text("hi👋")).unwrap()
            _ => ()
          }
        }
        Received(m) => {
          check(opened, "data before open")
          received += 1
          if mode == 25 || mode == 26 {
            check(
              if received == 2 {
                m is Text("ok")
              } else if mode == 25 {
                m is Text("abcd")
              } else {
                m is Binary(b"abcd")
              },
              "empty final continuation",
            )
          }
          if mode == 22 || mode == 24 {
            check(
              if mode == 22 {
                m is Binary(b"cut")
              } else {
                m is Binary(b"")
              },
              "EOF payload",
            )
          }
          if mode == 17 {
            check(m is Text("awake"), "idle message")
          }
          if mode == 16 {
            check(
              (received == 1 && m is Text("")) ||
              (received == 2 && m is Binary(b"")),
              "empty",
            )
          }
          if mode == 3 || mode == 7 {
            check(
              (m is Binary(b"\x00\xff") && received == 2) ||
              (m is Text("hi👋") && received == 1),
              "order",
            )
          }
          if received == 1 {
            match mode {
              4 => s.cancel()
              5 => life.dispose()
              6 => s.close(code=3001, reason="bye").unwrap()
              3 | 7 => s.send(Binary(b"\x00\xff")).unwrap()
              _ => ()
            }
          }
        }
        End(r) => {
          ended = true
          s.cancel()
          check(
            s.pending_bytes() == 0 && s.send(Text("")) is Err(Closed),
            "still live",
          )
          let ok = match mode {
            0 | 1 => opened && received == 0 && r is Err(Closed)
            4 | 5 => received == 1 && r is Err(Closed)
            17 => received == 1 && r is Ok((3002, "peer"))
            19 => opened && r is Err(Timeout(Total))
            20 | 21 => !opened && r is Err(Network)
            22 | 24 => opened && received <= 1 && r is Err(Network)
            25 | 26 => received == 2 && r is Ok((3002, "peer"))
            27 => opened && received == 0 && r is Err(Network)
            23 => opened && r is Ok((3002, "peer"))
            2 | 6 | 18 => r is Ok((3001, "bye"))
            3 | 7 => received == 2 && r is Ok((3002, "peer"))
            8 => received == 0 && r is Err(Limit)
            9 => !opened && r is Err(Timeout(Total))
            10 => r is Ok((3002, "peer"))
            11 =>
              received == 0 &&
              (if web {
                r is Err(Network) || r is Err(Protocol)
              } else {
                r is Err(Protocol)
              })
            12 => received == 1 && r is Err(Busy)
            13 =>
              !opened &&
              (if web || mac { r is Err(Network) } else { r is Err(Redirect) })
            14 => !opened && r is Err(Tls)
            16 => received == 2 && r is Ok((3002, "peer"))
            _ => r is Err(Network)
          }
          if !ok {
            abort("bad end \{mode} " + @debug.to_string(r))
          }
        }
      }
    },
    headers=if web || mode == 16 { [] } else { headers },
    protocols=if mode == 16 { [] } else { ["unused", "chat"] },
    max_message=64,
    max_pending=if mode == 18 { 1024 } else { 32 },
    timeout_ms=if mode == 9 { 100 } else if mode == 17 { 1000 } else { 4000 },
  ).unwrap()
  live = Some(s)
  let mut ticks = 0
  ms => {
    driver.set_frame_time(ms.to_uint64())
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    if ended {
      ticks += 1
    }
    ticks >= 4
  }
}
