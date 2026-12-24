///|
/// The codec lends one block until read, never queues the entire desktop clip.
struct PcmSource {
  info : (Int32) -> Int64
  read : (Int32) -> Bytes
}

///|
/// Host protocol: op 0 returns frames, 0 pending, -1 unsupported, -2 limit,
/// -3 invalid, -4 end. Ops 1..3 are rate, channels and estimated total, 4 closes.
pub fn PcmSource::new(
  info : (Int32) -> Int64,
  read : (Int32) -> Bytes,
) -> PcmSource {
  { info, read, }
}

///|
pub struct Pcm {
  frames : Int32
  rate : Int32
  channels : Int32
  total_frames : Int64?
  bytes : Bytes
}

///|
pub fn Pcm::sample(self : Pcm, frame : Int32, channel : Int32) -> Int32? {
  guard frame >= 0 &&
    frame < self.frames &&
    channel >= 0 &&
    channel < self.channels else {
    return None
  }
  let v = short(self.bytes, (frame * self.channels + channel) * 2)
  Some(if v >= 32768 { v - 65536 } else { v })
}

///|
struct PcmJob {
  owner : @signal.Scope
  source : PcmSource
}

///|
/// Opens an independent decoder. No Audio or output device is needed.
pub fn Port::decode_pcm(
  self : Port,
  scope : @signal.Scope,
  data : Bytes,
) -> Result[PcmJob, Failure] {
  guard !scope.is_disposed() else { return Err(Closed) }
  guard data.length() >= 4 else { return Err(Invalid) }
  guard data.length() <= self.max_bytes else { return Err(Limit) }
  guard self.decoder is Some(open) && open(data) is Some(source) else {
    return Err(Unsupported)
  }
  let owner = scope.child()
  owner.on_cleanup(() => (source.info)(4) |> ignore)
  Ok({ owner, source, })
}

///|
pub fn PcmJob::cancel(self : PcmJob) -> Unit {
  self.owner.dispose()
}

///|
/// NotReady retries on a later turn. End and errors release the worker.
pub fn PcmJob::poll(self : PcmJob) -> Result[Pcm?, Failure] {
  guard !self.owner.is_disposed() else { return Err(Closed) }
  let info = self.source.info
  let n = info(0)
  if n == 0 {
    return Err(NotReady)
  }
  if n < 0 || n > 16384 {
    self.cancel()
    return match n {
      -4L => Ok(None)
      -1L => Err(UnsupportedFormat)
      -2L => Err(Limit)
      _ => Err(Invalid)
    }
  }
  let frames = n.to_int()
  let rate = info(1).to_int()
  let channels = info(2).to_int()
  let total = info(3)
  guard rate > 0 && channels >= 1 && channels <= 8 else {
    self.cancel()
    return Err(Invalid)
  }
  let size = frames * channels * 2
  let bytes = (self.source.read)(size)
  guard bytes.length() == size else {
    self.cancel()
    return Err(Invalid)
  }
  Ok(
    Some({
      frames,
      rate,
      channels,
      bytes,
      total_frames: if total > 0 {
        Some(total)
      } else {
        None
      },
    }),
  )
}
