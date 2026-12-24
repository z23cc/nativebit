///|
#derive(Eq, Debug)
pub(all) enum Permission {
  Unknown
  Granted
  Denied
  Unavailable
}

///|
#derive(Eq, Debug)
pub(all) enum Recording {
  Idle
  Requesting
  Recording
  Stopped
  Denied
  Overrun
  Unavailable
  Failed
  Closed
}

///|
/// A session owns a ten-second PCM16 ring until close, including after stop.
pub(all) struct Capture {
  state : () -> Recording
  rate : () -> Int32
  pull : () -> Bytes
  stop : () -> Unit
  close : () -> Unit
}

///|
struct InputPort {
  permission : () -> Permission
  open : (Int32) -> Capture
}

///|
/// Supply a fake here in tests and replay. Open runs only in a bound user action.
pub fn input_port(
  permission : () -> Permission,
  open : (Int32) -> Capture,
) -> InputPort {
  { permission, open, }
}

///|
struct Microphone {
  scope : @signal.Scope
  port : InputPort
  mut input : Capture?
  status : @signal.Signal[Recording]
  peak : @signal.Signal[Double]
}

///|
pub fn Microphone::new(scope : @signal.Scope, port : InputPort) -> Microphone {
  let mic : Microphone = {
    scope,
    port,
    input: None,
    status: scope.signal(Idle),
    peak: scope.signal(0.0),
  }
  scope.on_cleanup(() => {
    mic.status.set(Closed)
    mic.peak.set(0)
    if mic.input is Some(c) {
      mic.input = None
      (c.close)()
    }
  })
  mic
}

///|
pub fn Microphone::permission(self : Microphone) -> Permission {
  if self.scope.is_disposed() {
    return Unavailable
  }
  match (self.port.permission)() {
    Unknown =>
      match self.state() {
        Denied => Denied
        Recording | Overrun => Granted
        Unavailable => Unavailable
        Stopped if self.sample_rate() > 0 => Granted
        _ => Unknown
      }
    p => p
  }
}

///|
pub fn Microphone::state(self : Microphone) -> Recording {
  if self.scope.is_disposed() {
    Closed
  } else {
    self.status.get()
  }
}

///|
pub fn Microphone::level(self : Microphone) -> Double {
  if self.scope.is_disposed() {
    0
  } else {
    self.peak.get()
  }
}

///|
pub fn Microphone::sample_rate(self : Microphone) -> Int32 {
  if self.input is Some(c) {
    (c.rate)()
  } else {
    0
  }
}

///|
/// Bind once to a Record button. A new take discards the previous unread tail.
pub fn Microphone::bind_start(
  self : Microphone,
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
  max_frames? : Int32,
) -> Bool {
  guard !self.scope.is_disposed() && !(max_frames is Some(n) && n <= 0) else {
    return false
  }
  driver.on_action(node, () => self.begin(max_frames.unwrap_or(0)))
}

///|
fn Microphone::begin(self : Microphone, limit : Int32) -> Unit {
  if self.scope.is_disposed() {
    return
  }
  if self.input is Some(c) {
    if (c.state)() is (Requesting | Recording) {
      return
    }
    (c.close)()
  }
  self.input = Some((self.port.open)(limit))
  self.peak.set(0)
  self.step()
}

///|
pub fn Microphone::step(self : Microphone) -> Unit {
  if self.input is Some(c) {
    let state = (c.state)()
    self.status.set_if_changed(state) |> ignore
    if state != Recording {
      self.peak.set_if_changed(0) |> ignore
    }
  }
}

///|
pub fn Microphone::stop(self : Microphone) -> Unit {
  if self.input is Some(c) {
    (c.stop)()
    self.step()
  }
}

///|
/// Empty means no chunk ready yet. Final frames remain readable after stop.
pub fn Microphone::pull(self : Microphone) -> Bytes {
  guard self.input is Some(c) else { return b"" }
  let data = (c.pull)()
  let mut peak = 0
  for i = 0; i + 1 < data.length(); i = i + 2 {
    let value = short(data, i)
    peak = peak.max(if value >= 32768 { 65536 - value } else { value })
  }
  if !data.is_empty() {
    self.peak.set_if_changed(peak.to_double() / 32768) |> ignore
  }
  self.step()
  data
}

///|
/// Save a short take as one write. Long recordings can stream pull() directly.
pub fn write_wav(
  port : @files.Port,
  scope : @signal.Scope,
  path : String,
  rate : Int32,
  chunks : Array[Bytes],
  done : (Result[Unit, @files.Failure]) -> Unit,
) -> () -> Unit {
  let mut size = 0
  for chunk in chunks {
    if chunk.length() % 2 != 0 || chunk.length() > 0x7fffffff - 44 - size {
      done(Err(Invalid))
      return () => ()
    }
    size += chunk.length()
  }
  guard size > 0 && rate >= 8000 && rate <= 48000 else {
    done(Err(Invalid))
    return () => ()
  }
  let words = [
    0x46464952,
    size + 36,
    0x45564157,
    0x20746d66,
    16,
    65537,
    rate,
    rate * 2,
    1048578,
    0x61746164,
    size,
  ]
  let buf = Buffer(capacity=size + 44)
  for x in words {
    buf.write_int_le(x)
  }
  for chunk in chunks {
    buf.write_bytesview(chunk[:])
  }
  port.write(scope, path, buf.to_bytes(), done, max_bytes=size + 44)
}

///|
pub fn recording_state(code : Int32) -> Recording {
  match code {
    1 => Requesting
    2 => Recording
    3 => Stopped
    4 => Denied
    5 => Overrun
    6 => Unavailable
    _ => Failed
  }
}
