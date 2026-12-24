///|
/// Pictures an app draws itself: a buffer of pixels, and the port that turns it
/// into a surface a node can show (`SurfaceSpec`). Every host has one; an app
/// that shows no picture links none of it.

///|
/// A picture in memory: BGRA8 with premultiplied alpha, sRGB encoded. Row `y`
/// starts at byte `y * stride`. Every row its size and stride promise is there:
/// the constructors refuse anything else.
pub struct PixelBuffer {
  width_px : Int32
  height_px : Int32
  stride : Int32
  pixels : FixedArray[Byte]
}

///|
/// A transparent buffer without row padding. `None` when a side is not positive
/// or the pixels take more than 2 GiB.
pub fn PixelBuffer::new(width_px : Int32, height_px : Int32) -> PixelBuffer? {
  guard width_px > 0 &&
    height_px > 0 &&
    width_px.to_int64() <= 0x7fff_ffffL / 4L / height_px.to_int64() else {
    return None
  }
  let pixels = FixedArray::make(width_px * height_px * 4, b'\x00')
  Some({ width_px, height_px, stride: width_px * 4, pixels, })
}

///|
/// A buffer over `pixels`, which it keeps without a copy. `None` when a side is
/// not positive, a row does not fit in `stride`, or the last row ends past the
/// bytes.
pub fn PixelBuffer::from_pixels(
  width_px : Int32,
  height_px : Int32,
  stride : Int32,
  pixels : FixedArray[Byte],
) -> PixelBuffer? {
  guard pixel_upload_fits(
    { x: 0, y: 0, w: width_px, h: height_px, },
    width_px,
    height_px,
    pixels.length(),
    offset=0,
    stride~,
  ) else {
    return None
  }
  Some({ width_px, height_px, stride, pixels, })
}

///|
/// Makes every pixel transparent.
pub fn PixelBuffer::clear(self : PixelBuffer) -> Unit {
  self.pixels.fill(b'\x00')
}

///|
/// Writes one pixel, replacing it. `color` has straight alpha, as everywhere
/// in the SDK; a pixel outside the buffer is ignored.
pub fn PixelBuffer::set(
  self : PixelBuffer,
  x : Int32,
  y : Int32,
  color : @nb.Color,
) -> Unit {
  guard x >= 0 && y >= 0 && x < self.width_px && y < self.height_px else {
    return
  }
  let rgba = color.to_uint()
  let a = rgba >> 24
  let premul = fn(c : UInt32) { ((c * a + 127U) / 255U).to_byte() }
  let at = y * self.stride + x * 4
  self.pixels[at] = premul((rgba >> 16) & 0xFFU)
  self.pixels[at + 1] = premul((rgba >> 8) & 0xFFU)
  self.pixels[at + 2] = premul(rgba & 0xFFU)
  self.pixels[at + 3] = a.to_byte()
}

///|
/// The pixels of a surface a write replaces.
#derive(Eq, Debug)
pub(all) struct PixelRect {
  x : Int32
  y : Int32
  w : Int32
  h : Int32
}

///|
/// Creates surfaces and writes pixels into them, on the UI thread.
///
/// A surface keeps its `SurfaceRef` until it is released or the device behind
/// it is lost; afterwards it is not alive, shows as the node's background and
/// has to be created again. `resize` keeps the reference and drops the pixels.
/// Every accepted write moves `revision`, which is how each window that shows
/// the surface knows to repaint. Writes are premultiplied and the surface keeps
/// straight alpha, so a `SurfaceSpec` showing one sets `straight_alpha: true`.
pub(open) trait PixelPort: SurfacePort {
  /// A transparent surface, `None` when the size is out of range or the device
  /// has no room.
  fn create(Self, Int32, Int32) -> SurfaceRef?
  fn resize(Self, SurfaceRef, Int32, Int32) -> Bool
  /// Replaces `rect` with premultiplied BGRA8 rows: the first starts at byte
  /// `offset`, each next one `stride` bytes on. The rest of the surface keeps
  /// its pixels. `false` when nothing was written: the surface is gone, the
  /// arguments do not fit, or every buffer of it is still on its way to the
  /// screen; the last answers `true` again a frame later.
  fn upload(
    Self,
    SurfaceRef,
    PixelRect,
    FixedArray[Byte],
    offset~ : Int32,
    stride~ : Int32,
  ) -> Bool
  /// The longest side a surface can have.
  fn max_size(Self) -> Int32
  /// Device pixels per point, now.
  fn device_scale(Self) -> Float
  /// Moves when the device was lost and new surfaces can be created again.
  fn device_gen(Self) -> UInt32
  /// The memory a surface of this size takes. Desktop hosts keep three buffers
  /// of each, so that one can be written while two are on their way out.
  fn surface_bytes(Self, Int32, Int32) -> Int64 = _
}

///|
impl PixelPort with fn surface_bytes(_, width_px, height_px) {
  width_px.to_int64() * height_px.to_int64() * 12L
}

///|
/// Whether an upload's rectangle lies in a `width` by `height` surface and its
/// rows lie in `len` bytes. The check every port makes first.
pub fn pixel_upload_fits(
  rect : PixelRect,
  width : Int32,
  height : Int32,
  len : Int32,
  offset~ : Int32,
  stride~ : Int32,
) -> Bool {
  let row = rect.w.to_int64() * 4L
  rect.x >= 0 &&
  rect.y >= 0 &&
  rect.w > 0 &&
  rect.h > 0 &&
  rect.x.to_int64() + rect.w.to_int64() <= width.to_int64() &&
  rect.y.to_int64() + rect.h.to_int64() <= height.to_int64() &&
  offset >= 0 &&
  stride.to_int64() >= row &&
  offset.to_int64() + stride.to_int64() * (rect.h - 1).to_int64() + row <=
  len.to_int64()
}

