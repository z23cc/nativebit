///|
/// Lets `Ui::image`, and every other image of this window, show SVG files. Call it once per window,
/// before or after the images are made. `false` when it was called before.
///
/// Text needs the outlines of the host. A window on macOS or Windows has them, and a page when its
/// entry is given `@web_core.web_outlines` (`docs/images.md`). Without them text is left out. PNG,
/// JPEG and other pictures inside of the SVG come from the decoder of the host. Nothing is loaded
/// from outside of the file, and one that asks for too much ends as `ImageError::TooComplex`.
///
/// An image that failed before the call stays so until `ImageCache::reload`.
pub fn install_svg(driver : @signal.SceneDriver) -> Bool {
  driver.wrap_images(host => {
    let port : SvgImagePort = {
      inner: host.images(),
      outlines: host.outlines(),
      driver,
      tickets: Map([]),
      next: FirstTicket,
    }
    port
  })
}

///|
/// Read an SVG with text in the fonts of the window. Without a window, or on a host that has no
/// outlines, `text` is listed in `unsupported`.
pub fn read_svg(
  driver : @signal.SceneDriver,
  source : String,
) -> @vector.Svg raise @vector.SvgError {
  let outlines = driver.surface_host().bind(host => host.outlines())
  @vector.parse_svg(source, glyphs?=outlines.map(o => glyphs_of(o, () => ())))
}

///|
fn glyphs_of(
  outlines : @signal.Outlines,
  asked : () -> Unit,
) -> (@vector.FontQuery) -> FixedArray[Double] {
  q => {
    asked()
    let (families, spans) = q.packed()
    outlines(q.text, families, spans, q.rtl)
  }
}

///|
/// The image port of a host with SVG added. All SVG files take turns: one is drawn at a time, in
/// pieces between the frames of the window.
priv struct SvgImagePort {
  inner : &@engine.ImagePort?
  outlines : @signal.Outlines?
  driver : @signal.SceneDriver
  tickets : Map[Int32, SvgTicket]
  mut next : Int32
}

///|
priv struct SvgTicket {
  bytes : Bytes
  /// Shared by all tickets that are open for one file.
  mut doc : SvgDoc?
  mut side : Int32
  mut state : @engine.ImagePoll
  mut bitmap : @vector.Bitmap?
  mut job : @vector.SvgJob?
}

///|
priv struct SvgDoc {
  svg : @vector.Svg
  /// Files inside of it that the host decodes, one after the other, and the ticket of the last one.
  waiting : Array[(@engine.ImageFormat, Array[@vector.SvgPicture])]
  mut ticket : Int32
  /// The bytes of the decoded ones.
  mut kept : Int64
  /// Whether it asked for fonts that have changed since.
  outdated : () -> Bool
}

///|
/// Pixels of all pictures inside of one SVG.
const PicturePixels = 16_000_000L

///|
/// Tickets of the host are far below these.
const FirstTicket = 0x40000000

///|
impl @engine.ImagePort for SvgImagePort with fn draws_svg(_) {
  true
}

