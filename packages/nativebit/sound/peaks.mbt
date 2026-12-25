///|
let peak_block = 128

///|
let peak_levels = 10

///|
/// The lowest and highest sample of every block of 128 frames, over all
/// channels, and of ever longer blocks above them, four of one level to one of
/// the next. About 3 KB for a second at 48 kHz.
struct Peaks {
  /// Pairs of lowest and highest. The last pair of a level may still grow.
  levels : FixedArray[Array[Float]]
  frames : @signal.Signal[Int64]
  mut rate : Int32
}

///|
pub fn Peaks::new(sc : @signal.Scope) -> Peaks {
  {
    levels: FixedArray::makei(peak_levels, _ => []),
    frames: sc.signal(0),
    rate: 0,
  }
}

///|
/// Adds interleaved samples from -1 to 1 at the end; what is not a number
/// counts as silence. The first call sets the rate, another rate later is
/// `Invalid`.
pub fn Peaks::push(
  self : Peaks,
  samples : ArrayView[Float],
  channels~ : Int32,
  rate~ : Int32,
) -> Result[Unit, Failure] {
  guard channels > 0 && samples.length() % channels == 0 else {
    return Err(Invalid)
  }
  self.add(samples.length() / channels, rate, channels, i => samples[i])
}

///|
fn Peaks::add(
  self : Peaks,
  count : Int32,
  rate : Int32,
  channels : Int32,
  sample : (Int32) -> Float,
) -> Result[Unit, Failure] {
  guard rate > 0 && (self.rate == 0 || self.rate == rate) else {
    return Err(Invalid)
  }
  self.rate = rate
  guard count > 0 else { return Ok(()) }
  let start = self.frames.peek()
  let base = self.levels[0]
  let mut first = (start / peak_block.to_int64()).to_int()
  let within = (start % peak_block.to_int64()).to_int()
  for i in 0..<count {
    let at = (within + i) / peak_block * 2 + first * 2
    for c in 0..<channels {
      let v = sample(i * channels + c)
      let v : Float = if v.is_nan() || v.is_inf() { 0 } else { v }
      if at == base.length() {
        base.push(v)
        base.push(v)
      } else if v < base[at] {
        base[at] = v
      } else if v > base[at + 1] {
        base[at + 1] = v
      }
    }
  }
  for level in 1..<peak_levels {
    let from = self.levels[level - 1]
    let to = self.levels[level]
    first = first / 4
    to.truncate(first * 2)
    for at = first * 8; at < from.length(); at = at + 8 {
      let mut low = from[at]
      let mut high = from[at + 1]
      for i = at + 2; i < (at + 8).min(from.length()); i = i + 2 {
        low = low.min(from[i])
        high = high.max(from[i + 1])
      }
      to.push(low)
      to.push(high)
    }
  }
  self.frames.set(start + count.to_int64())
  Ok(())
}

///|
/// Takes one block of a decoder: `Ok(true)` when there may be more, `Ok(false)`
/// at the end, `Err(NotReady)` to ask again in a later turn.
pub fn Peaks::read(self : Peaks, job : PcmJob) -> Result[Bool, Failure] {
  match job.poll() {
    Ok(Some(p)) =>
      self
      .add(p.frames, p.rate, p.channels, i => {
        let v = short(p.bytes, i * 2)
        Float::from_int(if v >= 32768 { v - 65536 } else { v }) / 32768
      })
      .map(_ => true)
    Ok(None) => Ok(false)
    Err(e) => Err(e)
  }
}

///|
/// Adds a long buffer piece by piece, one in each turn, until all is in or
/// `sc` is disposed. Do not change `samples` before `seconds` says so.
pub fn Peaks::build(
  self : Peaks,
  sc : @signal.Scope,
  driver : @signal.SceneDriver,
  samples : ArrayView[Float],
  channels~ : Int32,
  rate~ : Int32,
) -> Result[Unit, Failure] {
  let mut at = 0
  let next = () => {
    let end = (at + 262144 * channels).min(samples.length())
    let done = self.push(samples[at:end], channels~, rate~)
    at = end
    done
  }
  guard channels > 0 && channels <= 8 && samples.length() % channels == 0 else {
    return Err(Invalid)
  }
  let first = next()
  if first is Ok(_) && at < samples.length() {
    let work = sc.child()
    let timer = Ref(None)
    let step = () => {
      if next() is Ok(_) && at < samples.length() && timer.val is Some(t) {
        (t : @signal.Timer).start(0)
      } else {
        work.dispose()
      }
    }
    let t = driver.timer(work, step)
    timer.val = Some(t)
    t.start(0)
  }
  first
}

///|
/// How much is in so far. Tracked: a view that reads it draws again as more
/// comes.
pub fn Peaks::seconds(self : Peaks) -> Double {
  let frames = self.frames.get()
  if self.rate > 0 {
    frames.to_double() / self.rate.to_double()
  } else {
    0
  }
}

///|
/// The lowest and highest sample between two times in seconds, to the block, or
/// `None` where there are none.
pub fn Peaks::range(
  self : Peaks,
  from : Double,
  to : Double,
) -> (Float, Float)? {
  let seconds = self.seconds()
  guard to >= from && to >= 0 && from < seconds && seconds > 0 else {
    return None
  }
  let per = self.rate.to_double() / peak_block.to_double()
  let blocks = self.levels[0].length() / 2
  let mut at = (from.max(0) * per).to_int().min(blocks - 1)
  let end = (to.min(seconds) * per)
    .ceil()
    .to_int()
    .clamp(min=at + 1, max=blocks)
  let mut low = self.levels[0][at * 2]
  let mut high = self.levels[0][at * 2 + 1]
  while at < end {
    let mut level = 0
    let mut size = 1
    while level + 1 < peak_levels &&
          at % (size * 4) == 0 &&
          at + size * 4 <= end {
      level += 1
      size *= 4
    }
    let i = at / size * 2
    low = low.min(self.levels[level][i])
    high = high.max(self.levels[level][i + 1])
    at += size
  }
  Some((low, high))
}
