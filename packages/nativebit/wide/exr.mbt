///|
/// The original data window and its display copy in working primaries.
pub struct Frame {
  image : @exr.Image
  pixels : Pixels
}

///|
/// Columns of RGB -> XYZ -> linear sRGB. Barycentric weights reproduce the source white.
fn primaries(c : FixedArray[Float]) -> FixedArray[Float] raise @exr.Failure {
  fn area(a : Int32, b : Int32, d : Int32) -> Float {
    (c[a] - c[d]) * (c[b + 1] - c[d + 1]) -
    (c[b] - c[d]) * (c[a + 1] - c[d + 1])
  }
  let det = area(0, 2, 4) * c[7]
  guard det != 0 && det.is_finite() else { raise @exr.Corrupt }
  let m = FixedArray::make(9, 0.0F)
  for i in 0..<3 {
    let j = i * 2
    let s = area((j + 2) % 6, (j + 4) % 6, 6) / det
    let x = c[j] * s
    let y = c[j + 1] * s
    let z = s - x - y
    m[3 * i] = x * 3.24097 - y * 1.537383 - z * 0.498611
    m[3 * i + 1] = y * 1.875968 - x * 0.969244 + z * 0.041555
    m[3 * i + 2] = z * 1.056972 + x * 0.05563 - y * 0.203977
  }
  guard m.iter().all(x => x.is_finite()) else { raise @exr.Corrupt }
  m
}

///|
/// Run between input and paint. Supply a monotonic microsecond clock for a
/// time limit as well as the per-turn work limit. Disposal cancels the job.
pub fn load_exr(
  d : @signal.SceneDriver,
  sc : @signal.Scope,
  bytes : Bytes,
  done : (Result[Frame, @exr.Failure]) -> Unit,
  now_us? : () -> Double,
) -> Unit {
  let mut decoder : @exr.Decoder? = None
  let mut frame : Frame? = None
  let mut matrix : FixedArray[Float]? = None
  let mut at = 0
  fn slice(budget : Int32) -> Frame? raise @exr.Failure {
    let start = now_us.map(f => f()).unwrap_or(0)
    let limit = () => now_us is Some(clock) && clock() - start >= 1500
    if frame is None {
      if decoder is None {
        decoder = Some(@exr.Decoder::new(bytes))
      }
      guard decoder.unwrap().step(budget=budget * 8, yield_now=limit)
        is Some(image) else {
        return None
      }
      if image.chromaticities is Some(c) {
        matrix = Some(primaries(c))
      }
      guard Pixels::new(image.width, image.height) is Some(pixels) else {
        raise @exr.Limit
      }
      frame = Some({ image, pixels, })
      decoder = None
      return None
    }
    let f = frame.unwrap()
    let p = f.image
    let words = f.pixels.data
    for _ in 0..<(budget * 4) {
      let end = (at + 4096).min(words.length())
      while at < end {
        let (r, g, b, a) = p
          .pixel(p.x + at / 4 % p.width, p.y + at / 4 / p.width)
          .unwrap()
        if matrix is Some(m) {
          for k in 0..<3 {
            words[at + k] = half(r * m[k] + g * m[k + 3] + b * m[k + 6])
          }
        } else {
          words[at] = half(r)
          words[at + 1] = half(g)
          words[at + 2] = half(b)
        }
        words[at + 3] = half(a.clamp(min=0, max=1))
        at += 4
      }
      if at == words.length() {
        return Some(f)
      }
      if limit() {
        break
      }
    }
    None
  }
  d.picture_job(
    sc,
    budget => {
      let res = slice(budget) catch { err => return Some(Err(err)) }
      res.map(f => Ok(f))
    },
    done,
    () => {
      if decoder is Some(job) {
        job.cancel()
      }
      decoder = None
      frame = None
    },
  )
}