///|
impl @engine.ImagePort for SvgImagePort with fn open(self, bytes, format) {
  if format is Svg {
    let ticket = self.next
    self.next += 1
    self.tickets[ticket] = {
      bytes,
      doc: None,
      side: 0,
      state: Pending,
      bitmap: None,
      job: None,
    }
    ticket
  } else {
    match self.inner {
      Some(inner) => inner.open(bytes, format)
      None => 0
    }
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn decode(
  self,
  ticket,
  frame~,
  max_side~,
) {
  if self.tickets.get(ticket) is Some(t) {
    t.side = max_side
    t.state = Pending
    t.bitmap = None
    t.job = None
  } else if self.inner is Some(inner) {
    inner.decode(ticket, frame~, max_side~)
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn poll(self, ticket) {
  match (self.tickets.get(ticket), self.inner) {
    (Some(t), _) => t.state
    (None, Some(inner)) => inner.poll(ticket)
    _ => Failed(Unavailable)
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn pixels(self, ticket) {
  match (self.tickets.get(ticket), self.inner) {
    (Some(t), _) => {
      guard t.bitmap is Some(b) else { return None }
      // The ticket may stay open for what else it keeps.
      t.bitmap = None
      @engine.PixelBuffer::from_pixels(
        b.width_px,
        b.height_px,
        b.stride,
        b.bytes,
      )
    }
    (None, Some(inner)) => inner.pixels(ticket)
    _ => None
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn place(self, ticket, surface) {
  !self.tickets.contains(ticket) &&
  self.inner is Some(inner) &&
  inner.place(ticket, surface)
}

///|
impl @engine.ImagePort for SvgImagePort with fn close(self, ticket) {
  guard self.tickets.get(ticket) is Some(t) else {
    if self.inner is Some(inner) {
      inner.close(ticket)
    }
    return
  }
  self.tickets.remove(ticket)
  // Nobody draws it any more. A finished ticket only keeps it, and the next drawing asks again.
  if t.doc is Some(doc) &&
    self.inner is Some(inner) &&
    !self.tickets
    .values()
    .any(k => {
      k.state is Pending && k.doc is Some(other) && physical_equal(other, doc)
    }) {
    inner.close(doc.ticket)
    doc.ticket = 0
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn wake_after(self, ms) {
  if self.inner is Some(inner) {
    inner.wake_after(ms)
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn work(self, budget_ms) {
  let stop = stop_after(budget_ms.max(1))
  for _, t in self.tickets {
    if t.state is Pending {
      let done = self.advance(t, stop) catch {
        e => {
          t.bitmap = None
          t.job = None
          t.state = Failed(e)
          true
        }
      }
      if !done || stop() {
        return
      }
    }
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn kept_bytes(self, ticket) {
  match self.tickets.get(ticket) {
    Some({ doc: Some(doc), .. }) => doc.svg.bytes + doc.kept
    None => self.inner.map_or(0L, inner => inner.kept_bytes(ticket))
    _ => 0L
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn outdated(self, ticket) {
  match self.tickets.get(ticket) {
    Some({ doc: Some(doc), .. }) => doc.outdated
    _ => () => false
  }
}

///|
/// Says when `ms` are over.
#cfg(any(target="native", target="js"))
fn stop_after(ms : Int32) -> () -> Bool {
  let end = @env.now() + ms.to_uint64()
  () => @env.now() >= end
}

///|
/// The page of a wasm app has no clock for it. A job asks about twice in a millisecond.
#cfg(not(any(target="native", target="js")))
fn stop_after(ms : Int32) -> () -> Bool {
  let mut left = ms * 2
  () => {
    left -= 1
    left < 0
  }
}

///|
fn failure(e : @vector.SvgError) -> @engine.ImageError {
  match e {
    Limit(_, reason) => TooComplex(reason)
    Invalid(_) => Corrupt
  }
}

///|
/// Work on `t` until `stop` says so. True when it is finished.
fn SvgImagePort::advance(
  self : SvgImagePort,
  t : SvgTicket,
  stop : () -> Bool,
) -> Bool raise @engine.ImageError {
  let doc = match t.doc {
    Some(doc) => doc
    None => self.document(t.bytes)
  }
  t.doc = Some(doc)
  let { width, height, .. } = doc.svg
  let whole = (v : Double) => v.round().clamp(min=1, max=1.0e9).to_int()
  let full = (whole(width), whole(height))
  if t.side == 0 {
    t.state = Ready(0, 0, full~)
    return true
  }
  let job = match t.job {
    Some(job) => job
    None => {
      if !self.decoded(doc) {
        return false
      }
      let k = t.side.to_double() / width.max(height)
      let side = (v : Double) => {
        (v * k).round().to_int().clamp(min=1, max=t.side)
      }
      let bitmap = @vector.Bitmap::new(side(width), side(height)) catch {
        _ => raise OutOfMemory
      }
      t.bitmap = Some(bitmap)
      let job = doc.svg.start(
        @vector.Canvas::new(bitmap),
        {
          x: 0,
          y: 0,
          w: bitmap.width_px.to_double(),
          h: bitmap.height_px.to_double(),
        },
        @nb.Color::rgb(0, 0, 0),
      )
      t.job = Some(job)
      job
    }
  }
  let done = job.step(stop) catch { e => raise failure(e) }
  if done && t.bitmap is Some(b) {
    t.job = None
    t.state = Ready(b.width_px, b.height_px, full~)
  }
  done
}

///|
/// The parsed file, from another ticket when that has it.
fn SvgImagePort::document(
  self : SvgImagePort,
  bytes : Bytes,
) -> SvgDoc raise @engine.ImageError {
  for _, t in self.tickets {
    if physical_equal(t.bytes, bytes) && t.doc is Some(doc) && !(doc.outdated)() {
      return doc
    }
  }
  let fonts = () => self.driver.scene().font_epoch()
  let read_with = fonts()
  let mut asked = false
  let outdated = () => asked && fonts() != 0 && fonts() != read_with
  let svg = @vector.parse_svg(
    @utf8.decode_lossy(bytes, ignore_bom=true),
    glyphs?=self.outlines.map(o => glyphs_of(o, () => asked = true)),
  ) catch {
    e => raise failure(e)
  }
  let files : Map[Bytes, (_, Array[_])] = Map([])
  let mut pixels = 0L
  for picture in svg.pictures {
    if files.get(picture.bytes) is Some((_, same)) {
      same.push(picture)
      continue
    }
    let (format, size) = try @engine.read_image_header(picture.bytes) catch {
      TooLarge(_) => (@engine.ImageFormat::Png, PicturePixels + 1)
      _ => continue
    } noraise {
      // The first frame of a GIF may be larger than its header says.
      { format: Svg | Gif, .. } => continue
      h => (h.format, h.width_px.to_int64() * h.height_px.to_int64())
    }
    pixels += size
    if pixels > PicturePixels {
      raise TooComplex("more than 16 million pixels in its pictures")
    }
    files[picture.bytes] = (format, [picture])
  }
  { svg, waiting: files.values().collect(), ticket: 0, kept: 0L, outdated, }
}

///|
/// Give the document the pictures that are decoded. True when none is missing any more. A broken
/// one is left out for good.
fn SvgImagePort::decoded(
  self : SvgImagePort,
  doc : SvgDoc,
) -> Bool raise @engine.ImageError {
  guard self.inner is Some(inner) else { return true }
  while doc.waiting.last() is Some((format, pictures)) {
    if doc.ticket <= 0 {
      doc.ticket = inner.open(pictures[0].bytes, format)
      inner.decode(doc.ticket, frame=0, max_side=@signal.image_default_side)
    }
    match inner.poll(doc.ticket) {
      Pending => return false
      Ready(_, _, full~) =>
        if inner.pixels(doc.ticket) is Some(p) && p.stride == p.width_px * 4 {
          try
            @vector.Bitmap::from_bytes(p.width_px, p.height_px, p.pixels)
          catch {
            _ => ()
          } noraise {
            bitmap => {
              doc.kept += bitmap.bytes.length().to_int64()
              pictures.each(picture => picture.set(bitmap, size=full))
            }
          }
        }
      Failed(OutOfMemory) => {
        inner.close(doc.ticket)
        doc.ticket = 0
        raise OutOfMemory
      }
      Failed(_) => ()
    }
    inner.close(doc.ticket)
    doc.ticket = 0
    ignore(doc.waiting.pop())
  }
  true
}
