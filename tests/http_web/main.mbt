///|
let port : @http.Port = @web_http.port(capacity=2)

///|
#export_name("begin")
pub fn begin(
  id : Int32,
  url : String,
  post : Bool,
  limit : Int32,
  idle : Int32,
  total : Int32,
  hops : Int32,
  cache : Bool,
) -> Bool {
  let q = @http.Call::new(
    if post {
      @http.Method::post()
    } else {
      @http.Method::get()
    },
    url,
    body=if post { b"\x00\xD8\xFF\x00\x7F" } else { b"" },
    headers=[("X-Test", "bytes:yes")],
    max_download=limit,
    idle_ms=idle,
    total_ms=total,
    redirects=if hops == -1 { 0 } else { hops },
    browser_cache=cache,
  )
  port.start(id, if hops == -1 { q.manual() } else { q }) is Ok(_)
}

///|
#export_name("poll")
pub fn poll() -> String {
  match port.poll() {
    None => ""
    Some((id, u)) => {
      let message = match u {
        Data(_, OpaqueRedirect) => "opaque"
        Data(_, Head(status, headers)) => {
          let echoed = headers.contains(("x-echo", "bytes:yes"))
          "\{status}/\{echoed}"
        }
        Data(_, Chunk(bytes)) =>
          if bytes == b"\x00\xD8\xFF\x00\x7F" {
            "binary"
          } else {
            "chunk/\{bytes.length()}"
          }
        Progress(p) => "progress/\{p.downloaded}"
        End(Ok(_)) => "end"
        End(Err(Timeout(Idle))) => "idle"
        End(Err(Timeout(Total))) => "total"
        End(Err(Limit)) => "limit"
        End(Err(Redirect)) => "redirect"
        End(Err(Network)) => "network"
        End(Err(_)) => "error"
      }
      "\{id}:\{message}"
    }
  }
}

///|
#export_name("ack")
pub fn ack(id : Int32) -> Unit {
  port.ack(id)
}

///|
#export_name("cancel")
pub fn cancel(id : Int32) -> Unit {
  port.cancel(id)
}

///|
#export_name("close")
pub fn close() -> Unit {
  port.close()
}

///|
let scene : @signal.SceneDriver = @signal.SceneDriver::new(@signal.Graph::new())

///|
let messages : StringBuilder = StringBuilder()

///|
#export_name("subscribe")
pub fn subscribe(url : String) -> Unit {
  scene.mount_root(1UL).unwrap() |> ignore
  let work = @signal_work.FrameWork::install(scene).unwrap()
  let scope = scene.root_scope()
  let send = @web_http.port().bind(work, scope).unwrap()
  @http.subscribe(
    send,
    scene,
    scope,
    url,
    e => messages.write_string(e.id + "/" + e.event + "/" + e.data),
    result => {
      messages.write_string(
        match result {
          Ok(_) => "/done"
          Err(Unsupported) => "/unsupported"
          Err(_) => "/error"
        },
      )
    },
  )
  |> ignore
}

///|
#export_name("frame")
pub fn frame(ms : Int32) -> String {
  scene.set_frame_time(ms.to_uint64())
  scene.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  messages.to_string()
}

///|
#export_name("upload")
pub fn upload(id : Int32, url : String) -> Bool {
  let source : @http.Upload = match id {
    17 => Range("paste:1", 1L, 3)
    18 => Form([Field("x\n\"", "a\rb"), File("pic", "a\"\n", "launch:1")])
    19 => File("paste:2")
    20 => File("paste:3")
    22 => File("launch:2")
    25 => File("paste:4")
    _ => File("paste:1")
  }
  let call = @http.Call::new(
    @http.Method::post(),
    url,
    upload=source,
    max_upload=if id == 20 { 4 } else { 4096 },
  )
  port.start(id, if id == 25 { call.manual() } else { call }) is Ok(_)
}
