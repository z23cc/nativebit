///|
/// One open stream of a host. `write` gets no more whole frames than `room`
/// said, all of them finite.
pub(all) struct StreamHost {
  output : () -> Output
  /// Lets the device rest while false.
  run : (Bool) -> Unit
  room : () -> Int32
  underruns : () -> Int32
  ended : () -> Bool
  write : (FixedArray[Float]) -> Unit
  finish : () -> Unit
  gain : (Double) -> Unit
  close : () -> Unit
}

///|
struct StreamPort {
  open : (Int32, Int32, Int32, Double) -> StreamHost?
}

///|
/// `open` gets the rate, one or two channels, the frames to hold and the gain
/// to begin with, and answers `None` where there is no such output. Supply a
/// fake here in tests.
pub fn stream_port(
  open : (Int32, Int32, Int32, Double) -> StreamHost?,
) -> StreamPort {
  { open, }
}

///|
/// Plays by the clock and not on a device.
fn silent_stream(
  rate : Int32,
  channels : Int32,
  frames : Int32,
  now_ns : () -> UInt64,
) -> StreamHost {
  let mut last = now_ns()
  let mut queued = 0.0
  let mut running = true
  let mut finished = false
  let mut fed = false
  let mut starved = false
  let mut underruns = 0
  let step = () => {
    let now = now_ns()
    let due = (now - last).to_double() * rate.to_double() / 1.0e9
    last = now
    if running {
      if due > queued && fed && !finished && !starved {
        starved = true
        underruns += 1
      }
      queued = (queued - due).max(0)
    }
  }
  {
    output: () => Ready,
    run: on => {
      step()
      running = on
    },
    room: () => {
      step()
      frames - queued.ceil().to_int()
    },
    underruns: () => {
      step()
      underruns
    },
    ended: () => {
      step()
      finished && queued == 0
    },
    write: samples => {
      step()
      queued += (samples.length() / channels).to_double()
      fed = true
      starved = false
    },
    finish: () => {
      step()
      finished = true
    },
    gain: _ => (),
    close: () => (),
  }
}

///|
/// Sound that the app makes as it plays.
struct Stream {
  audio : Audio
  host : StreamHost
  group : Group
  channels : Int32
  rate : Int32
  frames : Int32
  mut volume : Double
  mut written : Int64
  mut paused : Bool
  mut finished : Bool
  mut closed : Bool
  /// Ends with the stream, so that a closed one leaves nothing behind.
  scope : @signal.Scope
}

///|
/// Opens a stream of `rate` frames a second, 8,000 to 96,000, that holds
/// `seconds` of sound, 0.1 to 10. Write less for less delay; the output takes
/// about 60 ms ahead. It plays what `write` gives it, on the
/// output of the system and on the next one when that changes. `Music` or
/// `Effects` and `mute` set its loudness too; muted it goes on without a sound.
/// Recording and replay leave streams out.
pub fn Audio::stream(
  self : Audio,
  sc : @signal.Scope,
  port : StreamPort,
  rate~ : Int32,
  channels~ : Int32 = 2,
  seconds~ : Double = 0.25,
  volume~ : Double = 1,
  group~ : Group = Music,
) -> Result[Stream, Failure] {
  guard !self.scope.is_disposed() && !sc.is_disposed() else {
    return Err(Closed)
  }
  guard rate >= 8000 &&
    rate <= 96000 &&
    channels is (1 | 2) &&
    seconds >= 0.1 &&
    seconds <= 10 &&
    volume >= 0 &&
    volume <= 1 else {
    return Err(Invalid)
  }
  let frames = (rate.to_double() * seconds).to_int()
  let host = if self.port.alert is None {
    silent_stream(rate, channels, frames, self.clock)
  } else if (port.open)(rate, channels, frames, self.level(group, volume))
    is Some(host) {
    host
  } else {
    return Err(Unsupported)
  }
  let stream : Stream = {
    audio: self,
    host,
    group,
    channels,
    rate,
    frames,
    volume,
    written: 0,
    paused: false,
    finished: false,
    closed: false,
    scope: sc.child(),
  }
  self.streams.push(stream)
  stream.scope.on_cleanup(() => stream.close())
  (host.run)(true)
  Ok(stream)
}

///|
fn Audio::level(self : Audio, group : Group, volume : Double) -> Double {
  if self.muted.peek() {
    0
  } else {
    volume * self.bank.groups.get(group).unwrap_or(1)
  }
}

///|
fn Stream::apply(self : Stream) -> Unit {
  (self.host.gain)(self.audio.level(self.group, self.volume))
}

///|
/// How many frames fit now. Ask again in each turn; a frame has one sample for
/// each channel.
pub fn Stream::room(self : Stream) -> Int32 {
  if self.closed || self.finished {
    0
  } else {
    (self.host.room)()
  }
}

///|
/// Adds interleaved samples from -1 to 1 and answers how many frames it took,
/// the first ones, as far as there is room. What is not a number becomes
/// silence.
pub fn Stream::write(self : Stream, samples : ArrayView[Float]) -> Int32 {
  let count = (samples.length() / self.channels).min(self.room())
  if count > 0 {
    (self.host.write)(
      FixedArray::makei(count * self.channels, i => {
        let v = samples[i]
        if v.is_nan() {
          0
        } else {
          v.clamp(min=-1, max=1)
        }
      }),
    )
    self.written += count.to_int64()
  }
  count
}

///|
/// Seconds the output has taken so far, without the gaps.
pub fn Stream::played(self : Stream) -> Double {
  if self.closed {
    return 0
  }
  let queued = self.frames - (self.host.room)()
  (self.written - queued.to_int64()).to_double() / self.rate.to_double()
}

///|
/// How often the sound broke off because nothing was there to play. The time
/// before the first write, a pause and the end do not count.
pub fn Stream::underruns(self : Stream) -> Int32 {
  if self.closed {
    0
  } else {
    (self.host.underruns)()
  }
}

///|
/// `Ready` while there is a device, `Locked` until the first click or key in a
/// browser, `NoDevice` until there is one again.
pub fn Stream::output(self : Stream) -> Output {
  if self.closed {
    Closed
  } else {
    (self.host.output)()
  }
}

///|
pub fn Stream::pause(self : Stream, paused : Bool) -> Unit {
  if !self.closed && self.paused != paused {
    self.paused = paused
    (self.host.run)(!paused)
  }
}

///|
pub fn Stream::set_volume(self : Stream, volume : Double) -> Unit {
  if !self.closed && volume >= 0 && volume <= 1 {
    self.volume = volume
    self.apply()
  }
}

///|
/// Takes no more samples. `ended` answers true once the last one has played.
pub fn Stream::finish(self : Stream) -> Unit {
  if !self.closed && !self.finished {
    self.finished = true
    (self.host.finish)()
  }
}

///|
pub fn Stream::ended(self : Stream) -> Bool {
  let ended = self.closed || (self.finished && (self.host.ended)())
  if ended {
    self.pause(true)
  }
  ended
}

///|
/// Stops at once and drops what has not played.
pub fn Stream::close(self : Stream) -> Unit {
  if !self.closed {
    self.closed = true
    (self.host.close)()
    self.audio.streams.retain(s => !physical_equal(s, self))
    self.scope.dispose()
  }
}
