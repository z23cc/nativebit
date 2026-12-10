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
extern "C" fn nb_host_app_caps(app_handle : Int64) -> UInt32 = "nb_host_app_caps"

///|
extern "C" fn nb_host_app_icon_epoch(domain_or_app_handle : Int64) -> UInt32 = "nb_host_app_icon_epoch"

///|
extern "C" fn nb_host_app_bump_icon_epoch(
  domain_or_app_handle : Int64,
) -> UInt32 = "nb_host_app_bump_icon_epoch"

///|
extern "C" fn nb_host_app_shape_count(domain_or_app_handle : Int64) -> Int32 = "nb_host_app_shape_count"

///|
extern "C" fn nb_host_app_icon_count(domain_or_app_handle : Int64) -> Int32 = "nb_host_app_icon_count"

///|
#borrow(name_utf8, out_size_pt2, out_epoch)
extern "C" fn nb_host_register_sf_symbol(
  domain_or_app_handle : Int64,
  name_utf8 : Bytes,
  name_len : Int32,
  point_size : Float,
  weight : Int32,
  out_size_pt2 : FixedArray[Float],
  out_epoch : FixedArray[UInt32],
) -> UInt32 = "nb_host_register_sf_symbol"

///|
#borrow(alpha_bytes, out_epoch)
extern "C" fn nb_host_register_r8_icon(
  domain_or_app_handle : Int64,
  width_px : Int32,
  height_px : Int32,
  alpha_bytes : Bytes,
  alpha_len : Int32,
  out_epoch : FixedArray[UInt32],
) -> UInt32 = "nb_host_register_r8_icon"

///|
extern "C" fn nb_host_release_icon(
  domain_or_app_handle : Int64,
  icon_id : UInt32,
  expected_epoch : UInt32,
) = "nb_host_release_icon"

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
#borrow(base_bytes, sidecar_bytes)
extern "C" fn nb_host_window_submit_ext(
  window_handle : Int64,
  base_bytes : FixedArray[Byte],
  base_len : Int32,
  sidecar_bytes : FixedArray[Byte],
  sidecar_len : Int32,
) -> Int32 = "nb_host_window_submit_ext"

///|
#borrow(title_utf8)
extern "C" fn nb_host_panel_create_isolated(
  app_handle : Int64,
  title_utf8 : Bytes,
  title_len : Int32,
  width_pt : Int32,
  height_pt : Int32,
) -> Int64 = "nb_host_panel_create_isolated"

///|
extern "C" fn nb_host_window_resource_domain(window_handle : Int64) -> Int64 = "nb_host_window_resource_domain"

///|
extern "C" fn nb_host_window_is_key(window_handle : Int64) -> Int32 = "nb_host_window_is_key"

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
#borrow(out_x_pt)
extern "C" fn nb_host_shape_caret_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
  out_x_pt : FixedArray[Float],
) -> Int32 = "nb_host_shape_caret_x"

///|
#borrow(out_utf16)
extern "C" fn nb_host_shape_utf16_for_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
  out_utf16 : FixedArray[Int32],
) -> Int32 = "nb_host_shape_utf16_for_x"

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
extern "C" fn nb_host_window_ime_edit_seq(window_handle : Int64) -> UInt64 = "nb_host_window_ime_edit_seq"

///|
#borrow(text)
extern "C" fn nb_host_window_sync_ime_model(
  window_handle : Int64,
  ime_active : Int32,
  ime_session_id : UInt32,
  confirmed_edit_seq : UInt64,
  text : String,
  text_u16_len : Int32,
  sel_start_u16 : Int32,
  sel_len_u16 : Int32,
  marked_start_u16 : Int32,
  marked_len_u16 : Int32,
) = "nb_host_window_sync_ime_model"

///|
extern "C" fn nb_host_window_sync_ime_geometry(
  window_handle : Int64,
  ime_session_id : UInt32,
  caret_utf16 : Int32,
  caret_x_pt : Float,
  caret_y_pt : Float,
  caret_w_pt : Float,
  caret_h_pt : Float,
  invalidate_coords : Int32,
) = "nb_host_window_sync_ime_geometry"

///|
#borrow(out_meta7)
extern "C" fn nb_host_ime_spill_info(
  app_handle : Int64,
  spill_id : UInt64,
  out_meta7 : FixedArray[Int32],
) -> Int32 = "nb_host_ime_spill_info"

