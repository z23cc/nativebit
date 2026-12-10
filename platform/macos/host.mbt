///|
extern "C" fn nb_host_arc() -> Int32 = "nb_host_arc"

///|
extern "C" fn nb_host_app_create() -> Int64 = "nb_host_app_create"

///|
extern "C" fn nb_host_app_destroy(app_handle : Int64) = "nb_host_app_destroy"

///|
extern "C" fn nb_host_app_metal_available(app_handle : Int64) -> Int32 = "nb_host_app_metal_available"

///|
extern "C" fn nb_host_app_gpu_is_uma(app_handle : Int64) -> Int32 = "nb_host_app_gpu_is_uma"

///|
extern "C" fn nb_host_app_font_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_font_epoch"

///|
extern "C" fn nb_host_app_bump_font_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_bump_font_epoch"

///|
extern "C" fn nb_host_app_configure_atlas(
  app_handle : Int64,
  atlas_dim : Int32,
  max_pages : Int32,
) -> Int32 = "nb_host_app_configure_atlas"

///|
extern "C" fn nb_host_app_atlas_evictions(app_handle : Int64) -> UInt32 = "nb_host_app_atlas_evictions"

///|
#borrow(text, out_meta, out_size)
extern "C" fn nb_host_shape_paragraph(
  app_handle : Int64,
  text : String,
  utf16_len : Int32,
  font_size_pt : Float,
  max_w_pt : Float,
  out_meta : FixedArray[UInt32],
  out_size : FixedArray[Float],
) -> UInt32 = "nb_host_shape_paragraph"

///|
#borrow(out_ints, out_floats)
extern "C" fn nb_host_shape_read_lines(
  app_handle : Int64,
  shape_id : UInt32,
  out_ints : FixedArray[Int32],
  out_floats : FixedArray[Float],
  capacity : Int32,
) -> Int32 = "nb_host_shape_read_lines"

///|
extern "C" fn nb_host_release_shape(app_handle : Int64, shape_id : UInt32) = "nb_host_release_shape"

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
extern "C" fn nb_host_now_ns() -> UInt64 = "nb_host_now_ns"

///|
#borrow(title_utf8)
extern "C" fn nb_host_window_create(
  app_handle : Int64,
  title_utf8 : Bytes,
  title_len : Int32,
  width_pt : Int32,
  height_pt : Int32,
) -> Int64 = "nb_host_window_create"

///|
extern "C" fn nb_host_window_destroy(window_handle : Int64) = "nb_host_window_destroy"

///|
extern "C" fn nb_host_window_show(window_handle : Int64) = "nb_host_window_show"

///|
extern "C" fn nb_host_window_id(window_handle : Int64) -> UInt32 = "nb_host_window_id"

///|
#borrow(out_px_wh, out_scale)
extern "C" fn nb_host_window_get_metrics(
  window_handle : Int64,
  out_px_wh : FixedArray[Int32],
  out_scale : FixedArray[Float],
) -> Int32 = "nb_host_window_get_metrics"

///|
#borrow(packet_bytes)
extern "C" fn nb_host_window_submit(
  window_handle : Int64,
  packet_bytes : FixedArray[Byte],
  packet_len : Int32,
) -> Int32 = "nb_host_window_submit"

///|
#borrow(out_buf)
extern "C" fn nb_host_poll_events(
  app_handle : Int64,
  wait_ms : Int32,
  out_buf : FixedArray[Byte],
  out_cap : Int32,
) -> Int32 = "nb_host_poll_events"

///|
extern "C" fn nb_host_test_enqueue_sample_events(
  app_handle : Int64,
  window_id : UInt32,
) -> Int32 = "nb_host_test_enqueue_sample_events"

///|
#derive(Eq, Debug)
pub suberror HostError {
  ArcDisabled
  AppInitFailed
  TargetInitFailed
  WindowInitFailed
  EventPollFailed
  SavePngFailed
}

///|
extern "C" fn nb_host_set_live_resize_callback(
  app_handle : Int64,
  cb : FuncRef[(Int64) -> Unit],
) = "nb_host_set_live_resize_callback"

///|
extern "C" fn nb_host_clear_live_resize_callback(app_handle : Int64) = "nb_host_clear_live_resize_callback"

///|
let active_live_resize_hooks : Map[Int64, () -> Unit] = Map([])

///|
fn nb_live_resize_trampoline(app_handle : Int64) -> Unit {
  match active_live_resize_hooks.get(app_handle) {
    Some(cb) => cb()
    None => ()
  }
}

