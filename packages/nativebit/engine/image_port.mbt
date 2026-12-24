///|
/// Image files: what a header says before anything is decoded, and the port
/// that decodes off the UI thread with the platform's own codecs.

///|
#derive(Eq, Debug)
pub(all) enum ImageFormat {
  Png
  Jpeg
  Webp
  Gif
  Avif
  Jxl
  Svg
}

///|
/// Why an image cannot be shown.
#derive(Eq, Debug)
pub(all) suberror ImageError {
  /// The bytes start like none of the formats.
  UnknownFormat
  /// The platform has no decoder for this format.
  Unsupported(ImageFormat)
  /// `(width, height)` of the file is over the pixel limit. Nothing was decoded.
  TooLarge(Int32, Int32)
  /// An SVG that asks for more work or memory than one file may. The text says of what.
  TooComplex(String)
  Corrupt
  OutOfMemory
  /// The window has no decoder, or no surfaces to show the picture on.
  Unavailable
  /// The loader answered with this message instead of bytes, or no bytes were
  /// ever given for the key. Also an SVG in a window that draws none, with what to do about it.
  NotLoaded(String)
}

///|
/// What an image file says about itself. `width_px` and `height_px` are as
/// stored, before an EXIF orientation turns them.
#derive(Eq, Debug)
pub(all) struct ImageHeader {
  format : ImageFormat
  width_px : Int32
  height_px : Int32
  /// The EXIF orientation, 1 to 8. `0` when the file carries metadata that only
  /// the decoder reads, so that the picture may turn out sideways.
  orientation : Int32
  /// How long each frame of an animation shows, in milliseconds; one entry
  /// for a still image.
  delays_ms : Array[Int32]
  /// How many times the animation plays, `0` for forever.
  plays : Int32
}

///|
/// The size the picture is shown at, or `None` when only the decoder can tell.
pub fn ImageHeader::upright_size(self : ImageHeader) -> (Int32, Int32)? {
  if self.format is Svg ||
    (self.orientation == 0 && self.width_px != self.height_px) {
    None
  } else if self.orientation >= 5 {
    Some((self.height_px, self.width_px))
  } else {
    Some((self.width_px, self.height_px))
  }
}

///|
/// The most pixels a file may have by default: 64 Mi, above any phone camera.
pub let image_max_pixels : Int64 = 67_108_864L

///|
fn be16(b : Bytes, at : Int32) -> Int32 {
  (b[at].to_int() << 8) | b[at + 1].to_int()
}

///|
fn le16(b : Bytes, at : Int32) -> Int32 {
  b[at].to_int() | (b[at + 1].to_int() << 8)
}

///|
fn has_tag(b : Bytes, at : Int32, tag : Bytes) -> Bool {
  guard b.length() >= at + tag.length() else { return false }
  for i in 0..<tag.length() {
    if b[at + i] != tag[i] {
      return false
    }
  }
  true
}

///|
/// Reads the size of a raster file and the frame times of GIF, APNG and WebP,
/// without decoding a pixel. Raises `UnknownFormat`, `Corrupt`, or `TooLarge`
/// for a file of more than `max_pixels`, so that a small file that unpacks
/// into gigabytes is refused before any decoder allocates for it. An SVG gets the size 0: only
/// the one who draws it reads that.
pub fn read_image_header(
  bytes : Bytes,
  max_pixels~ : Int64 = image_max_pixels,
) -> ImageHeader raise ImageError {
  let header = if has_tag(bytes, 0, b"\x89PNG\x0d\x0a\x1a\x0a") {
    png_header(bytes)
  } else if has_tag(bytes, 0, b"\xff\xd8\xff") {
    jpeg_header(bytes)
  } else if has_tag(bytes, 0, b"GIF87a") || has_tag(bytes, 0, b"GIF89a") {
    gif_header(bytes)
  } else if has_tag(bytes, 0, b"RIFF") && has_tag(bytes, 8, b"WEBP") {
    webp_header(bytes)
  } else if has_tag(bytes, 0, b"\xff\x0a") {
    jxl_size(bytes, 0, bytes.length())
  } else if has_tag(bytes, 4, b"JXL \r\n\x87\n") || avif_brand(bytes) {
    boxes(bytes, 0, bytes.length(), 0)
  } else if is_svg(bytes) {
    return still(Svg, 0, 0, 0)
  } else {
    raise UnknownFormat
  }
  guard header.width_px > 0 && header.height_px > 0 else { raise Corrupt }
  guard header.width_px.to_int64() * header.height_px.to_int64() <= max_pixels else {
    raise TooLarge(header.width_px, header.height_px)
  }
  header
}