///|
#borrow(out_utf16, out_clauses3)
extern "C" fn nb_host_ime_spill_take(
  app_handle : Int64,
  spill_id : UInt64,
  out_utf16 : FixedArray[Byte],
  utf16_cap : Int32,
  out_clauses3 : FixedArray[UInt32],
  clause_cap : Int32,
) -> Int32 = "nb_host_ime_spill_take"

///|
extern "C" fn nb_host_window_discard_ime(
  window_handle : Int64,
  ime_session_id : UInt32,
) = "nb_host_window_discard_ime"

///|
extern "C" fn nb_host_window_set_cursor(
  window_handle : Int64,
  cursor_kind : Int32,
) = "nb_host_window_set_cursor"

///|
extern "C" fn nb_host_window_metrics_gen(window_handle : Int64) -> UInt32 = "nb_host_window_metrics_gen"

///|
#borrow(rects_xywh)
extern "C" fn nb_host_window_set_drag_rects(
  window_handle : Int64,
  metrics_gen : UInt32,
  rects_xywh : FixedArray[Float],
  rect_count : Int32,
) = "nb_host_window_set_drag_rects"

///|
#borrow(out_insets)
extern "C" fn nb_host_window_get_titlebar_insets(
  window_handle : Int64,
  out_insets : FixedArray[Float],
) -> Int32 = "nb_host_window_get_titlebar_insets"

///|
extern "C" fn nb_host_window_set_unified_titlebar(
  window_handle : Int64,
  enabled : Int32,
) = "nb_host_window_set_unified_titlebar"

///|
#borrow(text)
extern "C" fn nb_host_clipboard_set_utf16(text : String, len : Int32) -> Int32 = "nb_host_clipboard_set_utf16"

///|
#borrow(out_bytes)
extern "C" fn nb_host_clipboard_get_utf16(
  out_bytes : FixedArray[Byte],
  cap_u16 : Int32,
) -> Int32 = "nb_host_clipboard_get_utf16"

///|
#borrow(text)
extern "C" fn nb_host_test_clipboard_set_utf16(
  text : String,
  len : Int32,
) -> Int32 = "nb_host_test_clipboard_set_utf16"

///|
#borrow(out_bytes)
extern "C" fn nb_host_test_clipboard_get_utf16(
  out_bytes : FixedArray[Byte],
  cap_u16 : Int32,
) -> Int32 = "nb_host_test_clipboard_get_utf16"

///|
extern "C" fn nb_host_test_simulate_ime_session(window_handle : Int64) -> Int32 = "nb_host_test_simulate_ime_session"

///|
/// Native macOS cursor shapes controlled via `NSTrackingArea` + `cursorUpdate:` (H3).
#derive(Eq, Debug)
pub(all) enum CursorKind {
  Arrow
  IBeam
  PointingHand
}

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
  let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
    _ => raise EventPollFailed
  } noraise {
    evs => evs
  }
  for ev in events {
    match ev {
      Key(_, _, _, _, _, _, _, _, _, _, interps) =>
        for i = 0; i < interps.length(); i = i + 1 {
          match interps[i] {
            SpillRef(spill_id) =>
              match resolve_ime_spill(self.handle, spill_id) {
                Some(resolved) => interps[i] = resolved
                None => raise EventPollFailed
              }
            _ => ()
          }
        }
      _ => ()
    }
  }
  events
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
  priv win : NativeWindow?
  priv meta_buf : FixedArray[UInt32]
  priv size_buf : FixedArray[Float]
  priv mut ints_buf : FixedArray[Int32]
  priv mut floats_buf : FixedArray[Float]
  priv caret_x_buf : FixedArray[Float]
  priv utf16_idx_buf : FixedArray[Int32]
}

///|
pub fn MacosTextShaper::new(app : AppContext) -> MacosTextShaper {
  {
    app,
    win: None,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    caret_x_buf: FixedArray::make(1, 0.0),
    utf16_idx_buf: FixedArray::make(1, 0),
  }
}

///|
/// Create a `MacosTextShaper` bound to a window's isolated `NbResourceDomain` (e.g. Inspector panel).
/// Resolves the live window on every call and safely returns unavailable after `win.destroy()` or `app.destroy()`.
pub fn MacosTextShaper::for_window(
  app : AppContext,
  win : NativeWindow,
) -> MacosTextShaper {
  {
    app,
    win: Some(win),
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    caret_x_buf: FixedArray::make(1, 0.0),
    utf16_idx_buf: FixedArray::make(1, 0),
  }
}

