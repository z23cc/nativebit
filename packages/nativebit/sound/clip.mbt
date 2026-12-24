///|
#derive(Eq, Debug, Hash)
pub(all) enum Group {
  Effects
  Music
}

///|
#derive(Eq, Debug)
pub(all) struct Mix {
  volume : Double
  rate : Double
  pan : Double
  looping : Bool
  group : Group
}

///|
#derive(Eq, Debug)
pub(all) enum Output {
  Cold
  Locked
  Warming
  Ready
  Resting
  NoDevice
  Closed
}

///|
/// One host instance per Audio. load receives validated interleaved PCM16.
pub(all) struct ClipPort {
  output : () -> Output
  enable : () -> Unit
  load : (Int32, Bytes, Int32, Int32, Int32, Int32) -> Bool
  play : (Int32, Int32, Mix) -> Bool
  gain : (Int32, Double) -> Unit
  active : (Int32) -> Bool
  stop : (Int32) -> Unit
  drop : (Int32) -> Unit
  unplug : () -> Bool
  track : (Bool) -> Unit
  close : () -> Unit
}

///|
priv struct Bank {
  host : ClipPort?
  slots : FixedArray[Voice?]
  groups : Map[Group, Double]
  mut serial : Int32
  mut bytes : Int32
  mut count : Int32
  mut pending : (() -> Unit)?
}

///|
struct Clip {
  audio : Audio
  id : Int32
  size : Int32
  seconds : Double
  mut dead : Bool
}

///|
struct Voice {
  clip : Clip
  slot : Int32
  mix : Mix
  end : UInt64
}

///|
fn Bank::new(port : Port) -> Bank {
  {
    host: port.clips.map(f => f()),
    slots: FixedArray::make(16, None),
    groups: {},
    serial: 0,
    bytes: 0,
    count: 0,
    pending: None,
  }
}

///|
pub fn Audio::output(self : Audio) -> Output {
  if self.scope.is_disposed() {
    return Closed
  }
  if self.bank.host is Some(h) {
    ignore(self.output_state.get())
    return (h.output)()
  }
  if self.port.alert is None {
    Ready
  } else {
    NoDevice
  }
}

///|
pub fn Audio::enable(self : Audio) -> Unit {
  if !self.scope.is_disposed() && self.bank.host is Some(h) {
    (h.enable)()
  }
}

///|
/// One decode at a time. The next UI step delivers completion unless cancelled.
pub fn Audio::load(
  self : Audio,
  bytes : Bytes,
  done : (Result[Clip, Failure]) -> Unit,
) -> () -> Unit {
  let bank = self.bank
  let reject = (e : Failure) => {
    done(Err(e))
    () => ()
  }
  if self.scope.is_disposed() {
    return reject(Closed)
  }
  if bank.pending is Some(_) {
    return reject(Busy)
  }
  let w = match wave(bytes) {
    Ok(w) => w
    Err(e) => return reject(e)
  }
  let size = w.frames * w.channels * 4
  if bank.count >= 64 || size > 8388608 - bank.bytes {
    return reject(Limit)
  }
  let id = bank.serial + 1
  if bank.host is Some(h) {
    if !(h.load)(id, bytes, w.start, w.frames, w.channels, w.hz) {
      // A cancelled load can still be on its way in the host.
      return reject(if (h.output)() is NoDevice { NoDevice } else { Busy })
    }
    self.enable()
  } else if self.port.alert is Some(_) {
    return reject(Unsupported)
  }
  let clip : Clip = {
    audio: self,
    id,
    size,
    seconds: w.frames.to_double() / w.hz.to_double(),
    dead: false,
  }
  bank.serial = id
  bank.bytes += size
  bank.count += 1
  let live = Ref(true)
  bank.pending = Some(() => {
    live.val = false
    done(Ok(clip))
  })
  () => {
    if live.val {
      live.val = false
      bank.pending = None
      clip.dispose()
    }
  }
}

///|
fn Audio::pump_clips(self : Audio) -> Unit {
  if self.scope.is_disposed() {
    return
  }
  if self.bank.host is Some(h) && (h.unplug)() && !self.wish.paused {
    self.set_track({ ..self.wish, paused: true, })
  }
  let out = self.output()
  if self.output_state.peek() != out {
    self.output_state.set(out)
  }
  if self.bank.pending is Some(f) && out != Warming {
    self.bank.pending = None
    f()
  }
}