///|
priv struct MockPixels {
  mut width : Int32
  mut height : Int32
  mut rev : UInt64
  mut pixels : FixedArray[Byte]
}

///|
/// A `PixelPort` in memory for headless runs and tests: it keeps the pixels,
/// counts what was asked of it, and loses its device on demand.
struct MockPixelPort {
  mut scale : Float
  max_side : Int32
  mut gen : UInt32
  mut next_id : UInt32
  live : Map[UInt64, MockPixels]
  mut creates : Int32
  mut uploads : Int32
  mut busy : Int32
}

///|
pub fn MockPixelPort::new(
  scale~ : Float = 1.0,
  max_size~ : Int32 = 16384,
) -> MockPixelPort {
  {
    scale,
    max_side: max_size,
    gen: 1U,
    next_id: 1U,
    live: Map([]),
    creates: 0,
    uploads: 0,
    busy: 0,
  }
}

///|
/// Surfaces created and not released.
pub fn MockPixelPort::live_count(self : MockPixelPort) -> Int32 {
  self.live.length()
}

///|
pub fn MockPixelPort::create_count(self : MockPixelPort) -> Int32 {
  self.creates
}

///|
/// Writes accepted.
pub fn MockPixelPort::upload_count(self : MockPixelPort) -> Int32 {
  self.uploads
}

///|
pub fn MockPixelPort::set_device_scale(
  self : MockPixelPort,
  scale : Float,
) -> Unit {
  self.scale = scale
}

///|
/// Refuses the next `n` writes, as a surface whose buffers are all in use.
pub fn MockPixelPort::refuse_uploads(self : MockPixelPort, n : Int32) -> Unit {
  self.busy = n
}

///|
/// Loses the device: every surface dies and `device_gen` moves.
pub fn MockPixelPort::lose_device(self : MockPixelPort) -> Unit {
  self.live.clear()
  self.gen = self.gen + 1U
}

///|
/// The premultiplied `(b, g, r, a)` of one pixel, `None` outside a live surface.
pub fn MockPixelPort::pixel(
  self : MockPixelPort,
  surface : SurfaceRef,
  x : Int32,
  y : Int32,
) -> (Byte, Byte, Byte, Byte)? {
  guard self.live.get(surface.pack()) is Some(s) &&
    x >= 0 &&
    y >= 0 &&
    x < s.width &&
    y < s.height else {
    return None
  }
  let at = (y * s.width + x) * 4
  Some((s.pixels[at], s.pixels[at + 1], s.pixels[at + 2], s.pixels[at + 3]))
}

///|
fn MockPixelPort::good_size(
  self : MockPixelPort,
  width : Int32,
  height : Int32,
) -> Bool {
  width > 0 && height > 0 && width <= self.max_side && height <= self.max_side
}

///|
pub impl SurfacePort for MockPixelPort with fn is_alive(self, surface) {
  self.live.contains(surface.pack())
}

///|
pub impl SurfacePort for MockPixelPort with fn size_px(self, surface) {
  self.live.get(surface.pack()).map(s => (s.width, s.height))
}

///|
pub impl SurfacePort for MockPixelPort with fn revision(self, surface) {
  match self.live.get(surface.pack()) {
    Some(s) => s.rev
    None => 0UL
  }
}

///|
pub impl SurfacePort for MockPixelPort with fn release(self, surface) {
  self.live.remove(surface.pack())
}

///|
pub impl PixelPort for MockPixelPort with fn create(self, width, height) {
  guard self.good_size(width, height) else { return None }
  let surface : SurfaceRef = { id: self.next_id, gen: self.gen, }
  self.next_id = self.next_id + 1U
  self.creates = self.creates + 1
  self.live[surface.pack()] = {
    width,
    height,
    rev: 1UL,
    pixels: FixedArray::make(width * height * 4, b'\x00'),
  }
  Some(surface)
}

///|
pub impl PixelPort for MockPixelPort with fn resize(
  self,
  surface,
  width,
  height,
) {
  guard self.good_size(width, height) &&
    self.live.get(surface.pack()) is Some(s) else {
    return false
  }
  s.width = width
  s.height = height
  s.pixels = FixedArray::make(width * height * 4, b'\x00')
  s.rev = s.rev + 1UL
  true
}

///|
pub impl PixelPort for MockPixelPort with fn upload(
  self,
  surface,
  rect,
  bytes,
  offset~,
  stride~,
) {
  guard self.live.get(surface.pack()) is Some(s) &&
    pixel_upload_fits(rect, s.width, s.height, bytes.length(), offset~, stride~) else {
    return false
  }
  if self.busy > 0 {
    self.busy = self.busy - 1
    return false
  }
  for row in 0..<rect.h {
    bytes.blit_to(
      s.pixels,
      len=rect.w * 4,
      src_offset=offset + row * stride,
      dst_offset=((rect.y + row) * s.width + rect.x) * 4,
    )
  }
  s.rev = s.rev + 1UL
  self.uploads = self.uploads + 1
  true
}

///|
pub impl PixelPort for MockPixelPort with fn max_size(self) {
  self.max_side
}

///|
pub impl PixelPort for MockPixelPort with fn device_scale(self) {
  self.scale
}

///|
pub impl PixelPort for MockPixelPort with fn device_gen(self) {
  self.gen
}

///|
/// Borrow the pixels while an offscreen frame is being copied.
pub fn MockPixelPort::buffer(
  self : MockPixelPort,
  surface : SurfaceRef,
) -> PixelBuffer? {
  guard self.live.get(surface.pack()) is Some(s) else { return None }
  PixelBuffer::from_pixels(s.width, s.height, s.width * 4, s.pixels)
}
