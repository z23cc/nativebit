///|
#derive(Eq, Debug)
pub(all) struct Session {
  sleeping : Bool
  screen_on : Bool
  active : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Power {
  on_battery : Bool
  percent : Int32?
  low_power : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Network {
  online : Bool
  expensive : Bool?
  constrained : Bool?
}

///|
#derive(Eq, Debug)
pub struct Layout {
  id : String
  name : String
  priv keys : Array[String]
}

///|
/// Physical US letter or digit, independent of the current layout.
pub fn Layout::printed(self : Layout, key : Char) -> String? {
  let positions = "abcdefghijklmnopqrstuvwxyz0123456789"
  guard positions.find(key.to_string().to_lower()) is Some(i) else {
    return None
  }
  self.keys.get(i).filter(s => s != "")
}

///|
pub(all) struct Snapshot {
  session : Session?
  power : Power?
  network : Network?
  layout : Layout?
}

///|
pub(all) enum Event {
  Unavailable
  End
  DisplayLock(WakeState)
  Shortcut(UInt64)
  Sleep
  Wake
  Screen(Bool)
  Active(Bool)
  Supply(Power)
  Path(Network)
  Keyboard(Layout)
}

///|
pub(all) enum Mode {
  Display
  System
}

///|
#derive(Eq, Debug)
pub(all) enum WakeState {
  Pending
  Held
  Suspended
  Denied
  Released
}

///|
pub struct Lease {
  state : @signal.Memo[WakeState]
  release : () -> Unit
}

///|
#derive(Eq, Debug)
pub enum SystemChange {
  Accent(UInt32?)
  MemoryPressure(critical~ : Bool)
  SpaceChanged
}

///|
struct Source {
  mut reason : (() -> Int32)?
  mut accent_color : UInt32?
  observers : Map[Int32, (SystemChange) -> Unit]
  holds : Map[Int32, (Bool) -> Unit]
  mut current : Snapshot
  mut ticket : Int32
  shortcuts : Map[Int32, (UInt64, UInt32)]
  mut bind : ((Int32, UInt32) -> Int32)?
  mut startup : ((Int32) -> Int32)?
  mut serial : Int32
  mut closed : Bool
  listeners : Map[Int32, (Event) -> Unit]
  acquire : (Mode, String) -> Result[() -> Unit, @services.Failure]
}

///|
pub fn Source::new(
  desktop~ : Bool = false,
  acquire~ : (Mode, String) -> Result[() -> Unit, @services.Failure] = (_, _) => {
    Err(Absent(Unsupported))
  },
) -> Source {
  let awake : Session = { sleeping: false, screen_on: true, active: true, }
  let session = if desktop { Some(awake) } else { None }
  {
    current: { session, power: None, network: None, layout: None, },
    reason: None,
    ticket: 0,
    accent_color: None,
    observers: {},
    holds: {},
    shortcuts: {},
    bind: None,
    startup: None,
    serial: 0,
    closed: false,
    listeners: {},
    acquire,
  }
}

///|
pub fn Source::snapshot(self : Source) -> Snapshot {
  self.current
}

///|
pub fn Source::events(self : Source) -> @services.Events[Event] {
  {
    listen: f => {
      self.serial += 1
      let id = self.serial
      if !self.closed {
        self.listeners[id] = f
      }
      () => self.listeners.remove(id)
    },
  }
}

///|
pub fn Source::publish(self : Source, event : Event) -> Unit {
  guard !self.closed else { return }
  self.closed = event is End
  let s = self.current
  self.current = match event {
    Unavailable | End | DisplayLock(_) | Shortcut(_) => s
    Supply(power) => { ..s, power: Some(power), }
    Path(network) => { ..s, network: Some(network), }
    Keyboard(layout) => { ..s, layout: Some(layout), }
    _ => {
      guard s.session is Some(x) else { return }
      let next = match event {
        Sleep => { ..x, sleeping: true, }
        Wake => { ..x, sleeping: false, }
        Screen(screen_on) => { ..x, screen_on, }
        Active(active) => { ..x, active, }
        _ => return
      }
      { ..s, session: Some(next), }
    }
  }
  for id in self.listeners.keys().to_array() {
    if self.listeners.get(id) is Some(f) {
      f(event)
    }
  }
}

///|
pub struct Window {
  session : @signal.Memo[Session?]
  power : @signal.Memo[Power?]
  network : @signal.Memo[Network?]
  layout : @signal.Memo[Layout?]
}

///|
pub fn Source::watch(self : Source, sc : @signal.Scope) -> Window {
  let v = sc.signal(self.current)
  sc.on_cleanup((self.events().listen)(_ => v.set(self.current)))
  {
    session: sc.memo(() => v.get().session),
    power: sc.memo(() => v.get().power),
    network: sc.memo(() => v.get().network),
    layout: sc.memo(() => v.get().layout),
  }
}

///|
pub fn Source::keep_awake(
  self : Source,
  sc : @signal.Scope,
  mode : Mode,
  reason : String,
) -> Result[Lease, @services.Failure] {
  guard !self.closed && !sc.is_disposed() else { return Err(Closed) }
  guard !reason.trim().is_empty() &&
    reason.length() <= 512 &&
    !reason.contains("\u0000") else {
    return Err(Invalid)
  }
  let stop = match (self.acquire)(mode, reason) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let initial = if self.current.session is Some(_) { Held } else { Pending }
  let state = sc.signal(initial)
  self.serial += 1
  let id = self.serial
  let release = () => {
    if self.listeners.contains(id) {
      self.listeners.remove(id)
      stop()
      state.set(Released)
    }
  }
  self.listeners[id] = event => {
    match event {
      End => release()
      DisplayLock(next) => state.set(next)
      _ => ()
    }
  }
  sc.on_cleanup(release)
  Ok({ state: sc.memo(() => state.get()), release, })
}

///|
pub fn Source::close(self : Source) -> Unit {
  guard !self.closed else { return }
  self.publish(End)
  self.listeners.clear()
  self.observers.clear()
}

///|
pub fn Source::accent(self : Source) -> UInt32? {
  self.accent_color
}

///|
pub fn Source::changes(self : Source) -> @services.Events[SystemChange] {
  {
    listen: f => {
      self.serial += 1
      let n = self.serial
      if !self.closed {
        self.observers[n] = f
      }
      () => self.observers.remove(n)
    },
  }
}

///|
fn Source::change(self : Source, value : SystemChange) -> Unit {
  if value is Accent(rgb) {
    if rgb == self.accent_color {
      return
    }
    self.accent_color = rgb
  }
  for id in self.observers.keys().to_array() {
    if self.observers.get(id) is Some(f) {
      f(value)
    }
  }
}

///|
/// Session edges occupy 1–6, layout 9, path flags 16–31 and supply flags 256–1023.
pub fn Source::accept(self : Source, code : Int32, data : String) -> Unit {
  guard !self.closed else { return }
  let event = match code {
    11 | 12 => return self.change(MemoryPressure(critical=code == 12))
    13 => return self.change(Accent(None))
    14 => return self.change(SpaceChanged)
    0x1000000..<=0x1ffffff =>
      return self.change(Accent(Some(code.reinterpret_as_uint() & 0xffffffU)))
    65537..<=114687 => {
      if self.holds.get(code - 65536) is Some(f) {
        f(false)
      }
      return
    }
    -1 => DisplayLock(Held)
    -2 => DisplayLock(Suspended)
    -3 => DisplayLock(Denied)
    -4 => DisplayLock(Pending)
    10 => Unavailable
    1025..<=50175 => {
      guard self.shortcuts.get(code - 1024) is Some((id, _)) else { return }
      if self.holds.get(code - 1024) is Some(f) {
        f(true)
      }
      Shortcut(id)
    }
    1 => Sleep
    2 => Wake
    3 | 4 => Screen(code == 4)
    5 | 6 => Active(code == 6)
    9 => {
      let parts = data.split("\n").map(x => x.to_owned()).to_array()
      guard parts.length() == 38 else { return }
      Keyboard({ id: parts[0], name: parts[1], keys: parts[2:].to_owned(), })
    }
    16..<=31 => {
      let cost = Some(code).filter(v => (v & 8) != 0)
      Path({
        online: (code & 1) != 0,
        expensive: cost.map(v => (v & 2) != 0),
        constrained: cost.map(v => (v & 4) != 0),
      })
    }
    256..<=1023 => {
      let n = code & 127
      Supply({
        on_battery: (code & 128) != 0,
        percent: if n <= 100 {
          Some(n)
        } else {
          None
        },
        low_power: (code & 512) != 0,
      })
    }
    _ => return
  }
  self.publish(event)
}