///|
fn MacosTextShaper::target_handle(self : MacosTextShaper) -> Int64 {
  if self.app.handle == 0L {
    return 0L
  }
  match self.win {
    Some(w) => w.resource_domain_handle()
    None => self.app.handle
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn font_epoch(self) {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_font_epoch(h)
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  let h = self.target_handle()
  if h == 0L {
    return {
      shape_id: 0U,
      font_epoch: 0U,
      width_pt: 0.0,
      height_pt: 0.0,
      lines: [],
    }
  }
  let sid = nb_host_shape_paragraph(
    h,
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
      h,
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
  let h = self.target_handle()
  if h != 0L && shape_id != 0U {
    nb_host_release_shape(h, shape_id)
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  self.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
/// Query logical-`pt` horizontal caret offset for paragraph-absolute `abs_utf16` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range indices.
pub fn MacosTextShaper::caret_x_for_utf16(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
) -> Float? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_caret_x(h, shape_id, line_idx, abs_utf16, self.caret_x_buf) !=
    0 {
    Some(self.caret_x_buf[0])
  } else {
    None
  }
}

///|
/// Query paragraph-absolute UTF-16 offset nearest to horizontal `x_pt` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range `line_idx`.
pub fn MacosTextShaper::utf16_for_x(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_utf16_for_x(h, shape_id, line_idx, x_pt, self.utf16_idx_buf) !=
    0 {
    Some(self.utf16_idx_buf[0])
  } else {
    None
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
    4 => UnsupportedFeature
    5 => NeedIconRefresh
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
    Color(nb_host_offscreen_read_pixel(self.handle, x_px, y_px))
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
    4 => UnsupportedFeature
    5 => NeedIconRefresh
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

///|
/// Monotonic per-window IME edit sequence incremented synchronously on each host IME callback.
pub fn NativeWindow::ime_edit_seq(self : NativeWindow) -> UInt64 {
  if self.handle == 0L {
    0UL
  } else {
    nb_host_window_ime_edit_seq(self.handle)
  }
}

///|
/// Model-channel IME synchronization (called right after `apply + reconcile`, independent of `Retry`).
pub fn NativeWindow::sync_ime_model(
  self : NativeWindow,
  ime_active : Bool,
  ime_session_id : UInt32,
  confirmed_edit_seq : UInt64,
  text : String,
  sel_start_u16 : Int32,
  sel_len_u16 : Int32,
  marked_start_u16 : Int32,
  marked_len_u16 : Int32,
) -> Unit {
  if self.handle == 0L {
    return
  }
  nb_host_window_sync_ime_model(
    self.handle,
    if ime_active {
      1
    } else {
      0
    },
    ime_session_id,
    confirmed_edit_seq,
    text,
    text.length(),
    sel_start_u16,
    sel_len_u16,
    marked_start_u16,
    marked_len_u16,
  )
}

///|
/// Geometry-channel IME synchronization (called strictly after `SubmitResult::Accepted`).
/// `caret_utf16` is the document UTF-16 offset where `caret_rect_pt` was measured (`-1` = unavailable).
pub fn NativeWindow::sync_ime_geometry(
  self : NativeWindow,
  ime_session_id : UInt32,
  caret_utf16 : Int32,
  caret_rect_pt : @nb.Rect,
  invalidate_coords~ : Bool = false,
) -> Unit {
  if self.handle == 0L {
    return
  }
  nb_host_window_sync_ime_geometry(
    self.handle,
    ime_session_id,
    caret_utf16,
    caret_rect_pt.x,
    caret_rect_pt.y,
    caret_rect_pt.w,
    caret_rect_pt.h,
    if invalidate_coords {
      1
    } else {
      0
    },
  )
}

///|
/// Explicitly discard active IME composition for `ime_session_id` (0 = unconditional).
pub fn NativeWindow::discard_ime(
  self : NativeWindow,
  ime_session_id : UInt32,
) -> Unit {
  if self.handle != 0L {
    nb_host_window_discard_ime(self.handle, ime_session_id)
  }
}

///|
pub fn NativeWindow::set_cursor(self : NativeWindow, kind : CursorKind) -> Unit {
  if self.handle == 0L {
    return
  }
  let raw = match kind {
    Arrow => 0
    IBeam => 1
    PointingHand => 2
  }
  nb_host_window_set_cursor(self.handle, raw)
}

///|
pub fn NativeWindow::metrics_gen(self : NativeWindow) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_window_metrics_gen(self.handle)
  }
}

///|
/// Publish versioned titlebar drag rectangles in flipped view `pt` (ignored if `metrics_gen` is stale).
pub fn NativeWindow::set_drag_rects(
  self : NativeWindow,
  metrics_gen : UInt32,
  rects : Array[@nb.Rect],
) -> Unit {
  if self.handle == 0L {
    return
  }
  let n = rects.length()
  if n == 0 {
    let empty : FixedArray[Float] = FixedArray::make(0, 0.0)
    nb_host_window_set_drag_rects(self.handle, metrics_gen, empty, 0)
    return
  }
  let flat : FixedArray[Float] = FixedArray::make(n * 4, 0.0)
  for i = 0; i < n; i = i + 1 {
    let r = rects[i]
    flat[i * 4 + 0] = r.x
    flat[i * 4 + 1] = r.y
    flat[i * 4 + 2] = r.w
    flat[i * 4 + 3] = r.h
  }
  nb_host_window_set_drag_rects(self.handle, metrics_gen, flat, n)
}

///|
/// Query `(titlebar_h_pt, traffic_safe_left_pt)` dynamically from `NSWindow.contentLayoutRect` (H4).
pub fn NativeWindow::titlebar_insets(self : NativeWindow) -> (Float, Float) {
  if self.handle == 0L {
    return (0.0, 0.0)
  }
  let out : FixedArray[Float] = FixedArray::make(2, 0.0)
  if nb_host_window_get_titlebar_insets(self.handle, out) != 0 {
    (out[0], out[1])
  } else {
    (0.0, 0.0)
  }
}

///|
pub fn NativeWindow::set_unified_titlebar(
  self : NativeWindow,
  enabled : Bool,
) -> Unit {
  if self.handle != 0L {
    nb_host_window_set_unified_titlebar(
      self.handle,
      if enabled {
        1
      } else {
        0
      },
    )
  }
}

///|
/// Headless-safe synthetic IME session driver used by P2.1 exit-gate verification.
pub fn NativeWindow::test_simulate_ime_session(self : NativeWindow) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_test_simulate_ime_session(self.handle)
  }
}

///|
pub fn clipboard_set_text(text : String) -> Bool {
  nb_host_clipboard_set_utf16(text, text.length()) != 0
}

///|
fn decode_utf16_le_bytes(buf : FixedArray[Byte], count : Int32) -> String {
  if count <= 0 {
    return ""
  }
  let sb = StringBuilder()
  let mut i = 0
  while i < count {
    let cu = buf[i * 2].to_int() | (buf[i * 2 + 1].to_int() << 8)
    if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < count {
      let lo = buf[(i + 1) * 2].to_int() | (buf[(i + 1) * 2 + 1].to_int() << 8)
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
        sb.write_char(Int32::unsafe_to_char(cp))
        i = i + 2
        continue
      }
    }
    if cu >= 0xD800 && cu <= 0xDFFF {
      sb.write_char('\u{FFFD}')
    } else {
      sb.write_char(Int32::unsafe_to_char(cu))
    }
    i = i + 1
  }
  sb.to_string()
}

///|
fn resolve_ime_spill(
  app_handle : Int64,
  spill_id : UInt64,
) -> @engine.KeyInterp? {
  let meta : FixedArray[Int32] = FixedArray::make(7, 0)
  if nb_host_ime_spill_info(app_handle, spill_id, meta) == 0 {
    return None
  }
  let kind = meta[0]
  let repl_start = meta[1]
  let repl_len = meta[2]
  let sel_start = meta[3]
  let sel_len = meta[4]
  let ulen = meta[5]
  let cl_count = meta[6]
  if ulen < 0 || ulen > 0x3FFFFFFF || cl_count < 0 || cl_count > 0x1FFFFFFF {
    return None
  }
  let utf16_buf : FixedArray[Byte] = FixedArray::make(ulen * 2, b'\x00')
  let cl_buf : FixedArray[UInt32] = FixedArray::make(cl_count * 3, 0U)
  if nb_host_ime_spill_take(
      app_handle, spill_id, utf16_buf, ulen, cl_buf, cl_count,
    ) ==
    0 {
    return None
  }
  let text = decode_utf16_le_bytes(utf16_buf, ulen)
  match kind {
    0 => Some(InsertText(repl_start, repl_len, text))
    2 => {
      let clauses : Array[@engine.MarkedClause] = Array(capacity=cl_count)
      for i = 0; i < cl_count; i = i + 1 {
        clauses.push({
          start: cl_buf[i * 3 + 0],
          len: cl_buf[i * 3 + 1],
          style: cl_buf[i * 3 + 2],
        })
      }
      Some(
        SetMarkedText(repl_start, repl_len, sel_start, sel_len, text, clauses),
      )
    }
    _ => None
  }
}

///|
fn read_pasteboard_utf16(
  read_fn : (FixedArray[Byte], Int32) -> Int32,
) -> String {
  let empty : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let mut need = read_fn(empty, 0)
  // Guard `need * 2` against Int32 overflow (> 0x3FFFFFFF UTF-16 units)
  if need <= 0 || need > 0x3FFFFFFF {
    return ""
  }
  let mut attempts = 0
  let mut buf : FixedArray[Byte] = FixedArray::make(need * 2, b'\x00')
  let mut count = 0
  while attempts < 4 {
    let actual = read_fn(buf, need)
    if actual <= 0 {
      return ""
    }
    if actual <= need {
      count = actual
      break
    }
    if actual > 0x3FFFFFFF {
      return ""
    }
    need = actual
    buf = FixedArray::make(need * 2, b'\x00')
    attempts = attempts + 1
  }
  // Only decode when a read actually populated `buf` (never decode an unread zeroed buffer).
  decode_utf16_le_bytes(buf, count)
}

///|
pub fn clipboard_get_text() -> String {
  read_pasteboard_utf16(fn(buf, cap) { nb_host_clipboard_get_utf16(buf, cap) })
}

///|
/// Test-only pasteboard writer backed by a private named `NSPasteboard` (never touches user clipboard).
pub fn test_clipboard_set_text(text : String) -> Bool {
  nb_host_test_clipboard_set_utf16(text, text.length()) != 0
}

///|
/// Test-only pasteboard reader backed by a private named `NSPasteboard` (never touches user clipboard).
pub fn test_clipboard_get_text() -> String {
  read_pasteboard_utf16(fn(buf, cap) {
    nb_host_test_clipboard_get_utf16(buf, cap)
  })
}

///|
fn string_to_utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for ch in s {
    let cp = ch.to_int()
    if cp <= 0x7F {
      out.push(cp.to_byte())
    } else if cp <= 0x7FF {
      out.push((0xC0 | (cp >> 6)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else if cp <= 0xFFFF {
      out.push((0xE0 | (cp >> 12)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else {
      out.push((0xF0 | (cp >> 18)).to_byte())
      out.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out)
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
pub fn AppContext::caps(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    @engine.host_cap_none
  } else {
    nb_host_app_caps(self.handle)
  }
}

///|
pub fn AppContext::icon_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_icon_epoch(self.handle)
  }
}

///|
pub fn AppContext::bump_icon_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_bump_icon_epoch(self.handle)
  }
}

///|
pub fn AppContext::shape_count(self : AppContext) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_app_shape_count(self.handle)
  }
}

///|
pub fn AppContext::icon_count(self : AppContext) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_app_icon_count(self.handle)
  }
}

