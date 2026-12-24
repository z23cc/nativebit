///|
/// Monday is 1 and Sunday 7. Text scale is relative to the usual body text.
#derive(Eq, Debug)
pub(all) struct Snapshot {
  languages : Array[String]
  region : String
  first_day : Int32
  hour24 : Bool
  text_scale : Double
  reduced_motion : Bool
  increased_contrast : Bool
}

///|
fn Snapshot::copy(self : Snapshot) -> Snapshot {
  { ..self, languages: self.languages.copy(), }
}

///|
/// One source per host. A test can publish snapshots without an adapter.
struct Source {
  mut reader : Bool?
  readers : Map[Int32, @signal.Signal[Bool?]]
  mut current : Snapshot
  mut clock : Clock
  clocks : Map[Int32, (Clock) -> Unit]
  mut serial : Int32
  listeners : Map[Int32, (Snapshot) -> Unit]
}

///|
pub fn Source::new(initial : Snapshot) -> Source {
  {
    reader: None,
    readers: {},
    clock: { revision: 0, zone: None, short_date_pattern: None, },
    clocks: {},
    current: initial.copy(),
    serial: 0,
    listeners: {},
  }
}

///|
pub fn Source::snapshot(self : Source) -> Snapshot {
  self.current.copy()
}

///|
pub fn Source::changes(self : Source) -> @services.Events[Snapshot] {
  {
    listen: f => {
      self.serial += 1
      let id = self.serial
      self.listeners[id] = f
      () => self.listeners.remove(id)
    },
  }
}

///|
pub fn Source::publish(self : Source, next : Snapshot) -> Unit {
  if self.current == next {
    return
  }
  let current = next.copy()
  self.current = current
  for id in self.listeners.keys().to_array() {
    if !physical_equal(self.current, current) {
      break
    }
    if self.listeners.get(id) is Some(f) {
      f(current.copy())
    }
  }
}

///|
pub fn Source::publish_reader(self : Source, active : Bool?) -> Unit {
  if self.reader == active {
    return
  }
  self.reader = active
  for _, v in self.readers {
    v.set(active)
  }
}

///|
pub struct Window {
  /// None when the desktop has no screen-reader status (including the Web).
  screen_reader : @signal.Memo[Bool?]
  languages : @signal.Memo[Array[String]]
  region : @signal.Memo[String]
  first_day : @signal.Memo[Int32]
  hour24 : @signal.Memo[Bool]
  text_scale : @signal.Memo[Double]
  reduced_motion : @signal.Memo[Bool]
  increased_contrast : @signal.Memo[Bool]
}

///|
/// Each window observes one atomic snapshot and owns its subscription.
pub fn Source::watch(self : Source, sc : @signal.Scope) -> Window {
  let v = sc.signal(self.snapshot())
  let screen_reader = sc.signal(self.reader)
  let id = self.serial
  self.readers[id] = screen_reader
  sc.on_cleanup(() => self.readers.remove(id))
  sc.on_cleanup((self.changes().listen)(s => v.set(s)))
  {
    screen_reader: sc.memo(() => screen_reader.get()),
    languages: sc.memo(() => v.get().languages),
    region: sc.memo(() => v.get().region),
    first_day: sc.memo(() => v.get().first_day),
    hour24: sc.memo(() => v.get().hour24),
    text_scale: sc.memo(() => v.get().text_scale),
    reduced_motion: sc.memo(() => v.get().reduced_motion),
    increased_contrast: sc.memo(() => v.get().increased_contrast),
  }
}

///|
/// Shared adapter wire. Text scale travels as integer percent.
pub fn decode(raw : String) -> Snapshot? {
  guard raw.split("\n").to_array()
    is [tags, region, day, clock, scale, motion, contrast] else {
    return None
  }
  let first_day = @string.parse_int(day) catch { _ => 0 }
  let percent = @string.parse_int(scale) catch { _ => 0 }
  guard first_day >= 1 &&
    first_day <= 7 &&
    percent > 0 &&
    [clock, motion, contrast].iter().all(x => x == "1" || x == "0") else {
    return None
  }
  let languages = tags
    .split(",")
    .filter(s => !s.is_empty())
    .map(s => s.to_owned())
    .to_array()
  guard !languages.is_empty() else { return None }
  Some({
    languages,
    region: region.to_owned(),
    first_day,
    hour24: clock == "1",
    text_scale: percent.to_double() / 100,
    reduced_motion: motion == "1",
    increased_contrast: contrast == "1",
  })
}

///|
/// Unsupported device preferences are absent. Patterns use the host's syntax.
#derive(Eq, Debug)
pub struct Clock {
  revision : Int32
  zone : String?
  short_date_pattern : String?
}

///|
/// Observe clock adjustments and zone/pattern changes as one value.
pub fn Source::clock(self : Source, sc : @signal.Scope) -> @signal.Memo[Clock] {
  let signal = sc.signal(self.clock)
  self.serial += 1
  let key = self.serial
  self.clocks[key] = v => signal.set(v)
  sc.on_cleanup(() => self.clocks.remove(key))
  sc.memo(() => signal.get())
}

///|
/// Adapters and fakes supply the IANA name, a newline and the raw short date pattern.
pub fn Source::publish_clock(
  self : Source,
  raw : String,
  adjusted~ : Bool = false,
) -> Unit {
  guard raw.split_once("\n") is Some((name, pattern)) else { return }
  let zone = if name.is_empty() { None } else { Some(name.to_owned()) }
  let short_date_pattern = if pattern.is_empty() {
    None
  } else {
    Some(pattern.to_owned())
  }
  if !adjusted &&
    zone == self.clock.zone &&
    short_date_pattern == self.clock.short_date_pattern {
    return
  }
  self.clock = { zone, short_date_pattern, revision: self.clock.revision + 1, }
  for key in self.clocks.keys().to_array() {
    if self.clocks.get(key) is Some(f) {
      f(self.clock)
    }
  }
}

///|
/// Fire once at an absolute Unix millisecond deadline. Re-read the wall
/// clock on each revision and on timer delivery, including a backward jump.
pub fn Source::deadline(
  self : Source,
  sc : @signal.Scope,
  driver : @signal.SceneDriver,
  at_ms : Int64,
  now_ms~ : () -> Int64,
  fire : () -> Unit,
) -> Unit {
  let owner = sc.child()
  let clock = self.clock(owner)
  let mut arm : () -> Unit = () => ()
  let timer = driver.timer(owner, () => arm())
  arm = () => {
    let now = now_ms()
    if now >= at_ms {
      owner.dispose()
      fire()
    } else {
      timer.start(
        (at_ms.to_double() - now.to_double())
        .clamp(min=1.0, max=2147483647.0)
        .to_int(),
      )
    }
  }
  owner.effect(() => {
    clock.get() |> ignore
    arm()
  })
}
