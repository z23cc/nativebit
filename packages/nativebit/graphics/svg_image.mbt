///|
/// Lets `Ui::image`, and every other image of this window, show SVG files. Call it once per window,
/// before or after the images are made. `false` when it was called before.
///
/// Text needs the outlines of a host that has them, as macOS and Windows do. PNG, JPEG and other
/// pictures inside of the SVG come from the decoder of the host. Nothing is loaded from outside of
/// the file, and one that asks for too much ends as `ImageError::TooComplex`.
///
/// A browser draws SVG files itself and needs no call.
pub fn install_svg(driver : @signal.SceneDriver) -> Bool {
  driver.wrap_images(host => SvgImagePort::new(host))
}

///|
/// Read an SVG with text in the fonts of the window. Without a window, or on a host that has no
/// outlines, `text` is listed in `unsupported`.
pub fn read_svg(
  driver : @signal.SceneDriver,
  source : String,
) -> @vector.Svg raise @vector.SvgError {
  let outlines = match driver.surface_host() {
    Some(host) => host.outlines()
    None => None
  }
  @vector.parse_svg(source, glyphs?=outlines.map(glyphs_of))
}

///|
fn glyphs_of(
  port : &@engine.OutlinePort,
) -> (@vector.FontQuery) -> FixedArray[Double] {
  q => {
    let flag = (on : Bool, bit : Int32) => if on { bit } else { 0 }
    port.outline(
      q.text,
      families=q.families.join("\n"),
      size=q.size,
      weight=q.weight,
      flags=flag(q.italic, 1) | flag(!q.ligatures, 2) | flag(q.rtl, 4),
    )
  }
}

///|
/// The image port of a host with SVG added. All SVG files take turns: one is drawn at a time, in
/// pieces between the frames of the window.
priv struct SvgImagePort {
  inner : &@engine.ImagePort?
  outlines : &@engine.OutlinePort?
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
  /// Pictures inside of it that the host decodes.
  waiting : Array[(@vector.SvgPicture, Int32)]
}

///|
/// Tickets of the host are far below these.
const FirstTicket = 0x40000000

///|
fn SvgImagePort::new(host : @signal.SurfaceHost) -> SvgImagePort {
  {
    inner: host.images(),
    outlines: host.outlines(),
    tickets: Map([]),
    next: FirstTicket,
  }
}

///|
impl @engine.ImagePort for SvgImagePort with fn draws_svg(_) {
  true
}

///|
impl @engine.ImagePort for SvgImagePort with fn open(self, bytes, format) {
  if format is Svg && !(self.inner is Some(inner) && inner.draws_svg()) {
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
  if t.doc is Some(doc) &&
    self.inner is Some(inner) &&
    !self.tickets
    .values()
    .any(k => k.doc is Some(other) && physical_equal(other, doc)) {
    for item in doc.waiting {
      inner.close(item.1)
    }
    doc.waiting.clear()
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
      if !self.advance(t, stop) || stop() {
        return
      }
    }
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
fn failure(e : @vector.SvgError) -> @engine.ImagePoll {
  match e {
    Limit(_, reason) => Failed(TooComplex(reason))
    Invalid(_) => Failed(Corrupt)
  }
}

///|
/// Work on `t` until `stop` says so. True when it is finished, one way or the other.
fn SvgImagePort::advance(
  self : SvgImagePort,
  t : SvgTicket,
  stop : () -> Bool,
) -> Bool {
  let doc = match t.doc {
    Some(doc) => doc
    None =>
      self.document(t.bytes) catch {
        e => {
          t.state = failure(e)
          return true
        }
      }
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
        _ => {
          t.state = Failed(OutOfMemory)
          return true
        }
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
  let done = job.step(stop) catch {
    e => {
      t.bitmap = None
      t.job = None
      t.state = failure(e)
      return true
    }
  }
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
) -> SvgDoc raise @vector.SvgError {
  for _, t in self.tickets {
    if t.doc is Some(doc) && physical_equal(t.bytes, bytes) {
      return doc
    }
  }
  let svg = @vector.parse_svg(
    @utf8.decode_lossy(bytes, ignore_bom=true),
    glyphs?=self.outlines.map(glyphs_of),
  )
  let doc : SvgDoc = { svg, waiting: [], }
  if self.inner is Some(inner) {
    for picture in svg.pictures {
      let format = try @engine.read_image_header(picture.bytes) catch {
        _ => continue
      } noraise {
        header => header.format
      }
      if format is Svg {
        continue
      }
      let ticket = inner.open(picture.bytes, format)
      if ticket > 0 {
        inner.decode(ticket, frame=0, max_side=@signal.image_default_side)
        doc.waiting.push((picture, ticket))
      }
    }
  }
  doc
}

///|
/// Give the document the pictures that are decoded. True when none is missing any more.
fn SvgImagePort::decoded(self : SvgImagePort, doc : SvgDoc) -> Bool {
  guard self.inner is Some(inner) else { return true }
  while doc.waiting.last() is Some((picture, ticket)) {
    match inner.poll(ticket) {
      Pending => return false
      Ready(_, _, ..) =>
        if inner.pixels(ticket) is Some(p) && p.stride == p.width_px * 4 {
          try
            @vector.Bitmap::from_bytes(p.width_px, p.height_px, p.pixels)
          catch {
            _ => ()
          } noraise {
            bitmap => picture.set(bitmap)
          }
        }
      Failed(_) => ()
    }
    inner.close(ticket)
    ignore(doc.waiting.pop())
  }
  true
}
