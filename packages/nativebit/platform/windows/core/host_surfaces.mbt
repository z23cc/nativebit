///|
#borrow(out_ref2)
extern "C" fn nb_host_surface_create(
  app_handle : Int64,
  width_px : Int32,
  height_px : Int32,
  storage_mode : UInt32,
  out_ref2 : FixedArray[UInt32],
) -> Int32 = "nb_host_surface_create"

///|
extern "C" fn nb_host_surface_destroy(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
) = "nb_host_surface_destroy"

///|
extern "C" fn nb_host_surface_is_alive(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
) -> Int32 = "nb_host_surface_is_alive"

///|
#borrow(out_wh2)
extern "C" fn nb_host_surface_size_px(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  out_wh2 : FixedArray[Int32],
) -> Int32 = "nb_host_surface_size_px"

///|
extern "C" fn nb_host_surface_revision(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
) -> UInt64 = "nb_host_surface_revision"

///|
extern "C" fn nb_host_surface_resize(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  new_width_px : Int32,
  new_height_px : Int32,
) -> Int32 = "nb_host_surface_resize"

///|
#borrow(bgra_bytes)
extern "C" fn nb_host_surface_upload_bgra8(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  bgra_bytes : FixedArray[Byte],
  byte_len : Int32,
  src_w_px : Int32,
  src_h_px : Int32,
  src_bytes_per_row : Int32,
) -> Int32 = "nb_host_surface_upload_bgra8"

///|
#borrow(bytes)
extern "C" fn nb_host_surface_upload_pixels(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  bytes : FixedArray[Byte],
  byte_len : Int32,
  offset : Int32,
  stride : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Int32 = "nb_host_surface_upload_pixels"

///|
extern "C" fn nb_host_surface_gpu_fill_rgba(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  rgba8 : UInt32,
) -> Int32 = "nb_host_surface_gpu_fill_rgba"

///|
#borrow(out_stats6)
extern "C" fn nb_host_surface_debug_state(
  app_handle : Int64,
  surface_id : UInt32,
  surface_gen : UInt32,
  out_stats6 : FixedArray[Int32],
) -> Int32 = "nb_host_surface_debug_state"

///|
/// Storage policy for D3D11 3-slot offscreen surfaces (`docs/phase3-spec.md` §3.3.3).
#derive(Eq, Debug)
pub(all) enum SurfaceStorageMode {
  Shared // CPU upload via upload_bgra8
  Private // Same-queue GPU producer
}

///|
fn SurfaceStorageMode::to_wire(self : SurfaceStorageMode) -> UInt32 {
  match self {
    Shared => 0U
    Private => 1U
  }
}

///|
/// Controlled host offscreen surface port backed by D3D11 3-slot BGRA8 sRGB rings.
/// Resolves `app.handle` dynamically on every call so destroying `AppContext` never dereferences
/// a stale native pointer.
struct WinSurfacePort {
  app : AppContext
  scale : () -> Float
  ref_buf : FixedArray[UInt32]
  wh_buf : FixedArray[Int32]
  stats_buf : FixedArray[Int32]
}

///|
/// `scale` answers `PixelPort::device_scale`: the device pixels per point of the window the
/// surfaces are drawn for, 1 without it.
pub fn WinSurfacePort::new(
  app : AppContext,
  scale? : () -> Float,
) -> WinSurfacePort {
  {
    app,
    scale: scale.unwrap_or(() => 1.0),
    ref_buf: FixedArray::make(2, 0U),
    wh_buf: FixedArray::make(2, 0),
    stats_buf: FixedArray::make(6, 0),
  }
}

///|
pub fn WinSurfacePort::create(
  self : WinSurfacePort,
  width_px : Int32,
  height_px : Int32,
  storage~ : SurfaceStorageMode = Shared,
) -> @engine.SurfaceRef {
  let h = self.app.handle
  if h == 0L || width_px <= 0 || height_px <= 0 {
    return @engine.SurfaceRef::invalid()
  }
  if nb_host_surface_create(
      h,
      width_px,
      height_px,
      storage.to_wire(),
      self.ref_buf,
    ) !=
    0 {
    { id: self.ref_buf[0], gen: self.ref_buf[1], }
  } else {
    @engine.SurfaceRef::invalid()
  }
}

///|
pub fn WinSurfacePort::resize(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
  new_width_px : Int32,
  new_height_px : Int32,
) -> Bool {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() || new_width_px <= 0 || new_height_px <= 0 {
    return false
  }
  nb_host_surface_resize(h, ref_.id, ref_.gen, new_width_px, new_height_px) != 0
}

///|
pub fn WinSurfacePort::upload_bgra8(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
  bgra_bytes : FixedArray[Byte],
  width_px : Int32,
  height_px : Int32,
  bytes_per_row : Int32,
) -> Bool {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_upload_bgra8(
    h,
    ref_.id,
    ref_.gen,
    bgra_bytes,
    bgra_bytes.length(),
    width_px,
    height_px,
    bytes_per_row,
  ) !=
  0
}

///|
pub fn WinSurfacePort::gpu_fill_rgba(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
  color : @nb.Color,
) -> Bool {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_gpu_fill_rgba(h, ref_.id, ref_.gen, color.to_uint()) != 0
}

///|
/// Diagnostic ring inspection `(published_slot, producer_leased_slot, in_flight_0, in_flight_1, in_flight_2, backing_gen_lo)`.
pub fn WinSurfacePort::debug_state(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32, Int32, Int32, Int32, Int32)? {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return None
  }
  if nb_host_surface_debug_state(h, ref_.id, ref_.gen, self.stats_buf) != 0 {
    Some(
      (
        self.stats_buf[0],
        self.stats_buf[1],
        self.stats_buf[2],
        self.stats_buf[3],
        self.stats_buf[4],
        self.stats_buf[5],
      ),
    )
  } else {
    None
  }
}

