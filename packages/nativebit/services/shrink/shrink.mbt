///|
/// The file to write. The quality of a JPEG goes from 1 to 100; what the
/// picture lets through becomes white in it.
#derive(Eq, Debug)
pub(all) enum Encoding {
  Jpeg(Int32)
  Png
}

///|
/// What a host gets. `quality` is 0 for a PNG. `mime` is empty for a file whose
/// size the header reader could not tell: a host that cannot ask its decoder
/// before the pixels are there answers `UnknownFormat` then.
pub struct Request {
  bytes : Bytes
  mime : String
  max_side : Int32
  quality : Int32
  max_pixels : Int64
}

///|
#derive(Eq)
pub struct Picture {
  bytes : Bytes
  width_px : Int32
  height_px : Int32
}

///|
pub type Answer = (Result[Bytes, @engine.ImageError]) -> Unit

///|
/// Decodes, turns upright, scales, converts to sRGB and encodes, all off the UI
/// thread. The answer comes once on the UI thread, also after the cancel
/// function that comes back was called, when the worker is through. A host
/// without a decoder for the file says `UnknownFormat`.
pub type Start = (Request, Answer) -> () -> Unit

///|
priv struct Job {
  request : Request
  mut live : Bool
  mut cancel : () -> Unit
  mut done : Answer
}

///|
/// One picture at a time: a large photo takes hundreds of megabytes.
struct Port {
  start : Start
  /// Made anew for every change: `remove` would keep the last job, and with it
  /// its file and callback.
  mut queue : Array[Job]
  mut busy : Bool
}

///|
pub fn Port::new(start : Start) -> Port {
  { start, queue: [], busy: false, }
}

///|
/// Lets go of what the job held.
fn Job::end(self : Job) -> Unit {
  self.live = false
  self.cancel = () => ()
  self.done = _ => ()
}

///|
fn Port::next(self : Port) -> Unit {
  while !self.busy && !self.queue.is_empty() {
    let job = self.queue[0]
    self.queue = self.queue[1:].to_owned()
    if job.live {
      self.busy = true
      let mut open = true
      let mut started = false
      let cancel = (self.start)(job.request, answer => {
        if open {
          open = false
          self.busy = false
          let done = job.done
          job.end()
          done(answer)
          // An answer within `start` leaves the rest to the loop.
          if started {
            self.next()
          }
        }
      })
      started = true
      if open {
        job.cancel = cancel
      }
    }
  }
}

///|
/// Makes a file with a smaller picture: upright, no side over `max_side`, never
/// larger than it was, and without the place, the camera or any other note of
/// the original. The answer comes in this or a later turn, and not at all once
/// `scope` is gone or the function that comes back was called.
///
/// A picture of more than `max_pixels` is refused before memory is taken for
/// it. Of an animation only the first frame is kept. `UnknownFormat` is also
/// the answer to a HEIC where the system has no decoder for it.
pub fn Port::shrink(
  self : Port,
  scope : @signal.Scope,
  bytes : Bytes,
  done : (Result[Picture, @engine.ImageError]) -> Unit,
  max_side~ : Int32,
  encoding~ : Encoding = Jpeg(85),
  max_pixels~ : Int64 = @engine.image_max_pixels,
) -> () -> Unit {
  guard !scope.is_disposed() else { return () => () }
  // Four bytes to a pixel stay below the largest buffer of every host.
  let max_pixels = max_pixels.clamp(min=0L, max=268435456L)
  let mut format : @engine.ImageFormat? = None
  let heif = @engine.read_heif_size(bytes)
  let mime = match heif {
    Some((w, h)) => {
      if w.to_int64() * h.to_int64() > max_pixels {
        done(Err(TooLarge(w, h)))
        return () => ()
      }
      "image/heic"
    }
    None => {
      let header = Ok(@engine.read_image_header(bytes, max_pixels~)) catch {
        error => Err(error)
      }
      match header {
        Ok(header) => {
          format = Some(header.format)
          match header.format {
            Png => "image/png"
            Jpeg => "image/jpeg"
            Webp => "image/webp"
            Gif => "image/gif"
            Avif => "image/avif"
            Jxl => "image/jxl"
            Svg => {
              done(Err(Unsupported(Svg)))
              return () => ()
            }
          }
        }
        // Perhaps a TIFF or a BMP: the host knows more formats.
        Err(UnknownFormat) if !bytes.is_empty() => ""
        Err(error) => {
          done(Err(error))
          return () => ()
        }
      }
    }
  }
  let request = {
    bytes,
    mime,
    max_side: max_side.max(1),
    quality: match encoding {
      Jpeg(quality) => quality.clamp(min=1, max=100)
      Png => 0
    },
    max_pixels,
  }
  let work = scope.child()
  let job : Job = {
    request,
    live: true,
    cancel: () => (),
    done: answer => {
      work.dispose()
      done(
        match answer {
          Ok(file) => Ok(picture(file)) catch { error => Err(error) }
          Err(UnknownFormat) if format is Some(format) =>
            Err(Unsupported(format))
          Err(Corrupt) if mime == "" => Err(UnknownFormat)
          Err(error) => Err(error)
        },
      )
    },
  }
  work.on_cleanup(() => {
    if job.live {
      let cancel = job.cancel
      job.end()
      self.queue = self.queue.filter(other => other.live)
      cancel()
    }
  })
  self.queue.push(job)
  self.next()
  () => work.dispose()
}

///|
fn picture(file : Bytes) -> Picture raise @engine.ImageError {
  let bytes = bare(file)
  let header = @engine.read_image_header(bytes, max_pixels=268435456L)
  { bytes, width_px: header.width_px, height_px: header.height_px, }
}

///|
/// The file without what its encoder wrote around the picture. The pixels are
/// sRGB, which is what a file without a color profile means.
fn bare(file : Bytes) -> Bytes {
  let out = @buffer.Buffer(capacity=file.length())
  let len = file.length()
  let be16 = fn(at : Int32) { (file[at].to_int() << 8) | file[at + 1].to_int() }
  if len > 8 && file[0] == b'\x89' {
    out.write_bytesview(file[:8])
    let mut at = 8
    while len - at >= 12 {
      let size = (be16(at) << 16) | be16(at + 2)
      guard size >= 0 && size <= len - at - 12 else { return file }
      let end = at + size + 12
      let tag = file[at + 4:at + 8]
      // Critical chunks have a capital first.
      if tag[0] is (b'A'..<=b'Z') || tag == b"tRNS"[:] {
        out.write_bytesview(file[at:end])
      }
      at = end
    }
    return out.to_bytes()
  }
  guard len > 4 && file[0] == b'\xff' && file[1] == b'\xd8' else { return file }
  out.write_bytesview(file[:2])
  let mut at = 2
  while len - at >= 4 && file[at] == b'\xff' {
    let mark = file[at + 1].to_int()
    let end = at + 2 + be16(at + 2)
    if mark == 0xDA || end > len {
      break
    }
    // JFIF and the note of Adobe say how to read the colors.
    if !(mark is (0xE1..<=0xED | 0xEF | 0xFE)) {
      out.write_bytesview(file[at:end])
    }
    at = end
  }
  out.write_bytesview(file[at:])
  out.to_bytes()
}
