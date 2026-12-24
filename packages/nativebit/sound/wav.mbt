///|
priv struct Wave {
  start : Int32
  frames : Int32
  channels : Int32
  hz : Int32
}

///|
fn short(b : Bytes, i : Int32) -> Int32 {
  b[i].to_int() | (b[i + 1].to_int() << 8)
}

///|
fn word(b : Bytes, i : Int32) -> Int32 {
  short(b, i) | (short(b, i + 2) << 16)
}

///|
/// Check chunk lengths by subtraction before trusting any offset or allocating PCM.
fn wave(b : Bytes) -> Result[Wave, Failure] {
  let n = b.length()
  guard n <= 1048576 else { return Err(Limit) }
  guard n >= 12 && word(b, 0) == 0x46464952 && word(b, 8) == 0x45564157 else {
    return Err(UnsupportedFormat)
  }
  guard word(b, 4) == n - 8 else { return Err(Invalid) }
  let mut fmt = 0
  let mut data = 0
  let mut size = 0
  let mut i = 12
  while i < n {
    guard n - i >= 8 else { return Err(Invalid) }
    let tag = word(b, i)
    let len = word(b, i + 4)
    i += 8
    guard len >= 0 && len <= n - i && len + (len & 1) <= n - i else {
      return Err(Invalid)
    }
    if tag == 0x20746d66 {
      guard fmt == 0 && len >= 16 else { return Err(Invalid) }
      fmt = i
    } else if tag == 0x61746164 {
      guard data == 0 else { return Err(Invalid) }
      data = i
      size = len
    }
    i += len + (len & 1)
  }
  guard fmt != 0 && size > 0 else { return Err(Invalid) }
  let channels = short(b, fmt + 2)
  let hz = word(b, fmt + 4)
  guard short(b, fmt) == 1 &&
    short(b, fmt + 14) == 16 &&
    channels is (1 | 2) &&
    hz >= 8000 &&
    hz <= 48000 else {
    return Err(UnsupportedFormat)
  }
  let stride = 2 * channels
  guard short(b, fmt + 12) == stride &&
    word(b, fmt + 8) == hz * stride &&
    size % stride == 0 else {
    return Err(Invalid)
  }
  let frames = size / stride
  guard frames <= 5 * hz else { return Err(Limit) }
  Ok({ start: data, frames, channels, hz, })
}