///|
pub fn WinSurfacePort::is_alive(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Bool {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_is_alive(h, ref_.id, ref_.gen) != 0
}

///|
pub fn WinSurfacePort::size_px(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32)? {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return None
  }
  if nb_host_surface_size_px(h, ref_.id, ref_.gen, self.wh_buf) != 0 {
    Some((self.wh_buf[0], self.wh_buf[1]))
  } else {
    None
  }
}

///|
pub fn WinSurfacePort::revision(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> UInt64 {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return 0UL
  }
  nb_host_surface_revision(h, ref_.id, ref_.gen)
}

///|
pub fn WinSurfacePort::release(
  self : WinSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Unit {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return
  }
  nb_host_surface_destroy(h, ref_.id, ref_.gen)
}

///|
pub impl @engine.SurfacePort for WinSurfacePort with fn is_alive(self, ref_) {
  self.is_alive(ref_)
}

///|
pub impl @engine.SurfacePort for WinSurfacePort with fn size_px(self, ref_) {
  self.size_px(ref_)
}

///|
pub impl @engine.SurfacePort for WinSurfacePort with fn revision(self, ref_) {
  self.revision(ref_)
}

///|
pub impl @engine.SurfacePort for WinSurfacePort with fn release(self, ref_) {
  self.release(ref_)
}

///|
/// `D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION`.
let surface_max_side : Int32 = 16384

///|
/// Surfaces made and written here hold straight alpha: show them with `straight_alpha: true`.
pub impl @engine.PixelPort for WinSurfacePort with fn create(self, w, h) {
  let s = WinSurfacePort::create(self, w, h)
  if s.is_valid() {
    Some(s)
  } else {
    None
  }
}

///|
pub impl @engine.PixelPort for WinSurfacePort with fn resize(self, ref_, w, h) {
  WinSurfacePort::resize(self, ref_, w, h)
}

///|
pub impl @engine.PixelPort for WinSurfacePort with fn upload(
  self,
  ref_,
  rect,
  bytes,
  offset~,
  stride~,
) {
  self.app.handle != 0L &&
  ref_.is_valid() &&
  nb_host_surface_upload_pixels(
    self.app.handle,
    ref_.id,
    ref_.gen,
    bytes,
    bytes.length(),
    offset,
    stride,
    rect.x,
    rect.y,
    rect.w,
    rect.h,
  ) !=
  0
}

///|
pub impl @engine.PixelPort for WinSurfacePort with fn max_size(_) {
  surface_max_side
}

///|
pub impl @engine.PixelPort for WinSurfacePort with fn device_scale(self) {
  (self.scale)()
}

///|
/// The host's generation moves when the device is lost, before a new one is there; this one
/// moves again when it is.
pub impl @engine.PixelPort for WinSurfacePort with fn device_gen(self) {
  (self.app.device_gen() << 1) |
  (if self.app.d3d11_available() { 1U } else { 0U })
}

///|
/// Draws `@effect.Effect` programs into surfaces of this context.
pub fn AppContext::effect_port(self : AppContext) -> &@engine.EffectPort {
  let surfaces = WinSurfacePort::new(self)
  @effects.DesktopEffectPort::new(() => self.handle, (w, h) => {
    surfaces.create(w, h, storage=Private)
  })
}

///|
/// Borrowed only for the lifetime of the window's surfaces.
pub fn AppContext::surface_context(self : AppContext) -> Int64 {
  self.handle
}