///|
/// Opaque handle to a macOS host `AppContext` (zero global singleton).
pub struct AppContext {
  priv mut handle : Int64
  priv mut poll_buf : FixedArray[Byte]
  priv mut resize_poll_buf : FixedArray[Byte]
  priv mut in_poll : Bool
}

///|
/// Returns `true` iff `libnb_host_macos.a` was compiled with `-fobjc-arc`.
pub fn host_arc_enabled() -> Bool {
  nb_host_arc() == 1
}

///|
pub fn AppContext::new() -> AppContext raise HostError {
  guard nb_host_arc() == 1 else { raise ArcDisabled }
  let handle = nb_host_app_create()
  guard handle != 0L else { raise AppInitFailed }
  {
    handle,
    poll_buf: FixedArray::make(65536, b'\x00'),
    resize_poll_buf: FixedArray::make(4096, b'\x00'),
    in_poll: false,
  }
}

///|
pub fn AppContext::is_alive(self : AppContext) -> Bool {
  self.handle != 0L
}

///|
pub fn AppContext::metal_available(self : AppContext) -> Bool {
  if self.handle == 0L {
    false
  } else {
    nb_host_app_metal_available(self.handle) != 0
  }
}

///|
pub fn AppContext::gpu_is_uma(self : AppContext) -> Bool {
  if self.handle == 0L {
    false
  } else {
    nb_host_app_gpu_is_uma(self.handle) != 0
  }
}

///|
pub fn AppContext::font_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_font_epoch(self.handle)
  }
}

///|
pub fn AppContext::bump_font_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_bump_font_epoch(self.handle)
  }
}

///|
/// Configure per-AppContext atlas dimensions and page cap before first glyph rasterization.
pub fn AppContext::configure_atlas(
  self : AppContext,
  atlas_dim : Int32,
  max_pages : Int32,
) -> Bool {
  if self.handle == 0L {
    false
  } else {
    nb_host_app_configure_atlas(self.handle, atlas_dim, max_pages) != 0
  }
}

///|
/// Number of LRU atlas page evictions performed on this AppContext.
pub fn AppContext::atlas_evictions(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_atlas_evictions(self.handle)
  }
}

///|
/// Monotonic host timestamp in nanoseconds (`CLOCK_UPTIME_RAW`).
pub fn host_now_ns() -> UInt64 {
  nb_host_now_ns()
}

///|
/// Pull-based drain of the C→MoonBit binary event ring (`wait_ms < 0` blocks with 0% idle CPU once
/// `NSApp` is bootstrapped by window creation; returns immediately with `[]` before any window exists).
/// Reuses an internal buffer (0 bytes allocated on empty wakes, zero intermediate copy on decode).
/// Optional `on_live_resize` is invoked strictly on the main thread during macOS modal window-border
/// live resize (coalesced before CoreAnimation's transaction commit, non-reentrant).
pub fn AppContext::poll_events(
  self : AppContext,
  wait_ms~ : Int32 = 0,
  on_live_resize? : () -> Unit,
) -> Array[@engine.HostEvent] raise HostError {
  if self.handle == 0L {
    return []
  }
  let nested = self.in_poll
  if !nested {
    self.in_poll = true
  }
  let prev_hook = active_live_resize_hooks.get(self.handle)
  let hooked = match on_live_resize {
    Some(cb) => {
      active_live_resize_hooks[self.handle] = cb
      nb_host_set_live_resize_callback(self.handle, fn(h) {
        nb_live_resize_trampoline(h)
      })
      true
    }
    None => false
  }

  let mut cur_wait = wait_ms
  let mut n : Int32 = -1
  let mut used_buf = if nested { self.resize_poll_buf } else { self.poll_buf }
  let mut attempts = 0
  while attempts < 6 {
    used_buf = if nested { self.resize_poll_buf } else { self.poll_buf }
    n = nb_host_poll_events(self.handle, cur_wait, used_buf, used_buf.length())
    if n == -2 {
      // NB_POLL_BUFFER_TOO_SMALL: future-proof growth up to 1 MiB (v1 max record is 65535B)
      let next_cap = used_buf.length() * 2
      if next_cap > 1048576 {
        break
      }
      let grown = FixedArray::make(next_cap, b'\x00')
      if nested {
        self.resize_poll_buf = grown
      } else {
        self.poll_buf = grown
      }
      cur_wait = 0
      attempts = attempts + 1
      continue
    }
    break
  }

  if hooked {
    match prev_hook {
      Some(old) => active_live_resize_hooks[self.handle] = old
      None => {
        active_live_resize_hooks.remove(self.handle)
        nb_host_clear_live_resize_callback(self.handle)
      }
    }
  }
  if !nested {
    self.in_poll = false
  }

  guard n >= 0 else { raise EventPollFailed }
  if n == 0 {
    return []
  }
  try @engine.decode_event_ring(used_buf, byte_len=n) catch {
    _ => raise EventPollFailed
  } noraise {
    events => events
  }
}

