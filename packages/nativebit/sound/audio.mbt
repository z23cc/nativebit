///|
#derive(Eq, Debug)
pub(all) enum Failure {
  Unsupported
  Muted
  Closed
  ReplayMismatch
  UnsupportedFormat
  Invalid
  Limit
  Busy
  NotReady
  Locked
  NoDevice
}

///|
#derive(Eq, Debug)
pub(all) enum Command {
  Play(Int32, Mix, Int32)
  GroupVolume(Group, Double)
  Decode(Int32, Int32, Int32)
  Stop(Int32)
  Mute(Bool)
  Alert
  Track(Int32, Bool, Bool, Double, Double, Bool)
  Seek(Int32, Double)
  Sample(@signal.MediaSample)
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
  decoder : ((Bytes) -> PcmSource?)?
  max_bytes : Int32
  clips : (() -> ClipPort)?
  alert : (() -> Result[Unit, Failure])?
}

///|
pub fn Port::new(
  alert : () -> Result[Unit, Failure],
  clips? : () -> ClipPort,
  decoder? : (Bytes) -> PcmSource?,
  max_bytes~ : Int32 = 67108864,
) -> Port {
  { clips, alert: Some(alert), decoder, max_bytes: max_bytes.min(67108864), }
}

///|
/// Simulation accepts requests without calling the host.
pub fn Port::silent() -> Port {
  { clips: None, alert: None, decoder: None, max_bytes: 67108864, }
}

///|
priv struct Gain {
  player : @signal.MediaPlayer
  mut desired : (Bool, Double, Double)?
  mut closed : Bool
}

///|
struct Audio {
  output_state : @signal.Signal[Output]
  bank : Bank
  scope : @signal.Scope
  media : @signal.Media
  mut wish : @signal.MediaWish
  mut source : Int32
  mut step : () -> Unit
  mut attached : Bool
  port : Port
  muted : @signal.Signal[Bool]
  gains : Array[Gain]
  streams : Array[Stream]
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
    output_state: scope.signal(Cold),
    bank: Bank::new(port),
    scope,
    media: @signal.Media::new(scope),
    wish: @signal.MediaWish::new(""),
    source: 0,
    step: () => (),
    attached: false,
    port,
    muted: scope.signal(false),
    gains: [],
    streams: [],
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
    for s in a.streams.copy() {
      s.close()
    }
    a.bank.pending = None
    a.stop_all()
    if a.bank.host is Some(h) {
      (h.close)()
    }
    a.expected = None
    a.step = () => ()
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
  a.simulate_track(0.0)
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
    if value {
      self.stop_all()
    }
    for g in self.gains.copy() {
      g.apply(value)
    }
    self.muted.set(value)
    for s in self.streams {
      s.apply()
    }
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
  port : @signal.MediaPort,
) -> @signal.MediaPort {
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