///|
/// Whether an `svg` element is near the start of a text that begins like XML.
fn is_svg(b : Bytes) -> Bool {
  let mut at = if has_tag(b, 0, b"\xef\xbb\xbf") { 3 } else { 0 }
  while at < b.length() && b[at] is (b' ' | b'\t' | b'\r' | b'\n') {
    at = at + 1
  }
  guard at < b.length() && b[at] == b'<' else { return false }
  // Where a name began that may be the prefix of an `svg`.
  let mut name = false
  for i in at..<b.length().min(at + 4096) {
    if (b[i] == b'<' || (name && b[i] == b':')) && has_tag(b, i + 1, b"svg") {
      return true
    }
    if b[i] == b'<' {
      if has_tag(b, i, b"<!DOCTYPE svg") {
        return true
      }
      name = true
    } else if b[i] <= b' ' || b[i] is (b'>' | b'/' | b'!' | b'?' | b':') {
      name = false
    }
  }
  false
}

///|
fn still(
  format : ImageFormat,
  width_px : Int32,
  height_px : Int32,
  orientation : Int32,
) -> ImageHeader {
  { format, width_px, height_px, orientation, delays_ms: [0], plays: 1, }
}

///|
/// The orientation in the TIFF block at `from`: `1` when it names none, `0`
/// when it cannot be read.
fn exif_orientation(b : Bytes, from : Int32, end : Int32) -> Int32 {
  guard end <= b.length() && from + 8 <= end else { return 0 }
  let big = has_tag(b, from, b"MM\x00\x2a")
  guard big || has_tag(b, from, b"II\x2a\x00") else { return 0 }
  let u16 = fn(at : Int32) { if big { be16(b, at) } else { le16(b, at) } }
  let (hi, lo) = if big { (4, 6) } else { (6, 4) }
  guard u16(from + hi) == 0 else { return 0 }
  let dir = from + u16(from + lo)
  guard dir + 2 <= end else { return 0 }
  for i in 0..<u16(dir) {
    let entry = dir + 2 + i * 12
    guard entry + 12 <= end else { return 0 }
    if u16(entry) == 0x112 {
      let turn = u16(entry + 8)
      return if turn >= 1 && turn <= 8 { turn } else { 1 }
    }
  }
  1
}

///|
fn png_header(b : Bytes) -> ImageHeader raise ImageError {
  guard b.length() >= 24 &&
    has_tag(b, 12, b"IHDR") &&
    b[16].to_int() < 0x80 &&
    b[20].to_int() < 0x80 else {
    raise Corrupt
  }
  let mut turn = 1
  let mut at = 33
  let mut animated = false
  let mut data = false
  while at + 8 <= b.length() && b[at].to_int() < 0x80 {
    if has_tag(b, at + 4, b"acTL") {
      animated = true
    } else if has_tag(b, at + 4, b"IDAT") {
      data = true
    } else if has_tag(b, at + 4, b"IEND") {
      if animated {
        guard data && b.length() - at >= 12 && be32(b, at) == 0 else {
          raise Corrupt
        }
        // Only ancillary animation chunks may fail. The decoder validates the default PNG.
        let fallback = still(Png, be32(b, 16), be32(b, 20), 0)
        return animation(b, fallback) catch { _ => fallback }
      }
      break
    }
    if has_tag(b, at + 4, b"eXIf") {
      turn = 0
    }
    let next = at.to_int64() +
      12L +
      ((be16(b, at) << 16) | be16(b, at + 2)).to_int64()
    guard next < b.length().to_int64() else { break }
    at = next.to_int()
  }
  guard !animated else { raise Corrupt }
  still(
    Png,
    (be16(b, 16) << 16) | be16(b, 18),
    (be16(b, 20) << 16) | be16(b, 22),
    turn,
  )
}

