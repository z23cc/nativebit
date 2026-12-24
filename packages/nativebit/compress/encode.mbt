///|
/// The PDF FlateDecode and PNG IDAT payload. No raw fallback bytes.
pub fn zlib(data : Bytes) -> Bytes {
  @zl.compress(data, strategy=Standard(level=6))
}

///|
/// Level 6 allows lazy matching and dynamic code trees.
pub fn Format::encoder(self : Format, max_output~ : Int32) -> Stream {
  let step : (BytesView, MutArrayView[Byte], @flate.DeflateAction) -> @flate.StepResult = match
    self {
    Deflate => {
      let e = @flate.IncrementalEncoder(level=6)
      (src, dst, a) => e.step(src, dst, action=a)
    }
    Gzip => {
      let e = @gz.Encoder(level=6)
      (src, dst, a) => e.step(src, dst, action=a)
    }
    Zlib => {
      let e = @zl.Encoder(level=6)
      (src, dst, a) => e.step(src, dst, action=a)
    }
  }
  stream(max_output, (s, d, last) => {
    Some(step(s, d, if last { Finish } else { Continue }))
  })
}

///|
pub fn Format::compress(
  self : Format,
  src : BytesView,
  max_output~ : Int32,
) -> Result[Bytes, Failure] {
  self.encoder(max_output~).all(src)
}
