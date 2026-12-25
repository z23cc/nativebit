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
pub fn surface_create(
  h : Int64,
  ref_buf : FixedArray[UInt32],
  width_px : Int32,
  height_px : Int32,
  storage : UInt32,
) -> @engine.SurfaceRef {
  if h == 0L || width_px <= 0 || height_px <= 0 {
    return @engine.SurfaceRef::invalid()
  }
  if nb_host_surface_create(h, width_px, height_px, storage, ref_buf) != 0 {
    { id: ref_buf[0], gen: ref_buf[1], }
  } else {
    @engine.SurfaceRef::invalid()
  }
}

///|
pub fn surface_resize(
  h : Int64,
  ref_ : @engine.SurfaceRef,
  new_width_px : Int32,
  new_height_px : Int32,
) -> Bool {
  if h == 0L || !ref_.is_valid() || new_width_px <= 0 || new_height_px <= 0 {
    return false
  }
  nb_host_surface_resize(h, ref_.id, ref_.gen, new_width_px, new_height_px) != 0
}

///|
pub fn surface_upload_bgra8(
  h : Int64,
  ref_ : @engine.SurfaceRef,
  bgra_bytes : FixedArray[Byte],
  width_px : Int32,
  height_px : Int32,
  bytes_per_row : Int32,
) -> Bool {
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
pub fn surface_gpu_fill_rgba(
  h : Int64,
  ref_ : @engine.SurfaceRef,
  color : @nb.Color,
) -> Bool {
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_gpu_fill_rgba(h, ref_.id, ref_.gen, color.to_uint()) != 0
}

///|
/// Diagnostic ring inspection `(published_slot, producer_leased_slot, in_flight_0, in_flight_1, in_flight_2, backing_gen_lo)`.
pub fn surface_debug_state(
  h : Int64,
  stats_buf : FixedArray[Int32],
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32, Int32, Int32, Int32, Int32)? {
  if h == 0L || !ref_.is_valid() {
    return None
  }
  if nb_host_surface_debug_state(h, ref_.id, ref_.gen, stats_buf) != 0 {
    Some(
      (
        stats_buf[0],
        stats_buf[1],
        stats_buf[2],
        stats_buf[3],
        stats_buf[4],
        stats_buf[5],
      ),
    )
  } else {
    None
  }
}

///|
pub fn surface_is_alive(h : Int64, ref_ : @engine.SurfaceRef) -> Bool {
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_is_alive(h, ref_.id, ref_.gen) != 0
}

///|
pub fn surface_size_px(
  h : Int64,
  wh_buf : FixedArray[Int32],
  ref_ : @engine.SurfaceRef,
) -> (Int32, Int32)? {
  if h == 0L || !ref_.is_valid() {
    return None
  }
  if nb_host_surface_size_px(h, ref_.id, ref_.gen, wh_buf) != 0 {
    Some((wh_buf[0], wh_buf[1]))
  } else {
    None
  }
}

///|
pub fn surface_revision(h : Int64, ref_ : @engine.SurfaceRef) -> UInt64 {
  if h == 0L || !ref_.is_valid() {
    return 0UL
  }
  nb_host_surface_revision(h, ref_.id, ref_.gen)
}

///|
pub fn surface_release(h : Int64, ref_ : @engine.SurfaceRef) -> Unit {
  if h == 0L || !ref_.is_valid() {
    return
  }
  nb_host_surface_destroy(h, ref_.id, ref_.gen)
}

///|
pub fn surface_upload(
  h : Int64,
  ref_ : @engine.SurfaceRef,
  rect : @engine.PixelRect,
  bytes : FixedArray[Byte],
  offset~ : Int32,
  stride~ : Int32,
) -> Bool {
  h != 0L &&
  ref_.is_valid() &&
  nb_host_surface_upload_pixels(
    h,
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
