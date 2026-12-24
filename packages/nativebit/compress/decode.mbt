///|
#derive(Eq, @debug.Debug)
pub(all) enum Format {
  Deflate
  Zlib
  Gzip
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Failure {
  Corrupt
  Extra
  Limit
  Closed
  Truncated
}

///|
struct Stream {
  step : (BytesView, MutArrayView[Byte], Bool) -> @flate.StepResult?
  extra : () -> Bool
  scratch : FixedArray[Byte]
  mut remaining : Int32
  mut done : Bool
  mut closed : Bool
}

///|
fn stream(
  max_output : Int32,
  step : (BytesView, MutArrayView[Byte], Bool) -> @flate.StepResult?,
  extra~ : () -> Bool = () => false,
) -> Stream {
  {
    step,
    extra,
    scratch: FixedArray::make(32768, 0),
    remaining: max_output,
    done: false,
    closed: false,
  }
}

///|
/// Decode exactly one stream. Extra bytes, including a second gzip member, fail.
pub fn Format::decoder(self : Format, max_output~ : Int32) -> Stream {
  match self {
    Deflate => {
      let d = @flate.IncrementalDecoder()
      stream(max_output, (src, dst, _) => {
        Some(d.step(src, dst)) catch {
          _ => None
        }
      })
    }
    Zlib => {
      let d = @zl.Decoder()
      stream(
        max_output,
        (src, dst, _) => Some(d.step(src, dst)) catch { _ => None },
        extra=() => d.unused_input().length() > 0,
      )
    }
    Gzip => {
      let d = @gz.Decoder()
      stream(max_output, (src, dst, _) => {
        Some(d.step(src, dst)) catch {
          _ => None
        }
      })
    }
  }
}

///|
/// Pass finish=true on the last chunk, even when empty. Output is provisional
/// until that call succeeds. A final call or failure closes this stream.
pub fn Stream::push(
  self : Stream,
  input : BytesView,
  emit : (Bytes) -> Unit,
  finish~ : Bool = false,
) -> Result[Unit, Failure] {
  guard !self.closed else { return Err(Closed) }
  self.closed = true
  guard self.remaining >= 0 else { return Err(Limit) }
  let mut p = 0
  while !self.done {
    // Leave room to distinguish an exact fit followed by a trailer from overflow.
    let cap = self.remaining.min(self.scratch.length() - 1) + 1
    guard (self.step)(input[p:], self.scratch.mut_view(end=cap), finish)
      is Some(r) else {
      return Err(Corrupt)
    }
    if r.produced > self.remaining {
      return Err(Limit)
    }
    if r.produced > 0 {
      self.remaining -= r.produced
      emit(Bytes::from_array(self.scratch[:r.produced]))
    }
    p += r.consumed
    match r.status {
      Done => self.done = true
      NeedMoreInput if p == input.length() => break
      _ if r.produced + r.consumed == 0 => return Err(Corrupt)
      _ => ()
    }
  }
  if p != input.length() || (self.extra)() {
    return Err(Extra)
  }
  if finish && !self.done {
    return Err(Truncated)
  }
  self.closed = finish
  Ok(())
}

///|
fn Stream::all(self : Stream, src : BytesView) -> Result[Bytes, Failure] {
  let buf = @buffer.Buffer()
  self
  .push(src, v => buf.write_bytesview(v[:]), finish=true)
  .map(_ => buf.to_bytes())
}

///|
pub fn Format::decompress(
  self : Format,
  src : BytesView,
  max_output~ : Int32,
) -> Result[Bytes, Failure] {
  self.decoder(max_output~).all(src)
}