///|
/// Native macOS `@engine.IconPort` supporting SF Symbols (RGBA8 alpha-extracted) and `RawR8` masks,
/// bound either to `app.mainDomain` or to an isolated window/panel `NbResourceDomain`.
pub struct MacosIconPort {
  priv app : AppContext
  priv win : NativeWindow?
  priv raw_specs : Map[UInt64, (Int32, Int32, Bytes)]
  priv size_buf : FixedArray[Float]
  priv epoch_buf : FixedArray[UInt32]
}

///|
pub fn MacosIconPort::new(app : AppContext) -> MacosIconPort {
  {
    app,
    win: None,
    raw_specs: Map([]),
    size_buf: FixedArray::make(2, 0.0),
    epoch_buf: FixedArray::make(1, 0U),
  }
}

///|
pub fn MacosIconPort::for_window(
  app : AppContext,
  win : NativeWindow,
) -> MacosIconPort {
  {
    app,
    win: Some(win),
    raw_specs: Map([]),
    size_buf: FixedArray::make(2, 0.0),
    epoch_buf: FixedArray::make(1, 0U),
  }
}

///|
fn MacosIconPort::target_handle(self : MacosIconPort) -> Int64 {
  if self.app.handle == 0L {
    return 0L
  }
  match self.win {
    Some(w) => w.resource_domain_handle()
    None => self.app.handle
  }
}

