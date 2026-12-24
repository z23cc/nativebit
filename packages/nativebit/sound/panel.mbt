///|
#derive(Eq, Hash, Debug)
pub(all) enum MediaKey {
  Play
  Pause
  Stop
  Previous
  Next
  Seek
}

///|
pub(all) enum Source {
  Track(Audio)
  Voice(Voice)
}

///|
/// Mode 0 releases, 1 updates time, 2 replaces a track, 3 replaces a voice.
/// Poll yields negative button bits, nonnegative seek seconds or -64 for empty.
pub(all) struct PanelPort {
  send : (Int32, String, String, Bytes, Int32, Double, Double, Double) -> Int32
  poll : () -> Double
}

///|
priv struct Publication {
  source : Source
  generation : Int32
  title : String
  artist : String
  png : Bytes
  actions : Map[MediaKey, (Double) -> Bool]
  mut paused : Bool
}

///|
struct Panel {
  port : PanelPort
  scope : @signal.Scope
  stack : Array[Publication]
  mut owner : Publication?
  mut bits : Int32
  mut sent : (Double, Double, Double, Double)
  mut mask : Int32
}

///|
pub fn Panel::new(scope : @signal.Scope, port : PanelPort) -> Panel {
  let panel : Panel = {
    port,
    scope,
    stack: [],
    owner: None,
    bits: 0,
    mask: 0,
    sent: (0, 0, 0, 0),
  }
  scope.on_cleanup(() => {
    panel.stack.clear()
    panel.refresh()
  })
  panel
}

///|
fn Source::same(self : Source, other : Source) -> Bool {
  match (self, other) {
    (Track(a), Track(b)) => physical_equal(a, b)
    (Voice(a), Voice(b)) => physical_equal(a, b)
    _ => false
  }
}

///|
pub fn Panel::withdraw(self : Panel, source : Source) -> Unit {
  self.stack.retain(p => !p.source.same(source))
  self.refresh()
}

///|
/// Publish only after playback starts. A paused track retains its position.
pub fn Panel::publish(
  self : Panel,
  source : Source,
  title : String,
  artist : String,
  actions : Array[(MediaKey, (Double) -> Bool)],
  cover? : @vector.Bitmap,
) -> Result[Unit, Failure] {
  guard !self.scope.is_disposed() else { return Err(Closed) }
  guard title.length() <= 1024 && artist.length() <= 1024 else {
    return Err(Limit)
  }
  let png = match cover {
    Some(image) => {
      guard image.width_px <= 512 && image.height_px <= 512 else {
        return Err(Limit)
      }
      image.png()
    }
    None => b""
  }
  let generation = match source {
    Track(a) => {
      guard !a.wish.paused else { return Err(NotReady) }
      a.source
    }
    Voice(_) => 0
  }
  let p = {
    source,
    generation,
    title,
    artist,
    png,
    actions: Map::from_array(actions),
    paused: false,
  }
  for i, old in self.stack {
    if old.generation == generation && old.source.same(source) {
      p.paused = old.paused
      self.stack[i] = p
      self.refresh()
      return Ok(())
    }
  }
  self.stack.push(p)
  self.refresh()
  guard self.owner is Some(owner) && physical_equal(owner, p) else {
    return Err(NotReady)
  }
  guard self.bits != 0 else {
    self.withdraw(source)
    return Err(Unsupported)
  }
  Ok(())
}

///|
fn Publication::sample(self : Publication) -> (Double, Double, Double)? {
  match self.source {
    Track(a) => {
      let s = a.track().state()
      guard !a.scope.is_disposed() &&
        a.source == self.generation &&
        !a.wish.src.is_empty() &&
        !s.ended &&
        s.error is None else {
        return None
      }
      Some((s.time, s.duration, if a.wish.paused { 0.0 } else { a.wish.rate }))
    }
    Voice(v) => {
      let a = v.clip.audio
      guard !a.scope.is_disposed() &&
        a.bank.slots[v.slot] is Some(current) &&
        physical_equal(v, current) &&
        v.active() else {
        return None
      }
      let rate = v.mix.rate
      let span = v.clip.seconds
      let t = span +
        ((a.clock)().to_double() - v.end.to_double()) * rate / 1.0e9
      Some((if t > 0 { t % span } else { 0.0 }, span, rate))
    }
  }
}

///|
fn Panel::refresh(self : Panel) -> Unit {
  let mut resumed = None
  self.stack.retain(p => {
    guard p.sample() is Some((_, _, rate)) else { return false }
    if p.paused && rate > 0 {
      resumed = Some(p)
    }
    p.paused = rate == 0
    true
  })
  if resumed is Some(p) {
    self.stack.retain(item => !physical_equal(item, p))
    self.stack.push(p)
  }
  guard self.stack.last() is Some(p) &&
    p.sample() is Some((time, duration, rate)) else {
    if self.owner is Some(_) {
      (self.port.send)(0, "", "", b"", 0, 0, 0, 0) |> ignore
      self.owner = None
      self.bits = 0
    }
    return
  }
  let length = if duration > 0 && duration < 1.0e10 { duration } else { 0.0 }
  let at = if time > 0 { time.min(length) } else { 0.0 }
  let mut mask = 0
  for k in p.actions.keys() {
    match k {
      Play if !p.paused => continue
      Pause if p.paused => continue
      Seek if length == 0 || p.source is Voice(_) => continue
      _ => mask = mask | k.bit()
    }
  }
  let mode = if self.owner is Some(old) && physical_equal(old, p) {
    1
  } else if p.source is Voice(_) {
    3
  } else {
    2
  }
  let audio = match p.source {
    Track(a) => a
    Voice(v) => v.clip.audio
  }
  let now = (audio.clock)().to_double() / 1.0e9
  let (stamp, last, span, speed) = self.sent
  let elapsed = now - stamp
  if mode == 1 &&
    mask == self.mask &&
    length == span &&
    rate == speed &&
    (rate == 0 || elapsed < 5) &&
    (at - last - elapsed * rate).abs() <= 1 {
    return
  }
  self.sent = (now, at, length, rate)
  self.owner = Some(p)
  self.mask = mask
  self.bits = (self.port.send)(
    mode,
    p.title,
    p.artist,
    if mode == 1 {
      b""
    } else {
      p.png
    },
    mask,
    at,
    length,
    if rate > 0 && rate <= 16 {
      rate
    } else {
      0
    },
  )
}

///|
/// Active capabilities: low six bits are enabled MediaKeys, then metadata, cover, position.
pub fn Panel::capabilities(self : Panel) -> Int32 {
  self.bits
}

///|
/// Pump on UI turns. None means no request.
pub fn Panel::step(self : Panel) -> Bool? {
  self.refresh()
  guard self.owner is Some(p) && self.bits != 0 else { return None }
  let value = (self.port.poll)()
  let key : MediaKey = match value {
    -1.0 => Play
    -2.0 => Pause
    -4.0 => Stop
    -8.0 => Previous
    -16.0 => Next
    t if t >= 0 => Seek
    _ => return None
  }
  guard (self.bits & self.mask & key.bit()) != 0 &&
    p.actions.get(key) is Some(handle) else {
    return Some(false)
  }
  let accepted = handle(if key == Seek { value } else { 0 })
  if accepted && key == Stop {
    self.withdraw(p.source)
  } else {
    self.refresh()
  }
  Some(accepted)
}

///|
pub fn MediaKey::bit(self : MediaKey) -> Int32 {
  match self {
    Play => 1
    Pause => 2
    Stop => 4
    Previous => 8
    Next => 16
    Seek => 32
  }
}