///|
/// Walks the segments to the frame header; what comes before may be metadata
/// with thumbnails of its own.
fn jpeg_header(b : Bytes) -> ImageHeader raise ImageError {
  let mut turn = 1
  let mut at = 2
  while at + 4 <= b.length() {
    guard b[at] == b'\xff' else { raise Corrupt }
    let marker = b[at + 1].to_int()
    if marker == 0xFF {
      at = at + 1
      continue
    }
    if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8) {
      at = at + 2
      continue
    }
    let len = be16(b, at + 2)
    guard len >= 2 && !(marker is (0xD9 | 0xDA)) else { raise Corrupt }
    // SOF0–SOF15, less DHT, JPG and DAC, which share the range.
    if marker >= 0xC0 && marker <= 0xCF && !(marker is (0xC4 | 0xC8 | 0xCC)) {
      guard len >= 7 && at + 9 <= b.length() else { raise Corrupt }
      return still(Jpeg, be16(b, at + 7), be16(b, at + 5), turn)
    }
    if marker == 0xE1 && has_tag(b, at + 4, b"Exif\x00\x00") {
      turn = exif_orientation(b, at + 10, at + 2 + len)
    }
    at = at + 2 + len
  }
  raise Corrupt
}

///|
fn webp_header(b : Bytes) -> ImageHeader raise ImageError {
  guard b.length() >= 30 else { raise Corrupt }
  if has_tag(b, 12, b"VP8X") {
    let w = le16(b, 24) | (b[26].to_int() << 16)
    let h = le16(b, 27) | (b[29].to_int() << 16)
    let has_exif = (b[20].to_int() & 0x08) != 0
    let header = still(Webp, w + 1, h + 1, if has_exif { 0 } else { 1 })
    if (b[20].to_int() & 2) != 0 {
      animation(b, header)
    } else {
      header
    }
  } else if has_tag(b, 12, b"VP8L") && b[20] == b'\x2f' {
    let bits = le16(b, 21).reinterpret_as_uint() |
      (le16(b, 23).reinterpret_as_uint() << 16)
    still(
      Webp,
      (bits & 0x3FFFU).reinterpret_as_int() + 1,
      ((bits >> 14) & 0x3FFFU).reinterpret_as_int() + 1,
      1,
    )
  } else if has_tag(b, 12, b"VP8 ") && has_tag(b, 23, b"\x9d\x01\x2a") {
    still(Webp, le16(b, 26) & 0x3FFF, le16(b, 28) & 0x3FFF, 1)
  } else {
    raise Corrupt
  }
}

///|
/// The size and every frame's delay. A file cut short keeps the frames it has.
fn gif_header(b : Bytes) -> ImageHeader raise ImageError {
  let len = b.length()
  guard len >= 13 else { raise Corrupt }
  let table = fn(flags : Int32) {
    if (flags & 0x80) != 0 {
      3 << ((flags & 7) + 1)
    } else {
      0
    }
  }
  // Past a run of sub-blocks, or the end of a file that stops inside one.
  let skip = fn(from : Int32) {
    let mut at = from
    while at < len && b[at] != b'\x00' {
      at = at + 1 + b[at].to_int()
    }
    at + 1
  }
  let delays : Array[Int32] = []
  let mut plays = 1
  let mut delay = 0
  let mut at = 13 + table(b[10].to_int())
  while at < len {
    match b[at] {
      b'\x21' => {
        if at + 7 < len && b[at + 1] == b'\xf9' {
          delay = le16(b, at + 4) * 10
        } else if has_tag(b, at + 1, b"\xff\x0bNETSCAPE2.0\x03\x01") &&
          at + 18 < len {
          let n = le16(b, at + 16)
          plays = if n == 0 { 0 } else { n + 1 }
        }
        at = skip(at + 2)
      }
      b'\x2c' => {
        guard at + 10 < len else { break }
        // Browsers show a frame of no or 10 ms delay for 100 ms.
        delays.push(if delay <= 10 { 100 } else { delay })
        delay = 0
        at = skip(at + 11 + table(b[at + 9].to_int()))
      }
      _ => break
    }
  }
  guard !delays.is_empty() else { raise Corrupt }
  {
    format: Gif,
    width_px: le16(b, 6),
    height_px: le16(b, 8),
    orientation: 1,
    delays_ms: delays,
    plays: if delays.length() == 1 {
      1
    } else {
      plays
    },
  }
}

