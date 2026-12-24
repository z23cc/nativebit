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
  mut current : Snapshot
  mut serial : Int32
  listeners : Map[Int32, (Snapshot) -> Unit]
}

///|
pub fn Source::new(initial : Snapshot) -> Source {
  { current: initial.copy(), serial: 0, listeners: {}, }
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
pub struct Window {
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
  sc.on_cleanup((self.changes().listen)(s => v.set(s)))
  {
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
