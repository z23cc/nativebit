///|
/// Offscreen D3D11 `B8G8R8A8_UNORM_SRGB` render target for NBFP v1 verification and `--snap`.
struct OffscreenTarget {
  mut handle : Int64
  width_px : Int32
  height_px : Int32
}

///|
pub fn OffscreenTarget::new(
  app : AppContext,
  width_px : Int32,
  height_px : Int32,
) -> OffscreenTarget raise HostError {
  let handle = @bindings.create_target(app.handle, width_px, height_px)
  guard handle != 0L else { raise TargetInitFailed }
  { handle, width_px, height_px, }
}

///|
pub fn OffscreenTarget::submit_packet(
  self : OffscreenTarget,
  packet_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  @bindings.submit_packet(self.handle, packet_bytes)
}

///|
pub fn OffscreenTarget::read_pixel(
  self : OffscreenTarget,
  x_px : Int32,
  y_px : Int32,
) -> @nb.Color {
  @bindings.read_pixel(self.handle, x_px, y_px)
}

///|
/// Read back the entire offscreen target as tightly packed sRGB RGBA8 bytes (`width * height * 4`)
/// using a single GPU blit. Returns an empty array if destroyed or readback fails.
pub fn OffscreenTarget::read_all_rgba(
  self : OffscreenTarget,
) -> FixedArray[Byte] {
  @bindings.read_all_rgba(self.handle, self.width_px, self.height_px)
}

///|
pub fn OffscreenTarget::save_png(
  self : OffscreenTarget,
  path_utf8 : Bytes,
) -> Unit raise HostError {
  guard @bindings.save_png(self.handle, path_utf8) else { raise SavePngFailed }
}

///|
pub fn OffscreenTarget::destroy(self : OffscreenTarget) -> Unit {
  @bindings.destroy_target(self.handle)
  self.handle = 0L
}

///|
pub fn OffscreenTarget::new_for_window(
  win : NativeWindow,
  width_px : Int32,
  height_px : Int32,
) -> OffscreenTarget raise HostError {
  let handle = @bindings.create_target(
    win.resource_domain_handle(),
    width_px,
    height_px,
  )
  guard handle != 0L else { raise TargetInitFailed }
  { handle, width_px, height_px, }
}

///|
pub fn OffscreenTarget::submit_packet_ext(
  self : OffscreenTarget,
  base_bytes : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  @bindings.submit_packet_ext(self.handle, base_bytes, sidecar_bytes)
}
