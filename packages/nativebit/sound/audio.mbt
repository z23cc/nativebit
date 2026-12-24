///|
#derive(Eq, Debug)
pub(all) enum Failure {
  Unsupported
  Muted
  Closed
  ReplayMismatch
}

///|
#derive(Eq, Debug)
pub(all) enum Command {
  Mute(Bool)
  Alert
}

///|
#derive(Eq, Debug)
pub(all) struct Entry {
  time_ns : UInt64
  command : Command
  result : Result[Unit, Failure]
}

///|
struct Port {
  alert : (() -> Result[Unit, Failure])?
}

///|
pub fn Port::new(alert : () -> Result[Unit, Failure]) -> Port {
  { alert: Some(alert), }
}

///|
/// Simulation accepts requests without calling the host.
pub fn Port::silent() -> Port {
  { alert: None, }
}

///|
priv struct Gain {
  player : @signal.VideoPlayer
  mut desired : (Bool, Double, Double)?
  mut closed : Bool
}

///|
struct Audio {
  scope : @signal.Scope
  port : Port
  muted : @signal.Signal[Bool]
  gains : Array[Gain]
  clock : () -> UInt64
  record : ((Entry) -> Unit)?
  mut expected : Array[Entry]?
  mut cursor : Int32
  mut mismatch : Bool
}

///|
/// Pass the same clock used by the input recorder. The app owns the recording.
pub fn Audio::new(
  scope : @signal.Scope,
  port~ : Port = Port::silent(),
  now_ns~ : () -> UInt64 = () => 0UL,
  record? : (Entry) -> Unit,
) -> Audio {
  let a : Audio = {
    scope,
    port,
    muted: scope.signal(false),
    gains: [],
    clock: now_ns,
    record,
    expected: None,
    cursor: 0,
    mismatch: false,
  }
  scope.on_cleanup(() => {
    for g in a.gains {
      g.close()
    }
    a.gains.clear()
    a.expected = None
  })
  a
}

///|
pub fn Audio::replay(
  scope : @signal.Scope,
  entries : Array[Entry],
  now_ns~ : () -> UInt64,
) -> Audio {
  let a = Audio::new(scope, now_ns~)
  a.expected = Some(entries.copy())
  a
}

///|
/// False on a missing, extra, reordered or mistimed command.
pub fn Audio::replayed(self : Audio) -> Bool {
  self.expected is Some(t) && !self.mismatch && self.cursor == t.length()
}

///|
fn Audio::event(
  self : Audio,
  command : Command,
  result : Result[Unit, Failure],
) -> Result[Unit, Failure] {
  if self.record is None && self.expected is None {
    return result
  }
  let time_ns = (self.clock)()
  if self.expected is Some(t) {
    if !self.mismatch && self.cursor < t.length() {
      let e = t[self.cursor]
      if e.time_ns == time_ns &&
        e.command == command &&
        (
          e.result == result ||
          (command == Alert && result is Ok(_) && e.result is Err(Unsupported))
        ) {
        self.cursor += 1
        return e.result
      }
    }
    self.mismatch = true
    return Err(ReplayMismatch)
  }
  if self.record is Some(write) {
    write({ time_ns, command, result, })
  }
  result
}

///|
pub fn Audio::alert(self : Audio) -> Result[Unit, Failure] {
  if self.scope.is_disposed() {
    return Err(Closed)
  }
  let result = if self.muted.peek() {
    Err(Muted)
  } else if self.port.alert is Some(ring) {
    ring()
  } else {
    Ok(())
  }
  self.event(Alert, result)
}

///|
pub fn Audio::muted(self : Audio) -> Bool {
  self.muted.get()
}

///|
pub fn Audio::mute(self : Audio, value : Bool) -> Unit {
  if self.scope.is_disposed() {
    return
  }
  if self.muted.peek() != value {
    for g in self.gains.copy() {
      g.apply(value)
    }
    self.muted.set(value)
  }
  self.event(Mute(value), Ok(())) |> ignore
}

///|
fn Gain::apply(self : Gain, muted : Bool) -> Unit {
  if !self.closed && self.desired is Some((running, gain, rate)) {
    (self.player.control)(running, if muted { 0.0 } else { gain }, rate)
  }
}

///|
fn Gain::close(self : Gain) -> Unit {
  if !self.closed {
    self.closed = true
    (self.player.close)()
  }
}

///|
/// Install once at the video port boundary. Muting preserves clocks and local volume edits.
/// A simulated app never opens the underlying device.
pub fn Audio::video_port(
  self : Audio,
  port : @signal.VideoPort,
) -> @signal.VideoPort {
  {
    base: port.base,
    open: (app, src, generation) => {
      guard !self.scope.is_disposed() && self.port.alert is Some(_) else {
        return None
      }
      guard (port.open)(app, src, generation) is Some(player) else {
        return None
      }
      let g : Gain = { player, desired: None, closed: false, }
      self.gains.push(g)
      Some({
        control: (playing, gain, rate) => {
          g.desired = Some((playing, gain, rate))
          g.apply(self.muted.peek())
        },
        changed: delay => !g.closed && (player.changed)(delay),
        seek: (n, t) => if !g.closed { (player.seek)(n, t) },
        sample: () => {
          if g.closed {
            {
              generation,
              width: 0,
              height: 0,
              time: 0.0,
              duration: 0.0,
              completed: 0,
              picture: NoPicture,
              network_wait: false,
              buffering: false,
              ended: false,
              error: Some(LoadFailed),
            }
          } else {
            (player.sample)()
          }
        },
        place: s => !g.closed && (player.place)(s),
        close: () => {
          if self.gains.search_by(x => physical_equal(x, g)) is Some(i) {
            self.gains.remove(i) |> ignore
          }
          g.close()
        },
      })
    },
  }
}