///|
pub fn MacosIconPort::register_raw_r8(
  self : MacosIconPort,
  key : UInt64,
  width_px : Int32,
  height_px : Int32,
  alpha : Bytes,
) -> Bool {
  if width_px <= 0 || height_px <= 0 {
    return false
  }
  if alpha.length().to_int64() != width_px.to_int64() * height_px.to_int64() {
    return false
  }
  self.raw_specs[key] = (width_px, height_px, alpha)
  true
}

///|
pub fn MacosIconPort::bump_icon_epoch(self : MacosIconPort) -> UInt32 {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_bump_icon_epoch(h)
  }
}

///|
pub fn MacosIconPort::icon_count(self : MacosIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_icon_count(h)
  }
}

///|
pub fn MacosIconPort::shape_count(self : MacosIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_shape_count(h)
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn icon_epoch(self) {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_icon_epoch(h)
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn resolve_icon(self, source) {
  let h = self.target_handle()
  if h == 0L {
    return None
  }
  self.epoch_buf[0] = 0U
  match source {
    SfSymbol(name, point_size_pt, weight) => {
      let utf8 = string_to_utf8_bytes(name)
      if utf8.length() <= 0 {
        return None
      }
      let iid = nb_host_register_sf_symbol(
        h,
        utf8,
        utf8.length(),
        point_size_pt,
        weight,
        self.size_buf,
        self.epoch_buf,
      )
      if iid == 0U {
        None
      } else {
        Some({
          icon_id: iid,
          icon_epoch: self.epoch_buf[0],
          width_pt: self.size_buf[0],
          height_pt: self.size_buf[1],
        })
      }
    }
    RawR8(key) =>
      match self.raw_specs.get(key) {
        Some((w_px, h_px, alpha)) => {
          let iid = nb_host_register_r8_icon(
            h,
            w_px,
            h_px,
            alpha,
            alpha.length(),
            self.epoch_buf,
          )
          if iid == 0U {
            None
          } else {
            Some({
              icon_id: iid,
              icon_epoch: self.epoch_buf[0],
              width_pt: Float::from_int(w_px),
              height_pt: Float::from_int(h_px),
            })
          }
        }
        None => None
      }
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  let h = self.target_handle()
  if h != 0L && icon_id != 0U {
    nb_host_release_icon(h, icon_id, expected_epoch)
  }
}

///|
pub fn OffscreenTarget::new_for_window(
  win : NativeWindow,
  width_px : Int32,
  height_px : Int32,
) -> OffscreenTarget raise HostError {
  let dh = win.resource_domain_handle()
  guard dh != 0L && width_px > 0 && height_px > 0 else {
    raise TargetInitFailed
  }
  let handle = nb_host_offscreen_create(dh, width_px, height_px)
  guard handle != 0L else { raise TargetInitFailed }
  { handle, width_px, height_px, }
}

///|
pub fn OffscreenTarget::submit_packet_ext(
  self : OffscreenTarget,
  base_bytes : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if self.handle == 0L {
    return Retry
  }
  decode_submit_code(
    nb_host_offscreen_submit_ext(
      self.handle,
      base_bytes,
      base_bytes.length(),
      sidecar_bytes,
      sidecar_bytes.length(),
    ),
  )
}

///|
/// Create a non-activating `NSPanel` backed by an isolated `NbResourceDomain` (sharing `app`'s
/// single process-wide AppKit event pump and IME focus barrier).
pub fn NativeWindow::new_inspector_panel(
  app : AppContext,
  title_utf8 : Bytes,
  width_pt : Int32,
  height_pt : Int32,
) -> NativeWindow raise HostError {
  guard app.handle != 0L && width_pt > 0 && height_pt > 0 else {
    raise WindowInitFailed
  }
  let handle = nb_host_panel_create_isolated(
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
pub fn NativeWindow::resource_domain_handle(self : NativeWindow) -> Int64 {
  if self.handle == 0L {
    0L
  } else {
    nb_host_window_resource_domain(self.handle)
  }
}

///|
pub fn NativeWindow::is_key(self : NativeWindow) -> Bool {
  self.handle != 0L && nb_host_window_is_key(self.handle) != 0
}

///|
pub fn NativeWindow::submit_packet_ext(
  self : NativeWindow,
  base_bytes : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if self.handle == 0L {
    return Retry
  }
  decode_submit_code(
    nb_host_window_submit_ext(
      self.handle,
      base_bytes,
      base_bytes.length(),
      sidecar_bytes,
      sidecar_bytes.length(),
    ),
  )
}
