///|
/// Storage policy for macOS Metal 3-slot offscreen surfaces (`docs/phase3-spec.md` §3.3.3).
#derive(Eq, Debug)
pub(all) enum SurfaceStorageMode {
  Shared // CPU upload via upload_bgra8 (`MTLStorageModeShared`)
  Private // Same-queue GPU producer (`MTLStorageModePrivate`)
}

///|
fn SurfaceStorageMode::to_wire(self : SurfaceStorageMode) -> UInt32 {
  match self {
    Shared => 0U
    Private => 1U
  }
}

///|
/// Controlled host offscreen surface port backed by macOS Metal 3-slot `BGRA8Unorm_sRGB` rings.
/// Resolves `app.handle` dynamically on every call so destroying `AppContext` never dereferences
/// a stale native pointer.
struct MacosSurfacePort {
  app : AppContext
  scale : () -> Float
  ref_buf : FixedArray[UInt32]
  wh_buf : FixedArray[Int32]
  stats_buf : FixedArray[Int32]
}

///|
/// `scale` answers `PixelPort::device_scale`: the device pixels per point of the window the
/// surfaces are drawn for, 1 without it.
pub fn MacosSurfacePort::new(
  app : AppContext,
  scale? : () -> Float,
) -> MacosSurfacePort {
  {
    app,
    scale: scale.unwrap_or(() => 1.0),
    ref_buf: FixedArray::make(2, 0U),
    wh_buf: FixedArray::make(2, 0),
    stats_buf: FixedArray::make(6, 0),
  }
}

///|
pub fn MacosSurfacePort::create(
  self : MacosSurfacePort,
  width_px : Int32,
  height_px : Int32,
  storage~ : SurfaceStorageMode = Shared,
) -> @engine.SurfaceRef {
  @bindings.surface_create(
    self.app.handle,
    self.ref_buf,
    width_px,
    height_px,
    storage.to_wire(),
  )
}

///|
pub fn MacosSurfacePort::resize(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
  new_width_px : Int32,
  new_height_px : Int32,
) -> Bool {
  @bindings.surface_resize(self.app.handle, ref_, new_width_px, new_height_px)
}

///|
pub fn MacosSurfacePort::upload_bgra8(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
  bgra_bytes : FixedArray[Byte],
  width_px : Int32,
  height_px : Int32,
  bytes_per_row : Int32,
) -> Bool {
  @bindings.surface_upload_bgra8(
    self.app.handle,
    ref_,
    bgra_bytes,
    width_px,
    height_px,
    bytes_per_row,
  )
}

///|
pub fn MacosSurfacePort::gpu_fill_rgba(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
  color : @nb.Color,
) -> Bool {
  @bindings.surface_gpu_fill_rgba(self.app.handle, ref_, color)
}

///|
/// Diagnostic ring inspection `(published_slot, producer_leased_slot, in_flight_0, in_flight_1, in_flight_2, backing_gen_lo)`.
pub fn MacosSurfacePort::debug_state(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32, Int32, Int32, Int32, Int32)? {
  @bindings.surface_debug_state(self.app.handle, self.stats_buf, ref_)
}

///|
pub fn MacosSurfacePort::is_alive(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Bool {
  @bindings.surface_is_alive(self.app.handle, ref_)
}

///|
pub fn MacosSurfacePort::size_px(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32)? {
  @bindings.surface_size_px(self.app.handle, self.wh_buf, ref_)
}

///|
pub fn MacosSurfacePort::revision(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> UInt64 {
  @bindings.surface_revision(self.app.handle, ref_)
}

///|
pub fn MacosSurfacePort::release(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Unit {
  @bindings.surface_release(self.app.handle, ref_)
}

///|
pub impl @engine.SurfacePort for MacosSurfacePort with fn is_alive(self, ref_) {
  self.is_alive(ref_)
}

///|
pub impl @engine.SurfacePort for MacosSurfacePort with fn size_px(self, ref_) {
  self.size_px(ref_)
}

///|
pub impl @engine.SurfacePort for MacosSurfacePort with fn revision(self, ref_) {
  self.revision(ref_)
}

///|
pub impl @engine.SurfacePort for MacosSurfacePort with fn release(self, ref_) {
  self.release(ref_)
}

///|
/// The longest side of a Metal texture on every Mac the SDK runs on.
let surface_max_side : Int32 = 16384

///|
/// Surfaces made and written here hold straight alpha: show them with `straight_alpha: true`.
pub impl @engine.PixelPort for MacosSurfacePort with fn create(self, w, h) {
  guard w <= surface_max_side && h <= surface_max_side else { return None }
  let s = MacosSurfacePort::create(self, w, h)
  if s.is_valid() {
    Some(s)
  } else {
    None
  }
}

///|
pub impl @engine.PixelPort for MacosSurfacePort with fn resize(self, ref_, w, h) {
  w <= surface_max_side &&
  h <= surface_max_side &&
  MacosSurfacePort::resize(self, ref_, w, h)
}

///|
pub impl @engine.PixelPort for MacosSurfacePort with fn upload(
  self,
  ref_,
  rect,
  bytes,
  offset~,
  stride~,
) {
  @bindings.surface_upload(self.app.handle, ref_, rect, bytes, offset~, stride~)
}

///|
pub impl @engine.PixelPort for MacosSurfacePort with fn max_size(_) {
  surface_max_side
}

///|
pub impl @engine.PixelPort for MacosSurfacePort with fn device_scale(self) {
  (self.scale)()
}

///|
/// A Metal device stays for the life of the context.
pub impl @engine.PixelPort for MacosSurfacePort with fn device_gen(_) {
  1U
}

///|
/// Draws `@effect.Effect` programs into surfaces of this context.
pub fn AppContext::effect_port(self : AppContext) -> &@engine.EffectPort {
  let surfaces = MacosSurfacePort::new(self)
  @effects.DesktopEffectPort::new(() => self.handle, (w, h) => {
    surfaces.create(w, h, storage=Private)
  })
}
