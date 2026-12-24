///|
fn host_surface_create(w : Int32, h : Int32) -> UInt32 = "host" "surface_create"

///|
fn host_surface_resize(
  id : UInt32,
  gen : UInt32,
  w : Int32,
  h : Int32,
) -> Int32 = "host" "surface_resize"

///|
fn host_surface_upload(
  id : UInt32,
  gen : UInt32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  pixels : String,
) -> Int32 = "host" "surface_upload"

///|
fn host_surface_release(id : UInt32, gen : UInt32) -> Unit = "host" "surface_release"

///|
fn host_surface_device() -> UInt32 = "host" "surface_device"

///|
fn host_device_scale() -> Double = "host" "device_scale"

///|
fn host_reduced_motion() -> Int32 = "host" "reduced_motion"

///|
fn host_reduced_transparency() -> Int32 = "host" "reduced_transparency"

///|
fn host_frame_cost() -> Double = "host" "frame_cost"

///|
fn host_wake_after(ms : Int32) -> Unit = "host" "wake_after"

///|
/// Asks the page for a frame in `ms`, or earlier if one is already due by then.
pub fn wake_after(ms : Int32) -> Unit {
  host_wake_after(ms)
}

///|
/// Milliseconds the page lately took to draw a frame, without what the browser
/// leaves to the GPU.
pub fn frame_cost_ms() -> Double {
  host_frame_cost()
}

///|
/// Device pixels per CSS pixel, now.
pub fn device_scale() -> Float {
  let scale = Float::from_double(host_device_scale())
  if scale > 0.0 {
    scale
  } else {
    1.0
  }
}

///|
/// The page's `prefers-reduced-motion`, now.
pub fn prefers_reduced_motion() -> Bool {
  host_reduced_motion() != 0
}

///|
/// The page's `prefers-reduced-transparency`, now. WebKit does not know it and answers no.
pub fn prefers_reduced_transparency() -> Bool {
  host_reduced_transparency() != 0
}

///|
/// The side every current browser gives a 2D canvas. Safari on iOS also stops
/// at 16 megapixels, which a canvas filling its screen stays below.
let surface_max_side : Int32 = 8192

///|
/// Canvases the page keeps for the app (`WEB_ABI.md` §4). It answers for the
/// surfaces a page registers itself too, but only writes and releases its own.
///
/// A canvas holds straight alpha: show it with `straight_alpha: true`.
struct WebPixelPort {
  base : WebSurfacePort
  scale : () -> Float
}

///|
/// `scale` answers `PixelPort::device_scale`, 1 without it.
pub fn WebPixelPort::new(scale? : () -> Float) -> WebPixelPort {
  { base: WebSurfacePort::new(), scale: scale.unwrap_or(() => 1.0), }
}

///|
pub impl @engine.SurfacePort for WebPixelPort with fn is_alive(self, surface) {
  @engine.SurfacePort::is_alive(self.base, surface)
}

///|
pub impl @engine.SurfacePort for WebPixelPort with fn size_px(self, surface) {
  @engine.SurfacePort::size_px(self.base, surface)
}

///|
pub impl @engine.SurfacePort for WebPixelPort with fn revision(self, surface) {
  @engine.SurfacePort::revision(self.base, surface)
}

///|
pub impl @engine.SurfacePort for WebPixelPort with fn release(_, surface) {
  host_surface_release(surface.id, surface.gen)
}

///|
fn good_surface_size(w : Int32, h : Int32) -> Bool {
  w > 0 && h > 0 && w <= surface_max_side && h <= surface_max_side
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn create(_, w, h) {
  guard good_surface_size(w, h) else { return None }
  let id = host_surface_create(w, h)
  if id == 0U {
    None
  } else {
    Some({ id, gen: host_surface_device(), })
  }
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn resize(_, surface, w, h) {
  good_surface_size(w, h) &&
  host_surface_resize(surface.id, surface.gen, w, h) != 0
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn upload(
  self,
  surface,
  rect,
  bytes,
  offset~,
  stride~,
) {
  guard @engine.SurfacePort::size_px(self, surface) is Some((w, h)) &&
    @engine.pixel_upload_fits(rect, w, h, bytes.length(), offset~, stride~) else {
    return false
  }
  host_surface_upload(
    surface.id,
    surface.gen,
    rect.x,
    rect.y,
    rect.w,
    rect.h,
    pack_rows(bytes, rect, offset~, stride~),
  ) !=
  0
}

///|
fn pack_rows(
  bytes : FixedArray[Byte],
  rect : @engine.PixelRect,
  offset~ : Int32,
  stride~ : Int32,
) -> String {
  let units = FixedArray::make(rect.w * rect.h * 2, (0 : UInt16))
  let mut to = 0
  for y in 0..<rect.h {
    let mut at = offset + y * stride
    for _ in 0..<(rect.w * 2) {
      units[to] = (bytes[at].to_int() | (bytes[at + 1].to_int() << 8)).to_uint16()
      to = to + 1
      at = at + 2
    }
  }
  raw_utf16(units)
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn max_size(_) {
  surface_max_side
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn device_scale(self) {
  (self.scale)()
}

///|
pub impl @engine.PixelPort for WebPixelPort with fn device_gen(_) {
  host_surface_device()
}

///|
/// One canvas: the page composites it itself.
pub impl @engine.PixelPort for WebPixelPort with fn surface_bytes(_, w, h) {
  w.to_int64() * h.to_int64() * 4L
}