///|
fn Voice::active(self : Voice) -> Bool {
  let a = self.clip.audio
  if a.bank.host is Some(h) {
    (h.active)(self.slot)
  } else {
    self.mix.looping || (a.clock)() < self.end
  }
}

///|
pub fn Clip::play(
  self : Clip,
  volume~ : Double = 1.0,
  rate~ : Double = 1.0,
  pan~ : Double = 0,
  looping~ : Bool = false,
  group~ : Group = Effects,
) -> Result[Voice, Failure] {
  let a = self.audio
  let b = a.bank
  if self.dead || a.scope.is_disposed() {
    return Err(Closed)
  }
  guard volume >= 0 &&
    volume <= 1 &&
    rate >= 0.5 &&
    rate <= 2 &&
    pan >= -1 &&
    pan <= 1 else {
    return Err(Invalid)
  }
  let mix : Mix = { volume, rate, pan, looping, group, }
  let reject = (e : Failure) => {
    a.event(Play(self.id, mix, -1), Err(e)) |> ignore
    Err(e)
  }
  if a.muted.peek() {
    return reject(Muted)
  }
  match a.output() {
    Locked => return reject(Locked)
    NoDevice => return reject(NoDevice)
    Cold | Warming => return reject(NotReady)
    _ => ()
  }
  let mut recorded = -1
  if a.expected is Some(log) &&
    a.cursor < log.length() &&
    log[a.cursor].command is Play(_, _, i) {
    if log[a.cursor].result is Err(e) {
      return reject(e)
    }
    recorded = i
  }
  for slot in 0..<16 {
    if (recorded >= 0 && slot != recorded) ||
      (recorded < 0 && b.slots[slot] is Some(v) && v.active()) {
      continue
    }
    if b.host is Some(h) &&
      !(h.play)(slot, self.id, {
        ..mix,
        volume: volume * b.groups.get(group).unwrap_or(1),
      }) {
      return reject(NoDevice)
    }
    let end = (a.clock)() + (self.seconds * 1000000000.0 / rate).to_uint64()
    let v : Voice = { clip: self, slot, end, mix, }
    b.slots[slot] = Some(v)
    if a.event(Play(self.id, mix, slot), Ok(())) is Err(e) {
      b.slots[slot] = None
      return Err(e)
    }
    return Ok(v)
  }
  reject(Busy)
}

///|
pub fn Voice::stop(self : Voice) -> Unit {
  let a = self.clip.audio
  let b = a.bank
  if b.slots[self.slot] is Some(v) && physical_equal(v, self) {
    b.slots[self.slot] = None
    if b.host is Some(h) {
      (h.stop)(self.slot)
    }
    a.event(Stop(self.slot), Ok(())) |> ignore
  }
}

///|
pub fn Audio::stop_all(self : Audio) -> Unit {
  for slot in self.bank.slots {
    if slot is Some(v) {
      v.stop()
    }
  }
}

///|
pub fn Clip::dispose(self : Clip) -> Unit {
  if self.dead || self.audio.scope.is_disposed() {
    return
  }
  self.dead = true
  let b = self.audio.bank
  for slot in b.slots {
    if slot is Some(v) && v.clip.id == self.id {
      v.stop()
    }
  }
  if b.host is Some(h) {
    (h.drop)(self.id)
  }
  b.bytes -= self.size
  b.count -= 1
}

///|
pub fn Audio::set_group_volume(
  self : Audio,
  group : Group,
  volume : Double,
) -> Result[Unit, Failure] {
  guard !self.scope.is_disposed() else { return Err(Closed) }
  guard volume >= 0 && volume <= 1 else { return Err(Invalid) }
  self.bank.groups[group] = volume
  if self.bank.host is Some(h) {
    for slot in self.bank.slots {
      if slot is Some(v) && v.mix.group == group && v.active() {
        (h.gain)(v.slot, volume * v.mix.volume)
      }
    }
  }
  self.event(GroupVolume(group, volume), Ok(()))
}