///|
/// The size `width` by `height` is decoded at so that neither side is over
/// `max_side`, its shape kept. Never larger than it is.
pub fn fit_image_size(
  width : Int32,
  height : Int32,
  max_side : Int32,
) -> (Int32, Int32) {
  let longest = width.max(height)
  guard max_side > 0 && longest > max_side else { return (width, height) }
  let scaled = fn(side : Int32) {
    ((side.to_int64() * max_side.to_int64() + longest.to_int64() / 2L) /
    longest.to_int64())
    .to_int()
    .max(1)
  }
  (scaled(width), scaled(height))
}

///|
/// How far a decode has come.
#derive(Eq, Debug)
pub(all) enum ImagePoll {
  Pending
  /// The picture's `(width, height)`: upright, and within the asked size.
  /// `full` is the upright size of the whole picture, before it was scaled down.
  Ready(Int32, Int32, full~ : (Int32, Int32))
  Failed(ImageError)
}

///|
/// Decodes image files off the UI thread. Every call is made on the UI thread;
/// the host wakes the window's loop when a decode finishes.
///
/// `open` takes a copy of the file, so the caller may drop its bytes, and
/// answers a ticket until `close`. A ticket decodes one frame at a time and
/// keeps the last one until the next `decode`.
pub(open) trait ImagePort {
  /// A ticket above `0`, or `0` when the file cannot be taken. The caller has
  /// checked the header (`read_image_header`).
  fn open(Self, Bytes, ImageFormat) -> Int32
  /// Starts decoding frame `frame` of the file, turned upright as its EXIF
  /// orientation says, scaled down so that neither side is over `max_side`.
  fn decode(Self, Int32, frame~ : Int32, max_side~ : Int32) -> Unit
  fn poll(Self, Int32) -> ImagePoll
  /// A copy of the finished picture, or the only one: ask once. `None` when there is none.
  fn pixels(Self, Int32) -> PixelBuffer?
  /// Writes the finished picture into `surface`, which has its size, without a
  /// copy in between. `false` when the host cannot; `pixels` is used then.
  fn place(Self, Int32, SurfaceRef) -> Bool = _
  /// Whether the port draws SVG files. It does so at any size: `max_side` is then the longest side
  /// of the picture, and 0 asks for the size of the whole picture only, answered as
  /// `Ready(0, 0, full~)`.
  fn draws_svg(Self) -> Bool = _
  /// Works on the SVG files that are pending for about so many milliseconds, on a host that draws
  /// them on the UI thread.
  fn work(Self, Int32) -> Unit = _
  /// About the memory of what an open ticket keeps of an SVG, for the next size.
  fn kept_bytes(Self, Int32) -> Int64 = _
  /// Tells whether what an open ticket drew of an SVG is out of date, because it has text and the
  /// fonts changed. The answer can be asked again after `close`.
  fn outdated(Self, Int32) -> () -> Bool = _
  /// Ends the ticket, cancelling what it decodes.
  fn close(Self, Int32) -> Unit
  /// Wakes the window in `ms`, on a host whose loop does not wait for the
  /// driver's own deadlines.
  fn wake_after(Self, Int32) -> Unit = _
}

