///|
fn host_register_icon(
  w : Int32,
  h : Int32,
  alpha : String,
  len : Int32,
  epoch : UInt32,
) -> UInt32 = "host" "register_r8_icon"

///|
fn host_release_icon(id : UInt32, epoch : UInt32) -> Unit = "host" "release_icon"

///|
pub struct WebIconPort {
  priv mut epoch : UInt32
  priv raw_masks : Map[UInt64, (Int32, Int32, Bytes)]
}

///|
pub fn WebIconPort::new() -> WebIconPort {
  { epoch: 1U, raw_masks: Map([]), }
}

///|
pub fn WebIconPort::register_raw_r8(
  self : WebIconPort,
  key : UInt64,
  w : Int32,
  h : Int32,
  alpha : Bytes,
) -> Bool {
  guard w > 0 &&
    h > 0 &&
    w.to_int64() * h.to_int64() == alpha.length().to_int64() else {
    return false
  }
  self.raw_masks[key] = (w, h, alpha)
  true
}

///|
pub fn WebIconPort::refresh(self : WebIconPort) -> Unit {
  self.epoch = self.epoch + 1U
}

///|
pub impl @engine.IconPort for WebIconPort with fn icon_epoch(self) {
  self.epoch
}

///|
pub impl @engine.IconPort for WebIconPort with fn resolve_icon(self, source) {
  guard source is RawR8(key) && self.raw_masks.get(key) is Some((w, h, alpha)) else {
    return None
  }
  let id = host_register_icon(
    w,
    h,
    pack_bytes_view_u16(alpha[:]),
    alpha.length(),
    self.epoch,
  )
  if id == 0U {
    None
  } else {
    Some({
      icon_id: id,
      icon_epoch: self.epoch,
      width_pt: Float::from_int(w),
      height_pt: Float::from_int(h),
    })
  }
}

///|
pub impl @engine.IconPort for WebIconPort with fn release_icon(_, id, epoch) {
  host_release_icon(id, epoch)
}

///|
fn host_surface_alive(id : UInt32, gen : UInt32) -> Int32 = "host" "surface_is_alive"

///|
fn host_surface_w(id : UInt32, gen : UInt32) -> Int32 = "host" "surface_size_w"

///|
fn host_surface_h(id : UInt32, gen : UInt32) -> Int32 = "host" "surface_size_h"

///|
fn host_surface_revision(id : UInt32, gen : UInt32) -> UInt32 = "host" "surface_revision"

///|
pub struct WebSurfacePort {}

///|
pub fn WebSurfacePort::new() -> WebSurfacePort {
  WebSurfacePort::{ }
}

///|
pub impl @engine.SurfacePort for WebSurfacePort with fn is_alive(_, surface) {
  surface.is_valid() && host_surface_alive(surface.id, surface.gen) == 1
}

///|
pub impl @engine.SurfacePort for WebSurfacePort with fn size_px(self, surface) {
  guard @engine.SurfacePort::is_alive(self, surface) else { return None }
  Some(
    (
      host_surface_w(surface.id, surface.gen),
      host_surface_h(surface.id, surface.gen),
    ),
  )
}

///|
pub impl @engine.SurfacePort for WebSurfacePort with fn revision(_, surface) {
  if surface.is_valid() {
    host_surface_revision(surface.id, surface.gen).to_uint64()
  } else {
    0UL
  }
}

///|
pub impl @engine.SurfacePort for WebSurfacePort with fn release(_, _) {
  ()
}
