///|
#borrow(base_bytes, sidecar_bytes)
extern "C" fn nb_host_offscreen_submit_ext(
  target_handle : Int64,
  base_bytes : FixedArray[Byte],
  base_len : Int32,
  sidecar_bytes : FixedArray[Byte],
  sidecar_len : Int32,
) -> Int32 = "nb_host_offscreen_submit_ext"

///|
extern "C" fn nb_host_offscreen_create(
  app_handle : Int64,
  width_px : Int32,
  height_px : Int32,
) -> Int64 = "nb_host_offscreen_create"

///|
extern "C" fn nb_host_offscreen_destroy(target_handle : Int64) = "nb_host_offscreen_destroy"

///|
#borrow(packet_bytes)
extern "C" fn nb_host_offscreen_submit(
  target_handle : Int64,
  packet_bytes : FixedArray[Byte],
  packet_len : Int32,
) -> Int32 = "nb_host_offscreen_submit"

///|
extern "C" fn nb_host_offscreen_read_pixel(
  target_handle : Int64,
  x_px : Int32,
  y_px : Int32,
) -> UInt32 = "nb_host_offscreen_read_pixel"

///|
#borrow(out_rgba)
extern "C" fn nb_host_offscreen_read_rgba(
  target_handle : Int64,
  out_rgba : FixedArray[Byte],
  out_cap : Int32,
) -> Int32 = "nb_host_offscreen_read_rgba"

///|
#borrow(path_utf8)
extern "C" fn nb_host_offscreen_save_png(
  target_handle : Int64,
  path_utf8 : Bytes,
  path_len : Int32,
) -> Int32 = "nb_host_offscreen_save_png"

///|
pub fn create_target(domain : Int64, w : Int32, h : Int32) -> Int64 {
  if domain == 0L || w <= 0 || h <= 0 {
    0L
  } else {
    nb_host_offscreen_create(domain, w, h)
  }
}

///|
pub fn destroy_target(handle : Int64) -> Unit {
  if handle != 0L {
    nb_host_offscreen_destroy(handle)
  }
}

///|
fn decode_submit_code(code : Int32) -> @engine.SubmitResult {
  match code {
    0 => Accepted
    2 => NeedFull
    3 => NeedReshape
    4 => UnsupportedFeature
    5 => NeedIconRefresh
    _ => Retry
  }
}

///|
pub fn submit_packet(
  handle : Int64,
  packet_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if handle == 0L {
    return Retry
  }
  decode_submit_code(
    nb_host_offscreen_submit(handle, packet_bytes, packet_bytes.length()),
  )
}

///|
pub fn read_pixel(handle : Int64, x_px : Int32, y_px : Int32) -> @nb.Color {
  if handle == 0L {
    @nb.Color::transparent()
  } else {
    Color(nb_host_offscreen_read_pixel(handle, x_px, y_px))
  }
}

///|
/// Read back the entire offscreen target as tightly packed sRGB RGBA8 bytes (`width * height * 4`)
/// using a single GPU blit. Returns an empty array if destroyed or readback fails.
pub fn read_all_rgba(
  handle : Int64,
  width_px : Int32,
  height_px : Int32,
) -> FixedArray[Byte] {
  if handle == 0L || width_px <= 0 || height_px <= 0 {
    return FixedArray::make(0, b'\x00')
  }
  let total_i64 = width_px.to_int64() * height_px.to_int64() * 4L
  if total_i64 <= 0L || total_i64 > 268_435_456L {
    return FixedArray::make(0, b'\x00')
  }
  let total = total_i64.to_int()
  let out = FixedArray::make(total, b'\x00')
  let got = nb_host_offscreen_read_rgba(handle, out, total)
  if got == total {
    out
  } else {
    FixedArray::make(0, b'\x00')
  }
}

///|
pub fn save_png(handle : Int64, path_utf8 : Bytes) -> Bool {
  handle != 0L &&
  path_utf8.length() > 0 &&
  nb_host_offscreen_save_png(handle, path_utf8, path_utf8.length()) != 0
}

///|
pub fn submit_packet_ext(
  handle : Int64,
  base_bytes : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if handle == 0L {
    return Retry
  }
  decode_submit_code(
    nb_host_offscreen_submit_ext(
      handle,
      base_bytes,
      base_bytes.length(),
      sidecar_bytes,
      sidecar_bytes.length(),
    ),
  )
}