///|
impl ImagePort with fn place(_, _, _) {
  false
}

///|
impl ImagePort with fn wake_after(_, _) {
  ()
}

///|
impl ImagePort with fn draws_svg(_) {
  false
}

///|
impl ImagePort with fn work(_, _) {
  ()
}

///|
impl ImagePort with fn kept_bytes(_, _) {
  0L
}

///|
impl ImagePort with fn outdated(_, _) {
  () => false
}

///|
priv struct MockDecode {
  width : Int32
  height : Int32
  mut frame : Int32
  mut size : (Int32, Int32)
  mut state : ImagePoll
}

///|
/// An `ImagePort` for headless runs and tests: it decodes nothing, and answers
/// a picture of the header's size in one color per frame. Decodes finish at
/// once, or on `finish` after `hold`.
struct MockImagePort {
  tickets : Map[Int32, MockDecode]
  mut next : Int32
  mut held : Bool
  mut fails : ImageError?
  mut decodes : Int32
}

///|
pub fn MockImagePort::new() -> MockImagePort {
  { tickets: Map([]), next: 1, held: false, fails: None, decodes: 0, }
}

///|
/// Leaves decodes started from now on pending until `finish`.
pub fn MockImagePort::hold(self : MockImagePort) -> Unit {
  self.held = true
}

///|
/// Finishes every pending decode.
pub fn MockImagePort::finish(self : MockImagePort) -> Unit {
  self.held = false
  for _, t in self.tickets {
    if t.state is Pending {
      self.complete(t)
    }
  }
}

///|
/// Decodes finished from now on fail with `error`; `None` lets them succeed.
pub fn MockImagePort::fail_with(
  self : MockImagePort,
  error : ImageError?,
) -> Unit {
  self.fails = error
}

///|
/// Tickets opened and not closed.
pub fn MockImagePort::open_count(self : MockImagePort) -> Int32 {
  self.tickets.length()
}

///|
pub fn MockImagePort::decode_count(self : MockImagePort) -> Int32 {
  self.decodes
}

///|
fn MockImagePort::complete(self : MockImagePort, t : MockDecode) -> Unit {
  t.state = match self.fails {
    Some(e) => Failed(e)
    None => Ready(t.size.0, t.size.1, full=(t.width, t.height))
  }
}

///|
pub impl ImagePort for MockImagePort with fn open(self, bytes, _) {
  let header = read_image_header(bytes) catch { _ => return 0 }
  let (width, height) = header
    .upright_size()
    .unwrap_or((header.width_px, header.height_px))
  let ticket = self.next
  self.next = self.next + 1
  self.tickets[ticket] = {
    width,
    height,
    frame: 0,
    size: (0, 0),
    state: Pending,
  }
  ticket
}

///|
pub impl ImagePort for MockImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  guard self.tickets.get(ticket) is Some(t) else { return }
  self.decodes = self.decodes + 1
  t.frame = frame
  t.size = fit_image_size(t.width, t.height, max_side)
  t.state = Pending
  if !self.held {
    self.complete(t)
  }
}

///|
pub impl ImagePort for MockImagePort with fn poll(self, ticket) {
  match self.tickets.get(ticket) {
    Some(t) => t.state
    None => Failed(Unavailable)
  }
}

///|
/// Opaque, with the frame number in the blue channel.
pub impl ImagePort for MockImagePort with fn pixels(self, ticket) {
  guard self.tickets.get(ticket) is Some({ state: Ready(w, h, ..), frame, .. }) &&
    PixelBuffer::new(w, h) is Some(out) else {
    return None
  }
  for i in 0..<(w * h) {
    out.pixels[i * 4] = frame.to_byte()
    out.pixels[i * 4 + 3] = b'\xff'
  }
  Some(out)
}

///|
pub impl ImagePort for MockImagePort with fn close(self, ticket) {
  self.tickets.remove(ticket)
}
