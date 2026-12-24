///|
/// The parts of the page a phone covers, in points: the safe area on each
/// side and the height of the software keyboard over the canvas. Zero on
/// desktop, and zero for a part the page does not cover.
#derive(Eq, Debug)
pub(all) struct Snapshot {
  top : Double
  right : Double
  bottom : Double
  left : Double
  keyboard : Double
}

///|
pub fn Snapshot::zero() -> Snapshot {
  { top: 0.0, right: 0.0, bottom: 0.0, left: 0.0, keyboard: 0.0, }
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
  { current: initial, serial: 0, listeners: {}, }
}

///|
pub fn Source::snapshot(self : Source) -> Snapshot {
  self.current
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
/// Publishes `next`; listeners only run when a value actually changed.
pub fn Source::publish(self : Source, next : Snapshot) -> Unit {
  if self.current == next {
    return
  }
  self.current = next
  for id in self.listeners.keys().to_array() {
    if self.listeners.get(id) is Some(f) {
      f(next)
    }
  }
}

///|
pub struct Window {
  top : @signal.Memo[Double]
  right : @signal.Memo[Double]
  bottom : @signal.Memo[Double]
  left : @signal.Memo[Double]
  keyboard : @signal.Memo[Double]
}

///|
/// Each window observes one atomic snapshot and owns its subscription.
pub fn Source::watch(self : Source, sc : @signal.Scope) -> Window {
  let v = sc.signal(self.snapshot())
  sc.on_cleanup((self.changes().listen)(s => v.set(s)))
  {
    top: sc.memo(() => v.get().top),
    right: sc.memo(() => v.get().right),
    bottom: sc.memo(() => v.get().bottom),
    left: sc.memo(() => v.get().left),
    keyboard: sc.memo(() => v.get().keyboard),
  }
}

///|
/// Shared adapter wire: five lines of integer hundredths of a point.
pub fn decode(raw : String) -> Snapshot? {
  guard raw.split("\n").to_array() is [top, right, bottom, left, keyboard] else {
    return None
  }
  let parts = [top, right, bottom, left, keyboard]
  let values : Array[Double] = []
  for part in parts {
    let n = @string.parse_int(part) catch { _ => return None }
    guard n >= 0 && n <= 100 * 10000 else { return None }
    values.push(n.to_double() / 100.0)
  }
  Some({
    top: values[0],
    right: values[1],
    bottom: values[2],
    left: values[3],
    keyboard: values[4],
  })
}