///|
/// Headless-safe helper that enqueues 4 sample C binary events for round-trip verification.
pub fn AppContext::test_enqueue_sample_events(
  self : AppContext,
  window_id : UInt32,
) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_test_enqueue_sample_events(self.handle, window_id)
  }
}

///|
pub fn AppContext::destroy(self : AppContext) -> Unit {
  if self.handle != 0L {
    active_live_resize_hooks.remove(self.handle)
    nb_host_clear_live_resize_callback(self.handle)
    nb_host_app_destroy(self.handle)
    self.handle = 0L
  }
}

///|
/// CoreText scale-independent logical `pt` implementation of `@engine.TextLayoutPort`.
/// Reuses internal FFI scratch buffers across `shape_paragraph` calls to avoid per-shape allocations.
pub struct MacosTextShaper {
  priv app : AppContext
  priv meta_buf : FixedArray[UInt32]
  priv size_buf : FixedArray[Float]
  priv mut ints_buf : FixedArray[Int32]
  priv mut floats_buf : FixedArray[Float]
}

///|
pub fn MacosTextShaper::new(app : AppContext) -> MacosTextShaper {
  {
    app,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn font_epoch(self) {
  self.app.font_epoch()
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  if self.app.handle == 0L {
    return {
      shape_id: 0U,
      font_epoch: 0U,
      width_pt: 0.0,
      height_pt: 0.0,
      lines: [],
    }
  }
  let sid = nb_host_shape_paragraph(
    self.app.handle,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    self.meta_buf,
    self.size_buf,
  )
  let epoch = self.meta_buf[1]
  let line_count = self.meta_buf[2].reinterpret_as_int()
  let lines : Array[@engine.ShapedLine] = Array(
    capacity=if line_count > 0 { line_count } else { 0 },
  )
  if sid != 0U && line_count > 0 {
    let need_ints = line_count * 2
    if self.ints_buf.length() < need_ints {
      self.ints_buf = FixedArray::make(need_ints, 0)
    }
    let need_floats = line_count * 9
    if self.floats_buf.length() < need_floats {
      self.floats_buf = FixedArray::make(need_floats, 0.0)
    }
    let written = nb_host_shape_read_lines(
      self.app.handle,
      sid,
      self.ints_buf,
      self.floats_buf,
      line_count,
    )
    for i = 0; i < written; i = i + 1 {
      let ioff = i * 2
      let foff = i * 9
      lines.push({
        utf16_start: self.ints_buf[ioff],
        utf16_len: self.ints_buf[ioff + 1],
        width_pt: self.floats_buf[foff],
        ascent_pt: self.floats_buf[foff + 1],
        descent_pt: self.floats_buf[foff + 2],
        leading_pt: self.floats_buf[foff + 3],
        baseline_y_pt: self.floats_buf[foff + 4],
        ink_left_pt: self.floats_buf[foff + 5],
        ink_top_pt: self.floats_buf[foff + 6],
        ink_right_pt: self.floats_buf[foff + 7],
        ink_bottom_pt: self.floats_buf[foff + 8],
      })
    }
  }
  {
    shape_id: sid,
    font_epoch: epoch,
    width_pt: self.size_buf[0],
    height_pt: self.size_buf[1],
    lines,
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn release_shape(
  self,
  shape_id,
) {
  if self.app.handle != 0L && shape_id != 0U {
    nb_host_release_shape(self.app.handle, shape_id)
  }
}

///|
/// Offscreen Metal `BGRA8Unorm_sRGB` render target for NBFP v1 verification and `--snap`.
pub struct OffscreenTarget {
  priv mut handle : Int64
  priv width_px : Int32
  priv height_px : Int32
}

///|
pub fn OffscreenTarget::new(
  app : AppContext,
  width_px : Int32,
  height_px : Int32,
) -> OffscreenTarget raise HostError {
  guard app.handle != 0L && width_px > 0 && height_px > 0 else {
    raise TargetInitFailed
  }
  let handle = nb_host_offscreen_create(app.handle, width_px, height_px)
  guard handle != 0L else { raise TargetInitFailed }
  { handle, width_px, height_px, }
}

///|
pub fn OffscreenTarget::submit_packet(
  self : OffscreenTarget,
  packet_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if self.handle == 0L {
    return Retry
  }
  match
    nb_host_offscreen_submit(self.handle, packet_bytes, packet_bytes.length()) {
    0 => Accepted
    2 => NeedFull
    3 => NeedReshape
    _ => Retry
  }
}

///|
pub fn OffscreenTarget::read_pixel(
  self : OffscreenTarget,
  x_px : Int32,
  y_px : Int32,
) -> @nb.Color {
  if self.handle == 0L {
    @nb.Color::transparent()
  } else {
    @nb.Color(nb_host_offscreen_read_pixel(self.handle, x_px, y_px))
  }
}

///|
/// Read back the entire offscreen target as tightly packed sRGB RGBA8 bytes (`width * height * 4`)
/// using a single GPU blit. Returns an empty array if destroyed or readback fails.
pub fn OffscreenTarget::read_all_rgba(
  self : OffscreenTarget,
) -> FixedArray[Byte] {
  if self.handle == 0L || self.width_px <= 0 || self.height_px <= 0 {
    return FixedArray::make(0, b'\x00')
  }
  let total_i64 = self.width_px.to_int64() * self.height_px.to_int64() * 4L
  if total_i64 <= 0L || total_i64 > 268_435_456L {
    return FixedArray::make(0, b'\x00')
  }
  let total = total_i64.to_int()
  let out = FixedArray::make(total, b'\x00')
  let got = nb_host_offscreen_read_rgba(self.handle, out, total)
  if got == total {
    out
  } else {
    FixedArray::make(0, b'\x00')
  }
}

///|
pub fn OffscreenTarget::save_png(
  self : OffscreenTarget,
  path_utf8 : Bytes,
) -> Unit raise HostError {
  guard self.handle != 0L && path_utf8.length() > 0 else { raise SavePngFailed }
  guard nb_host_offscreen_save_png(self.handle, path_utf8, path_utf8.length()) !=
    0 else {
    raise SavePngFailed
  }
}

///|
pub fn OffscreenTarget::destroy(self : OffscreenTarget) -> Unit {
  if self.handle != 0L {
    nb_host_offscreen_destroy(self.handle)
    self.handle = 0L
  }
}

///|
/// Live interactive macOS `NSWindow` + `CAMetalLayer` (zero `waitUntilCompleted`, zero re-entry).
pub struct NativeWindow {
  priv mut handle : Int64
  priv id : UInt32
}

///|
pub fn NativeWindow::new(
  app : AppContext,
  title_utf8 : Bytes,
  width_pt : Int32,
  height_pt : Int32,
) -> NativeWindow raise HostError {
  guard app.handle != 0L && width_pt > 0 && height_pt > 0 else {
    raise WindowInitFailed
  }
  let handle = nb_host_window_create(
    app.handle,
    title_utf8,
    title_utf8.length(),
    width_pt,
    height_pt,
  )
  guard handle != 0L else { raise WindowInitFailed }
  let id = nb_host_window_id(handle)
  { handle, id, }
}

///|
pub fn NativeWindow::window_id(self : NativeWindow) -> UInt32 {
  self.id
}

///|
pub fn NativeWindow::show(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_window_show(self.handle)
  }
}

///|
pub fn NativeWindow::metrics(self : NativeWindow) -> (Int32, Int32, Float) {
  if self.handle == 0L {
    return (0, 0, 1.0)
  }
  let wh : FixedArray[Int32] = FixedArray::make(2, 0)
  let sc : FixedArray[Float] = FixedArray::make(1, 1.0)
  let ok = nb_host_window_get_metrics(self.handle, wh, sc)
  if ok == 0 {
    (0, 0, 1.0)
  } else {
    (wh[0], wh[1], sc[0])
  }
}

///|
pub fn NativeWindow::submit_packet(
  self : NativeWindow,
  packet_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if self.handle == 0L {
    return Retry
  }
  match
    nb_host_window_submit(self.handle, packet_bytes, packet_bytes.length()) {
    0 => Accepted
    2 => NeedFull
    3 => NeedReshape
    _ => Retry
  }
}

///|
pub fn NativeWindow::destroy(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_window_destroy(self.handle)
    self.handle = 0L
  }
}
