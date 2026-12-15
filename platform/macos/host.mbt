///|
extern "C" fn nb_host_arc() -> Int32 = "nb_host_arc"

///|
#borrow(out6)
extern "C" fn nb_host_protocol_versions(out6 : FixedArray[UInt32]) -> Int32 = "nb_host_protocol_versions"

///|
extern "C" fn nb_host_shell_caps(app_handle : Int64) -> UInt32 = "nb_host_shell_caps"

///|
extern "C" fn nb_host_primary_mod(app_handle : Int64) -> UInt32 = "nb_host_primary_mod"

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
#borrow(text, spans, out_meta, out_size)
extern "C" fn nb_host_shape_code(
  app_handle : Int64,
  text : String,
  utf16_len : Int32,
  font_size_pt : Float,
  max_w_pt : Float,
  spans : FixedArray[UInt32],
  span_count : Int32,
  out_meta : FixedArray[UInt32],
  out_size : FixedArray[Float],
) -> UInt32 = "nb_host_shape_code"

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
extern "C" fn nb_host_release_shape_epoch(
  domain_or_app_handle : Int64,
  shape_id : UInt32,
  expected_font_epoch : UInt32,
) = "nb_host_release_shape_epoch"

///|
#borrow(title_utf8)
extern "C" fn nb_host_window_create_ex(
  app_handle : Int64,
  role : UInt32,
  domain_policy : UInt32,
  owner_window_id : UInt32,
  title_utf8 : Bytes,
  title_len : Int32,
  width_pt : Int32,
  height_pt : Int32,
) -> Int64 = "nb_host_window_create_ex"

///|
#borrow(out_entries_u64)
extern "C" fn nb_host_peek_dispatch(
  app_handle : Int64,
  wait_ms : Int32,
  out_entries_u64 : FixedArray[UInt64],
  max_entries : Int32,
) -> Int32 = "nb_host_peek_dispatch"

///|
extern "C" fn nb_host_consume_dispatch_entry(
  app_handle : Int64,
  channel : UInt32,
  payload_handle : UInt64,
) = "nb_host_consume_dispatch_entry"

///|
#borrow(out_buf, out_req_bytes)
extern "C" fn nb_host_take_event_group(
  app_handle : Int64,
  group_handle : UInt64,
  out_buf : FixedArray[Byte],
  out_cap : Int32,
  out_req_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_take_event_group"

///|
#borrow(out_meta4, out_u64, out_xy2, out_str_buf, out_str_bytes)
extern "C" fn nb_host_take_host_command(
  app_handle : Int64,
  cmd_handle : UInt64,
  out_meta4 : FixedArray[UInt32],
  out_u64 : FixedArray[UInt64],
  out_xy2 : FixedArray[Float],
  out_str_buf : FixedArray[Byte],
  str_cap : Int32,
  out_str_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_take_host_command"

///|
extern "C" fn nb_host_ack_barrier(app_handle : Int64, acked_serial : UInt64) = "nb_host_ack_barrier"

///|
extern "C" fn nb_host_retire_barrier(app_handle : Int64, exact_serial : UInt64) = "nb_host_retire_barrier"

///|
extern "C" fn nb_host_app_confirm_quit(
  app_handle : Int64,
  quit_token : UInt64,
) -> Int32 = "nb_host_app_confirm_quit"

///|
extern "C" fn nb_host_app_cancel_quit(
  app_handle : Int64,
  quit_token : UInt64,
) -> Int32 = "nb_host_app_cancel_quit"

///|
extern "C" fn nb_host_window_set_frame_demand(
  window_handle : Int64,
  active : Int32,
) = "nb_host_window_set_frame_demand"

///|
extern "C" fn nb_host_window_max_fps(window_handle : Int64) -> Int32 = "nb_host_window_max_fps"

///|
extern "C" fn nb_host_window_display_tick_serial(
  window_handle : Int64,
) -> UInt64 = "nb_host_window_display_tick_serial"

///|
extern "C" fn nb_host_app_active_display_links(app_handle : Int64) -> Int32 = "nb_host_app_active_display_links"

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
#borrow(out_utf16)
extern "C" fn nb_host_shape_glyph_utf16_for_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
  out_utf16 : FixedArray[Int32],
) -> Int32 = "nb_host_shape_glyph_utf16_for_x"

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
#derive(Eq, Debug)
pub suberror HostError {
  ArcDisabled
  AppInitFailed
  TargetInitFailed
  WindowInitFailed
  EventPollFailed
  CommandPending
  SavePngFailed
  DialogBeginFailed
}

///|
#borrow(menu_bytes)
extern "C" fn nb_host_menu_set(
  window_handle : Int64,
  menu_bytes : FixedArray[Byte],
  menu_len : Int32,
) -> Int32 = "nb_host_menu_set"

///|
#borrow(menu_bytes)
extern "C" fn nb_host_menu_popup(
  window_handle : Int64,
  menu_bytes : FixedArray[Byte],
  menu_len : Int32,
  x_pt : Float,
  y_pt : Float,
  trigger_seq_id : UInt32,
) -> Int32 = "nb_host_menu_popup"

///|
#borrow(spec_bytes)
extern "C" fn nb_host_dialog_begin(
  app_handle : Int64,
  window_handle : Int64,
  kind : UInt32,
  spec_bytes : FixedArray[Byte],
  spec_len : Int32,
) -> UInt64 = "nb_host_dialog_begin"

///|
extern "C" fn nb_host_dialog_cancel(
  app_handle : Int64,
  req_id : UInt64,
) -> Int32 = "nb_host_dialog_cancel"

///|
#borrow(out_status, out_count, out_str_buf, out_str_bytes)
extern "C" fn nb_host_dialog_read(
  app_handle : Int64,
  req_id : UInt64,
  out_status : FixedArray[UInt32],
  out_count : FixedArray[UInt32],
  out_str_buf : FixedArray[Byte],
  str_cap : Int32,
  out_str_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_dialog_read"

///|
extern "C" fn nb_host_dialog_release(app_handle : Int64, req_id : UInt64) = "nb_host_dialog_release"

///|
extern "C" fn nb_host_double_click_interval_ns() -> UInt64 = "nb_host_double_click_interval_ns"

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
extern "C" fn nb_host_window_ax_is_active(window_handle : Int64) -> Int32 = "nb_host_window_ax_is_active"

///|
extern "C" fn nb_host_window_ax_check_inactivity(
  window_handle : Int64,
  now_ns : UInt64,
) -> Int32 = "nb_host_window_ax_check_inactivity"

///|
#borrow(utf16_ptr)
extern "C" fn nb_host_window_ax_stage_value_chunk(
  window_handle : Int64,
  rev : UInt32,
  packed_id : UInt64,
  offset_cu : UInt32,
  utf16_ptr : FixedArray[UInt16],
  len_cu : UInt32,
  total_cu : UInt32,
) -> Int32 = "nb_host_window_ax_stage_value_chunk"

///|
#borrow(bytes)
extern "C" fn nb_host_window_publish_ax_snapshot(
  window_handle : Int64,
  bytes : FixedArray[Byte],
  byte_len : Int32,
) -> Int32 = "nb_host_window_publish_ax_snapshot"

///|
#borrow(out_meta3, out_packed_id, out_utf8_buf, out_utf8_bytes)
extern "C" fn nb_host_take_ax_action(
  app_handle : Int64,
  action_handle : UInt64,
  out_meta3 : FixedArray[UInt32],
  out_packed_id : FixedArray[UInt64],
  out_utf8_buf : FixedArray[Byte],
  utf8_cap : Int32,
  out_utf8_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_take_ax_action"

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
/// Window role for `NativeWindow::open` (`docs/phase3-spec.md` §2.1).
#derive(Eq, Debug)
pub(all) enum WindowRole {
  Peer
  AuxiliaryNonactivating
}

///|
/// Resource domain ownership policy for `NativeWindow::open`.
#derive(Eq, Debug)
pub(all) enum DomainPolicy {
  MainShared
  NewIsolated
}

///|
/// Specification for unified window creation via `NativeWindow::open`.
pub(all) struct WindowSpec {
  title_utf8 : Bytes
  width_pt : Int32
  height_pt : Int32
  role : WindowRole
  domain_policy : DomainPolicy
  owner_window_id : UInt32
}

///|
/// Opaque handle to a macOS host `AppContext` (zero global singleton).
pub struct AppContext {
  priv mut handle : Int64
  priv mut poll_buf : FixedArray[Byte]
  priv mut resize_poll_buf : FixedArray[Byte]
  priv dispatch_buf : FixedArray[UInt64]
  priv mut cmd_str_buf : FixedArray[Byte]
  priv mut in_poll : Bool
  priv mut pending_poll_error : Bool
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
    dispatch_buf: FixedArray::make(128 * 3, 0UL),
    cmd_str_buf: FixedArray::make(4096, b'\x00'),
    in_poll: false,
    pending_poll_error: false,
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

  if n == -3 {
    raise CommandPending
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
fn decode_length_prefixed_utf8_strings(
  buf : FixedArray[Byte],
  byte_len : Int32,
  count : Int32,
) -> Array[String] {
  let out : Array[String] = []
  let mut off = 0
  let limit = if byte_len < buf.length() { byte_len } else { buf.length() }
  if limit <= 0 {
    return out
  }
  let mut remaining = count
  while remaining > 0 && off <= limit - 4 {
    let slen = buf[off].to_int() |
      (buf[off + 1].to_int() << 8) |
      (buf[off + 2].to_int() << 16) |
      (buf[off + 3].to_int() << 24)
    off = off + 4
    if slen < 0 || slen > limit - off {
      break
    }
    let slice = Bytes::makei(slen, fn(i) { buf[off + i] })
    out.push(@utf8.decode_lossy(slice))
    off = off + slen
    remaining = remaining - 1
  }
  out
}

///|
/// Drain the app-level 64-bit sequenced dispatch ledger in strict arrival order, returning both
/// `HostEvent` groups and out-of-band `HostCommand` items together with the highest 64-bit
/// focus-barrier serial observed in this batch (`docs/phase3-spec.md` §2.1).
pub fn AppContext::poll_dispatch(
  self : AppContext,
  wait_ms~ : Int32 = 0,
  on_live_resize? : () -> Unit,
) -> @element.DispatchBatch raise HostError {
  if self.handle == 0L {
    return { items: [], max_barrier_serial: 0UL, }
  }
  if self.pending_poll_error {
    self.pending_poll_error = false
    raise EventPollFailed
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

  let max_entries = self.dispatch_buf.length() / 3
  let count = nb_host_peek_dispatch(
    self.handle,
    wait_ms,
    self.dispatch_buf,
    max_entries,
  )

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

  guard count >= 0 else { raise EventPollFailed }
  if count == 0 {
    return { items: [], max_barrier_serial: 0UL, }
  }

  // Entries are peeked non-destructively and consumed one-by-one only AFTER exact-size payload
  // retrieval succeeds; any failure retains unconsumed entries & barriers for lossless recovery.
  let items : Array[@element.DispatchItem] = []
  let mut max_barrier : UInt64 = 0UL
  let meta4 : FixedArray[UInt32] = FixedArray::make(4, 0U)
  let u64_out : FixedArray[UInt64] = FixedArray::make(1, 0UL)
  let xy2 : FixedArray[Float] = FixedArray::make(2, 0.0)
  let req_bytes_out : FixedArray[Int32] = FixedArray::make(1, 0)
  let str_bytes_out : FixedArray[Int32] = FixedArray::make(1, 0)

  for i = 0; i < count; i = i + 1 {
    let barrier_serial = self.dispatch_buf[i * 3 + 0]
    let chan_win = self.dispatch_buf[i * 3 + 1]
    let channel = (chan_win & 0xFFFFFFFFUL).to_uint()
    let win_id = ((chan_win >> 32) & 0xFFFFFFFFUL).to_uint()
    let payload_handle = self.dispatch_buf[i * 3 + 2]
    if channel == 1U {
      // NB_DISPATCH_CHAN_EVENT_RING
      let mut used_buf = if nested {
        self.resize_poll_buf
      } else {
        self.poll_buf
      }
      req_bytes_out[0] = 0
      let mut n = nb_host_take_event_group(
        self.handle,
        payload_handle,
        used_buf,
        used_buf.length(),
        req_bytes_out,
      )
      if n == -2 {
        let needed = req_bytes_out[0]
        if needed > used_buf.length() && needed <= 67108864 {
          let grown = FixedArray::make(needed, b'\x00')
          if nested {
            self.resize_poll_buf = grown
          } else {
            self.poll_buf = grown
          }
          used_buf = grown
          n = nb_host_take_event_group(
            self.handle,
            payload_handle,
            used_buf,
            used_buf.length(),
            req_bytes_out,
          )
        }
      }
      if n < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      if n == 0 {
        // Purged/tombstoned between peek and take: trim ONLY this handle's tombstone (never consume a live follower!).
        nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
      } else {
        let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
          _ => {
            // Payload was already removed by take_event_group and is irrecoverable:
            // consume it and retire ONLY its exact barrier (never earlier prefix barriers!).
            nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
            if barrier_serial != 0UL {
              nb_host_retire_barrier(self.handle, barrier_serial)
            }
            if !items.is_empty() {
              self.pending_poll_error = true
              break
            }
            raise EventPollFailed
          }
        } noraise {
          evs => evs
        }
        let mut spill_ok = true
        for ev in events {
          match ev {
            Key(_, _, _, _, _, _, _, _, _, _, interps) =>
              for j = 0; j < interps.length(); j = j + 1 {
                match interps[j] {
                  SpillRef(spill_id) =>
                    match resolve_ime_spill(self.handle, spill_id) {
                      Some(resolved) => interps[j] = resolved
                      None => {
                        spill_ok = false
                        break
                      }
                    }
                  _ => ()
                }
              }
            _ => ()
          }
          if !spill_ok {
            break
          }
        }
        if !spill_ok {
          // Discard any remaining unread SpillRefs owned by this abandoned group.
          for ev in events {
            match ev {
              Key(_, _, _, _, _, _, _, _, _, _, interps) =>
                for j = 0; j < interps.length(); j = j + 1 {
                  match interps[j] {
                    SpillRef(rem_sid) => {
                      let _ = resolve_ime_spill(self.handle, rem_sid)
                    }
                    _ => ()
                  }
                }
              _ => ()
            }
          }
          // Payload was already removed by take_event_group and references a missing spill:
          // consume it and retire ONLY its exact barrier; return valid prefix then report error on next poll.
          nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
          if barrier_serial != 0UL {
            nb_host_retire_barrier(self.handle, barrier_serial)
          }
          if !items.is_empty() {
            self.pending_poll_error = true
            break
          }
          raise EventPollFailed
        }
        nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
        if barrier_serial > max_barrier {
          max_barrier = barrier_serial
        }
        if !events.is_empty() {
          items.push(Events(win_id, events))
        }
      }
    } else if channel == 2U {
      // NB_DISPATCH_CHAN_HOST_CMD
      str_bytes_out[0] = 0
      let mut ok = nb_host_take_host_command(
        self.handle,
        payload_handle,
        meta4,
        u64_out,
        xy2,
        self.cmd_str_buf,
        self.cmd_str_buf.length(),
        str_bytes_out,
      )
      if ok == -2 {
        let needed = str_bytes_out[0]
        if needed > self.cmd_str_buf.length() && needed <= 67108864 {
          self.cmd_str_buf = FixedArray::make(needed, b'\x00')
          ok = nb_host_take_host_command(
            self.handle,
            payload_handle,
            meta4,
            u64_out,
            xy2,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            str_bytes_out,
          )
        }
      }
      if ok < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      nb_host_consume_dispatch_entry(self.handle, 2U, payload_handle)
      if ok == 1 && barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
      if ok == 1 {
        let kind = meta4[0]
        let cw_id = meta4[1]
        let u32_arg = meta4[2]
        let status_or_cnt = meta4[3]
        let packed_len = str_bytes_out[0]
        if kind == 1U {
          items.push(Command(AppQuitRequested(u64_out[0])))
        } else if kind == 2U {
          items.push(Command(MenuCommand(cw_id, u64_out[0], u32_arg)))
        } else if kind == 8U {
          items.push(Command(ToolbarAction(cw_id, u32_arg)))
        } else if kind == 3U {
          let req_id = u64_out[0]
          let d_status : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_count : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_bytes : FixedArray[Int32] = FixedArray::make(1, 0)
          let mut rd = nb_host_dialog_read(
            self.handle,
            req_id,
            d_status,
            d_count,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            d_bytes,
          )
          if rd == -2 {
            let needed = d_bytes[0]
            if needed > self.cmd_str_buf.length() && needed <= 67108864 {
              self.cmd_str_buf = FixedArray::make(needed, b'\x00')
              rd = nb_host_dialog_read(
                self.handle,
                req_id,
                d_status,
                d_count,
                self.cmd_str_buf,
                self.cmd_str_buf.length(),
                d_bytes,
              )
            }
          }
          let res : @element.DialogResult = if rd == 1 {
            nb_host_dialog_release(self.handle, req_id)
            if d_status[0] == 0U {
              Cancelled
            } else if d_status[0] == 1U {
              Selected(
                decode_length_prefixed_utf8_strings(
                  self.cmd_str_buf,
                  d_bytes[0],
                  d_count[0].reinterpret_as_int(),
                ),
              )
            } else {
              let errs = decode_length_prefixed_utf8_strings(
                self.cmd_str_buf,
                d_bytes[0],
                1,
              )
              Failed(if errs.is_empty() { "dialog failed" } else { errs[0] })
            }
          } else if rd < 0 {
            // Finalized native dialog record exceeded the 64 MiB read buffer cap or errored:
            // ALWAYS release the native record and surface explicit Failed (never empty Selected([])!).
            nb_host_dialog_release(self.handle, req_id)
            Failed("dialog result exceeds 64 MiB buffer limit")
          } else if status_or_cnt == 0U {
            Cancelled
          } else if status_or_cnt == 1U {
            Selected(
              decode_length_prefixed_utf8_strings(
                self.cmd_str_buf,
                packed_len,
                u32_arg.reinterpret_as_int(),
              ),
            )
          } else {
            let errs = decode_length_prefixed_utf8_strings(
              self.cmd_str_buf,
              packed_len,
              1,
            )
            Failed(if errs.is_empty() { "dialog failed" } else { errs[0] })
          }
          items.push(Command(DialogCompleted(req_id, res)))
        } else if kind == 4U {
          let paths = decode_length_prefixed_utf8_strings(
            self.cmd_str_buf,
            packed_len,
            status_or_cnt.reinterpret_as_int(),
          )
          items.push(Command(FilesDropped(cw_id, xy2[0], xy2[1], paths)))
        }
      }
    } else if channel == 3U {
      // NB_DISPATCH_CHAN_AX_ACTION
      let ax_meta3 : FixedArray[UInt32] = FixedArray::make(3, 0U)
      let ax_pk : FixedArray[UInt64] = FixedArray::make(1, 0UL)
      let ax_len : FixedArray[Int32] = FixedArray::make(1, 0)
      let mut ok = nb_host_take_ax_action(
        self.handle,
        payload_handle,
        ax_meta3,
        ax_pk,
        self.cmd_str_buf,
        self.cmd_str_buf.length(),
        ax_len,
      )
      if ok == -2 {
        let needed = ax_len[0]
        if needed > self.cmd_str_buf.length() && needed <= 67108864 {
          self.cmd_str_buf = FixedArray::make(needed, b'\x00')
          ok = nb_host_take_ax_action(
            self.handle,
            payload_handle,
            ax_meta3,
            ax_pk,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            ax_len,
          )
        }
      }
      if ok < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      nb_host_consume_dispatch_entry(self.handle, 3U, payload_handle)
      if ok == 1 && barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
      if ok == 1 {
        let akind = ax_meta3[0]
        let awin = ax_meta3[1]
        let apk = ax_pk[0]
        if akind == 1U {
          items.push(AxAction(awin, Press(apk)))
        } else if akind == 2U {
          items.push(AxAction(awin, Focus(apk)))
        } else if akind == 3U {
          let blen = ax_len[0]
          let txt = if blen > 0 {
            let slice = Bytes::makei(blen, fn(idx) { self.cmd_str_buf[idx] })
            @utf8.decode_lossy(slice)
          } else {
            ""
          }
          items.push(AxAction(awin, SetValue(apk, txt)))
        } else if akind == 4U {
          items.push(AxAction(awin, Expand(apk)))
        } else if akind == 5U {
          items.push(AxAction(awin, Collapse(apk)))
        }
      }
    } else {
      nb_host_consume_dispatch_entry(self.handle, channel, payload_handle)
      if barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
    }
  }
  { items, max_barrier_serial: max_barrier, }
}

///|
/// Number of currently active per-screen `CADisplayLink`s on this `AppContext` (0 when idle).
pub fn AppContext::active_display_links(self : AppContext) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_app_active_display_links(self.handle)
  }
}

///|
/// Explicitly acknowledge a 64-bit focus barrier serial after all preceding events/commands & IME
/// models have been processed and synced, allowing OS pumping of subsequent keyboard events.
pub fn AppContext::ack_barrier(self : AppContext, serial : UInt64) -> Unit {
  if self.handle != 0L && serial != 0UL {
    nb_host_ack_barrier(self.handle, serial)
  }
}

///|
/// Confirm a pending non-modal quit request identified by `quit_token` (triggers `NSTerminateNow`).
pub fn AppContext::confirm_quit(self : AppContext, quit_token : UInt64) -> Bool {
  self.handle != 0L &&
  quit_token != 0UL &&
  nb_host_app_confirm_quit(self.handle, quit_token) != 0
}

///|
/// Cancel a pending non-modal quit request identified by `quit_token`.
pub fn AppContext::cancel_quit(self : AppContext, quit_token : UInt64) -> Bool {
  self.handle != 0L &&
  quit_token != 0UL &&
  nb_host_app_cancel_quit(self.handle, quit_token) != 0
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
  priv mut last_font_epoch : UInt32
  priv meta_buf : FixedArray[UInt32]
  priv size_buf : FixedArray[Float]
  priv mut ints_buf : FixedArray[Int32]
  priv mut floats_buf : FixedArray[Float]
  priv mut spans_buf : FixedArray[UInt32]
  priv caret_x_buf : FixedArray[Float]
  priv utf16_idx_buf : FixedArray[Int32]
}

///|
pub fn MacosTextShaper::new(app : AppContext) -> MacosTextShaper {
  {
    app,
    win: None,
    last_font_epoch: 0U,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    spans_buf: FixedArray::make(0, 0U),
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
    last_font_epoch: 0U,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    spans_buf: FixedArray::make(0, 0U),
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
    let ep = nb_host_app_font_epoch(h)
    if ep != 0U {
      self.last_font_epoch = ep
    }
    ep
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
  self.read_shaped(h, sid)
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_code(
  self,
  text,
  font_size_pt,
  max_w_pt,
  spans,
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
  let need = spans.length() * 3
  if self.spans_buf.length() < need {
    self.spans_buf = FixedArray::make(need, 0U)
  }
  for i, span in spans {
    self.spans_buf[i * 3] = span.start.reinterpret_as_uint()
    self.spans_buf[i * 3 + 1] = span.end.reinterpret_as_uint()
    self.spans_buf[i * 3 + 2] = span.color.to_uint()
  }
  let sid = nb_host_shape_code(
    h,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    self.spans_buf,
    spans.length(),
    self.meta_buf,
    self.size_buf,
  )
  self.read_shaped(h, sid)
}

///|
/// Collect the metadata and lines written by the last host shaping call.
fn MacosTextShaper::read_shaped(
  self : MacosTextShaper,
  h : Int64,
  sid : UInt32,
) -> @engine.ShapedParagraph {
  let epoch = self.meta_buf[1]
  if sid != 0U && epoch != 0U {
    self.last_font_epoch = epoch
  }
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
    nb_host_release_shape_epoch(h, shape_id, self.last_font_epoch)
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
pub impl @engine.TextLayoutPort for MacosTextShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.glyph_utf16_for_x(shape_id, line_idx, x_pt)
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
/// Query paragraph-absolute UTF-16 offset of the visual glyph/cluster directly under `x_pt`
/// on `line_idx` using CoreText `CTRun` positions and advances (exact for LTR, RTL, and BiDi).
pub fn MacosTextShaper::glyph_utf16_for_x(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_glyph_utf16_for_x(
      h,
      shape_id,
      line_idx,
      x_pt,
      self.utf16_idx_buf,
    ) !=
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
  priv mut last_menu_revision : UInt64
}

///|
/// Unified P3.1 window creation supporting `Peer` / `AuxiliaryNonactivating` roles and
/// `MainShared` / `NewIsolated` resource domains (`docs/phase3-spec.md` §2.1).
pub fn NativeWindow::open(
  app : AppContext,
  spec : WindowSpec,
) -> NativeWindow raise HostError {
  guard app.handle != 0L && spec.width_pt > 0 && spec.height_pt > 0 else {
    raise WindowInitFailed
  }
  let role_u32 : UInt32 = match spec.role {
    Peer => 0U
    AuxiliaryNonactivating => 1U
  }
  let dom_u32 : UInt32 = match spec.domain_policy {
    MainShared => 0U
    NewIsolated => 1U
  }
  let handle = nb_host_window_create_ex(
    app.handle,
    role_u32,
    dom_u32,
    spec.owner_window_id,
    spec.title_utf8,
    spec.title_utf8.length(),
    spec.width_pt,
    spec.height_pt,
  )
  guard handle != 0L else { raise WindowInitFailed }
  let id = nb_host_window_id(handle)
  { handle, id, last_menu_revision: 0UL, }
}

///|
pub fn NativeWindow::new(
  app : AppContext,
  title_utf8 : Bytes,
  width_pt : Int32,
  height_pt : Int32,
) -> NativeWindow raise HostError {
  NativeWindow::open(app, {
    title_utf8,
    width_pt,
    height_pt,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
}

///|
/// Signal whether this window requires display-paced ticks (`!rt.is_occluded() && rt.needs_tick()`).
/// On macOS 14+, drives a per-screen `CADisplayLink` that pauses immediately at zero demand.
pub fn NativeWindow::set_frame_demand(
  self : NativeWindow,
  active : Bool,
) -> Unit {
  if self.handle != 0L {
    nb_host_window_set_frame_demand(self.handle, if active { 1 } else { 0 })
  }
}

///|
/// Maximum refresh rate (Hz) of the window's current `NSScreen` (fallback 60 Hz).
pub fn NativeWindow::max_fps(self : NativeWindow) -> Int32 {
  if self.handle == 0L {
    60
  } else {
    nb_host_window_max_fps(self.handle)
  }
}

///|
/// Monotonic per-screen `CADisplayLink` tick serial for this window's current `NSScreen`
/// (returns `0UL` when no display link is active for that screen or on macOS < 14).
pub fn NativeWindow::display_tick_serial(self : NativeWindow) -> UInt64 {
  if self.handle == 0L {
    0UL
  } else {
    nb_host_window_display_tick_serial(self.handle)
  }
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
pub fn NativeWindow::set_cursor(
  self : NativeWindow,
  kind : @element.CursorKind,
) -> Unit {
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
/// Startup wire protocol version handshake (`docs/phase4-spec.md` §2.2).
/// Returns `(nbfp, nbex, event_ring, dispatch_ledger, nbax, wire_abi)`.
pub fn host_protocol_versions() -> (
  UInt32,
  UInt32,
  UInt32,
  UInt32,
  UInt32,
  UInt32,
) {
  let out6 : FixedArray[UInt32] = FixedArray::make(6, 0U)
  let ok = nb_host_protocol_versions(out6)
  if ok == 1 {
    (out6[0], out6[1], out6[2], out6[3], out6[4], out6[5])
  } else {
    (0U, 0U, 0U, 0U, 0U, 0U)
  }
}

///|
/// Group 2 host shell & input capabilities (`@element.shell_cap_*`).
pub fn AppContext::shell_caps(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    @element.shell_cap_none
  } else {
    nb_host_shell_caps(self.handle)
  }
}

///|
/// Host primary editing modifier (`@engine.mod_meta` on macOS).
pub fn AppContext::primary_mod(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    @engine.mod_meta
  } else {
    nb_host_primary_mod(self.handle)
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
  NativeWindow::open(app, {
    title_utf8,
    width_pt,
    height_pt,
    role: AuxiliaryNonactivating,
    domain_policy: NewIsolated,
    owner_window_id: 0U,
  })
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

///|
/// Install or update this `Peer` window's native `NSMenu` bar from a pure `MenuSnapshot`.
/// Strict wire validation retains the previous valid menu on any error. Frozen while a menu is
/// actively tracking and applied atomically upon tracking end (`docs/phase3-spec.md` §2.2.1).
pub fn NativeWindow::set_menu(
  self : NativeWindow,
  snap : @element.MenuSnapshot,
) -> Bool {
  if self.handle == 0L {
    return false
  }
  if snap.revision != 0UL && snap.revision == self.last_menu_revision {
    return true
  }
  let wire = @element.encode_menu_snapshot(snap) catch { _ => return false }
  if nb_host_menu_set(self.handle, wire, wire.length()) == 1 {
    self.last_menu_revision = snap.revision
    true
  } else {
    false
  }
}

///|
/// Low-level `NBMN` v1 menu install (for wire-validation and regression testing).
pub fn NativeWindow::set_menu_raw(
  self : NativeWindow,
  menu_bytes : FixedArray[Byte],
) -> Bool {
  if self.handle == 0L {
    return false
  }
  nb_host_menu_set(self.handle, menu_bytes, menu_bytes.length()) == 1
}

///|
/// Present a synchronous native `NSMenu` context popup at `(x_pt, y_pt)` in logical view points.
/// Callers MUST invoke `Runtime::cancel_pointer_capture()` at the outer safe point BEFORE calling
/// this method (`docs/phase3-spec.md` §2.2.1). Selections enqueue `HostCommand::MenuCommand` into
/// the sequenced dispatch ledger; late Secondary `Up` is suppressed strictly for `trigger_seq_id`.
pub fn NativeWindow::popup_context_menu(
  self : NativeWindow,
  snap : @element.MenuSnapshot,
  x_pt : Float,
  y_pt : Float,
  trigger_seq_id : UInt32,
) -> Bool {
  if self.handle == 0L {
    return false
  }
  let wire = @element.encode_menu_snapshot(snap) catch { _ => return false }
  nb_host_menu_popup(
    self.handle,
    wire,
    wire.length(),
    x_pt,
    y_pt,
    trigger_seq_id,
  ) ==
  1
}

///|
/// Begin a non-blocking native `NSOpenPanel` / `NSSavePanel` sheet attached to `win`
/// (NEVER `runModal`). Enforces at most 1 active sheet per host window and pre-reserves an
/// undroppable terminal `DialogCompleted` ledger slot (`docs/phase3-spec.md` §2.2.2).
pub fn AppContext::begin_file_dialog(
  self : AppContext,
  win : NativeWindow,
  kind : @element.FileDialogKind,
  spec : @element.FileDialogSpec,
) -> UInt64 raise HostError {
  guard self.handle != 0L && win.handle != 0L else { raise DialogBeginFailed }
  let wire = @element.encode_file_dialog_spec(spec)
  let req_id = nb_host_dialog_begin(
    self.handle,
    win.handle,
    kind.to_wire_u32(),
    wire,
    wire.length(),
  )
  guard req_id != 0UL else { raise DialogBeginFailed }
  req_id
}

///|
/// Cancel a `Pending` file dialog sheet by `request_id`. Never overwrites an already-finalized
/// `Selected` or `Failed` result.
pub fn AppContext::cancel_file_dialog(
  self : AppContext,
  req_id : UInt64,
) -> Bool {
  if self.handle == 0L || req_id == 0UL {
    return false
  }
  nb_host_dialog_cancel(self.handle, req_id) == 1
}

///|
/// Query macOS system double-click threshold in nanoseconds (`NSEvent.doubleClickInterval`),
/// clamped to `[150ms, 2000ms]` for `element::Runtime::set_double_click_interval_ns`.
pub fn double_click_interval_ns() -> UInt64 {
  nb_host_double_click_interval_ns()
}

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
pub struct MacosSurfacePort {
  priv app : AppContext
  priv ref_buf : FixedArray[UInt32]
  priv wh_buf : FixedArray[Int32]
  priv stats_buf : FixedArray[Int32]
}

///|
pub fn MacosSurfacePort::new(app : AppContext) -> MacosSurfacePort {
  {
    app,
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
pub fn MacosSurfacePort::resize(
  self : MacosSurfacePort,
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
pub fn MacosSurfacePort::upload_bgra8(
  self : MacosSurfacePort,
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
pub fn MacosSurfacePort::gpu_fill_rgba(
  self : MacosSurfacePort,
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
pub fn MacosSurfacePort::debug_state(
  self : MacosSurfacePort,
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
pub fn MacosSurfacePort::is_alive(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Bool {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return false
  }
  nb_host_surface_is_alive(h, ref_.id, ref_.gen) != 0
}

///|
pub fn MacosSurfacePort::size_px(
  self : MacosSurfacePort,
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
pub fn MacosSurfacePort::revision(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> UInt64 {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return 0UL
  }
  nb_host_surface_revision(h, ref_.id, ref_.gen)
}

///|
pub fn MacosSurfacePort::release(
  self : MacosSurfacePort,
  ref_ : @engine.SurfaceRef,
) -> Unit {
  let h = self.app.handle
  if h == 0L || !ref_.is_valid() {
    return
  }
  nb_host_surface_destroy(h, ref_.id, ref_.gen)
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
/// Return `true` iff AppKit accessibility clients have activated AX serving on this window.
pub fn NativeWindow::ax_is_active(self : NativeWindow) -> Bool {
  self.handle != 0L && nb_host_window_ax_is_active(self.handle) != 0
}

///|
/// Check 30-second AX inactivity hysteresis (`docs/phase3-spec.md` §4.1.2).
/// Returns `true` if the host deactivated AX and cleared its cached tree/value store
/// (caller MUST then call `rt.set_ax_capture(false)` / `rt.reset_ax_publish_baseline()`).
pub fn NativeWindow::ax_check_inactivity(
  self : NativeWindow,
  now_ns : UInt64,
) -> Bool {
  self.handle != 0L &&
  nb_host_window_ax_check_inactivity(self.handle, now_ns) != 0
}

///|
/// Stage any out-of-band external values in 32,768-CU (64 KiB) contiguous UTF-16LE chunks
/// and atomically publish `pkt` (`NBAX` v1) to the window's native `NSAccessibility` cache.
/// Returns `true` iff ALL chunks and `publish_ax_snapshot` succeeded.
pub fn NativeWindow::publish_ax_packet(
  self : NativeWindow,
  pkt : @element.AxEncodedPacket,
) -> Bool {
  if self.handle == 0L {
    return false
  }
  if !pkt.external_values.is_empty() {
    let chunk_cap : Int32 = 32_768
    let chunk_buf = FixedArray::make(chunk_cap, (0 : UInt16))
    for pair in pkt.external_values {
      let (pk, val) = pair
      let total_cu = val.length()
      if total_cu <= 0 {
        continue
      }
      let mut off : Int32 = 0
      while off < total_cu {
        let rem = total_cu - off
        let n = if rem > chunk_cap { chunk_cap } else { rem }
        for i = 0; i < n; i = i + 1 {
          chunk_buf[i] = val.code_unit_at(off + i)
        }
        if nb_host_window_ax_stage_value_chunk(
            self.handle,
            pkt.rev,
            pk,
            off.reinterpret_as_uint(),
            chunk_buf,
            n.reinterpret_as_uint(),
            total_cu.reinterpret_as_uint(),
          ) ==
          0 {
          return false
        }
        off = off + n
      }
    }
  }
  nb_host_window_publish_ax_snapshot(self.handle, pkt.bytes, pkt.bytes.length()) !=
  0
}

///|
/// Shared per-window on-demand accessibility lifecycle coordinator (`docs/phase3-spec.md` §4.1.2):
/// handles idle zero-submit activation, `<= 10 Hz` throttle with immediate focus push, trailing-edge
/// deadline wake, failure backoff (never tight-looping on failed publish), and 30s inactivity reset.
pub struct WindowAxSync {
  priv mut was_active : Bool
  priv mut last_push_ns : UInt64
  priv mut next_push_due_ns : UInt64
  priv mut retry_not_before_ns : UInt64
  priv mut pending_push : Bool
  priv mut last_pushed_fid : UInt32
  priv mut last_pushed_focus : UInt64
  priv nbax_v2 : Bool
  priv nbax_v3 : Bool
  priv nbax_v4 : Bool
  priv nbax_v5 : Bool
}

///|
/// `nbax_v2` to `nbax_v5` publish NBAX v2, v3, v4 or v5 packets (the highest set wins);
/// callers must first pass the matching `@element.check_nbax_v2` to `check_nbax_v5`.
pub fn WindowAxSync::new(
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  nbax_v5~ : Bool = false,
) -> WindowAxSync {
  {
    nbax_v2,
    nbax_v3,
    nbax_v4,
    nbax_v5,
    was_active: false,
    last_push_ns: 0UL,
    next_push_due_ns: 0UL,
    retry_not_before_ns: 0UL,
    pending_push: false,
    last_pushed_fid: 0U,
    last_pushed_focus: 0UL,
  }
}

///|
/// Synchronize `win`'s native `NSAccessibility` cache with `rt` at `now_ns`.
/// Returns `true` iff a pre-first-frame activation requires scheduling one capture render.
pub fn[State, Msg] WindowAxSync::sync(
  self : WindowAxSync,
  win : NativeWindow,
  rt : @element.Runtime[State, Msg],
  now_ns : UInt64,
) -> Bool {
  if win.ax_check_inactivity(now_ns) {
    self.was_active = false
    self.pending_push = false
    self.retry_not_before_ns = 0UL
    self.last_pushed_fid = 0U
    self.last_pushed_focus = 0UL
    rt.set_ax_capture(false)
    rt.reset_ax_publish_baseline()
    return false
  }
  let active = win.ax_is_active()
  if !active {
    if self.was_active {
      self.was_active = false
      self.pending_push = false
      self.retry_not_before_ns = 0UL
      rt.set_ax_capture(false)
      rt.reset_ax_publish_baseline()
    }
    return false
  }
  let just_activated = !self.was_active
  if just_activated {
    self.was_active = true
    self.last_pushed_fid = 0U
    self.last_pushed_focus = 0UL
    self.retry_not_before_ns = 0UL
    rt.set_ax_capture(true)
    rt.reset_ax_publish_baseline()
  }
  // Honor failure backoff even across focus/frame updates so failed publishes never spin.
  if self.retry_not_before_ns > 0UL && now_ns < self.retry_not_before_ns {
    self.pending_push = true
    self.next_push_due_ns = self.retry_not_before_ns
    return false
  }
  let (acc_fid, fpk, is_stale) = rt.ax_snapshot_token()
  let focus_changed = fpk != self.last_pushed_focus
  let frame_changed = acc_fid != self.last_pushed_fid
  if !just_activated && !focus_changed && !frame_changed && !self.pending_push {
    return false
  }
  let throttle_ns : UInt64 = 100_000_000UL
  if is_stale {
    self.pending_push = true
    self.next_push_due_ns = now_ns + throttle_ns
    return false
  }
  let due_now = just_activated ||
    focus_changed ||
    self.last_push_ns == 0UL ||
    now_ns >= self.last_push_ns + throttle_ns
  if !due_now {
    self.pending_push = true
    self.next_push_due_ns = self.last_push_ns + throttle_ns
    return false
  }
  match rt.capture_ax_snapshot() {
    Some(snap) => {
      let pkt = rt.encode_next_ax_packet(
        snap,
        nbax_v2=self.nbax_v2,
        nbax_v3=self.nbax_v3,
        nbax_v4=self.nbax_v4,
        nbax_v5=self.nbax_v5,
      )
      if win.publish_ax_packet(pkt) {
        rt.commit_ax_publish_success(pkt.next_published_values)
        self.last_push_ns = now_ns
        self.last_pushed_fid = snap.frame_id
        self.last_pushed_focus = fpk
        self.pending_push = false
        self.retry_not_before_ns = 0UL
      } else {
        rt.reset_ax_publish_baseline()
        self.pending_push = true
        self.retry_not_before_ns = now_ns + 500_000_000UL
        self.next_push_due_ns = self.retry_not_before_ns
      }
      false
    }
    None => {
      self.pending_push = true
      self.next_push_due_ns = now_ns + throttle_ns
      true
    }
  }
}

///|
/// Clamp `cur_wait_ms` (`-1` = infinite) to respect trailing-edge push, backoff, or 30s check.
pub fn WindowAxSync::next_wait_ms(
  self : WindowAxSync,
  now_ns : UInt64,
  cur_wait_ms : Int32,
) -> Int32 {
  if self.pending_push {
    let rem_ms = if now_ns >= self.next_push_due_ns {
      1
    } else {
      ((self.next_push_due_ns - now_ns + 999_999UL) / 1_000_000UL)
      .to_int()
      .clamp(min=1, max=500)
    }
    if cur_wait_ms < 0 || rem_ms < cur_wait_ms {
      rem_ms
    } else {
      cur_wait_ms
    }
  } else if self.was_active {
    if cur_wait_ms < 0 || 5000 < cur_wait_ms {
      5000
    } else {
      cur_wait_ms
    }
  } else {
    cur_wait_ms
  }
}

///|
/// Phase 3 P3.6: Gate-driven instrumentation FFI (Opt-2 shaping & Opt-3 Metal GPU/present timing).
extern "C" fn nb_host_thread_cpu_ns() -> UInt64 = "nb_host_thread_cpu_ns"

///|
#borrow(out4)
extern "C" fn nb_host_domain_shape_stats(
  domain_or_app_handle : Int64,
  out4 : FixedArray[UInt64],
) -> Int32 = "nb_host_domain_shape_stats"

///|
extern "C" fn nb_host_domain_shape_wall_ns(
  domain_or_app_handle : Int64,
) -> UInt64 = "nb_host_domain_shape_wall_ns"

///|
extern "C" fn nb_host_domain_shape_stats_reset(domain_or_app_handle : Int64) = "nb_host_domain_shape_stats_reset"

///|
#borrow(out7)
extern "C" fn nb_host_domain_gpu_stats(
  domain_or_app_handle : Int64,
  out7 : FixedArray[UInt64],
) -> Int32 = "nb_host_domain_gpu_stats"

///|
extern "C" fn nb_host_domain_gpu_stats_reset(domain_or_app_handle : Int64) = "nb_host_domain_gpu_stats_reset"

///|
#borrow(out2)
extern "C" fn nb_host_offscreen_wait_timing(
  target_handle : Int64,
  out2 : FixedArray[UInt64],
) -> Int32 = "nb_host_offscreen_wait_timing"

///|
#borrow(out_ns, out_meta3)
extern "C" fn nb_host_window_present_timestamps(
  window_handle : Int64,
  out_ns : FixedArray[UInt64],
  cap : Int32,
  out_meta3 : FixedArray[UInt64],
) -> Int32 = "nb_host_window_present_timestamps"

///|
extern "C" fn nb_host_window_present_reset(window_handle : Int64) = "nb_host_window_present_reset"

///|
extern "C" fn nb_host_window_display_hz(window_handle : Int64) -> Int32 = "nb_host_window_display_hz"

///|
/// Exact thread CPU clock (`CLOCK_THREAD_CPUTIME_ID`) in nanoseconds.
pub fn host_thread_cpu_ns() -> UInt64 {
  nb_host_thread_cpu_ns()
}

///|
/// Per-window hardware presentation timeline captured strictly from `MTLDrawable.presentedTime > 0.0`.
#derive(Eq, Debug)
pub(all) struct WindowPresentTimeline {
  timestamps_ns : Array[UInt64]
  total_presented : UInt64
  skipped_count : UInt64
  first_present_ns : UInt64
}

///|
/// Domain-scoped text shaping & glyph-cache telemetry (`docs/phase3-spec.md` §4.2 Opt-2).
#derive(Eq, Debug)
pub(all) struct DomainShapeStats {
  shape_calls : UInt64
  shape_total_ns : UInt64
  glyph_cache_hits : UInt64
  glyph_cache_misses : UInt64
}

///|
/// Domain-scoped Metal GPU execution & `addPresentedHandler` telemetry (`docs/phase3-spec.md` §4.2 Opt-3 & §4.3 W0).
#derive(Eq, Debug)
pub(all) struct DomainGpuStats {
  sample_count : UInt64
  last_gpu_ns : UInt64
  total_gpu_ns : UInt64
  last_commit_complete_ns : UInt64
  total_commit_complete_ns : UInt64
  first_present_ns : UInt64
  present_count : UInt64
}

///|
fn read_domain_shape_stats(domain_or_app_handle : Int64) -> DomainShapeStats {
  if domain_or_app_handle == 0L {
    return {
      shape_calls: 0UL,
      shape_total_ns: 0UL,
      glyph_cache_hits: 0UL,
      glyph_cache_misses: 0UL,
    }
  }
  let out = FixedArray::make(4, 0UL)
  if nb_host_domain_shape_stats(domain_or_app_handle, out) == 0 {
    {
      shape_calls: 0UL,
      shape_total_ns: 0UL,
      glyph_cache_hits: 0UL,
      glyph_cache_misses: 0UL,
    }
  } else {
    {
      shape_calls: out[0],
      shape_total_ns: out[1],
      glyph_cache_hits: out[2],
      glyph_cache_misses: out[3],
    }
  }
}

///|
fn read_domain_gpu_stats(domain_or_app_handle : Int64) -> DomainGpuStats {
  if domain_or_app_handle == 0L {
    return {
      sample_count: 0UL,
      last_gpu_ns: 0UL,
      total_gpu_ns: 0UL,
      last_commit_complete_ns: 0UL,
      total_commit_complete_ns: 0UL,
      first_present_ns: 0UL,
      present_count: 0UL,
    }
  }
  let out = FixedArray::make(7, 0UL)
  if nb_host_domain_gpu_stats(domain_or_app_handle, out) == 0 {
    {
      sample_count: 0UL,
      last_gpu_ns: 0UL,
      total_gpu_ns: 0UL,
      last_commit_complete_ns: 0UL,
      total_commit_complete_ns: 0UL,
      first_present_ns: 0UL,
      present_count: 0UL,
    }
  } else {
    {
      sample_count: out[0],
      last_gpu_ns: out[1],
      total_gpu_ns: out[2],
      last_commit_complete_ns: out[3],
      total_commit_complete_ns: out[4],
      first_present_ns: out[5],
      present_count: out[6],
    }
  }
}

///|
pub fn AppContext::shape_stats(self : AppContext) -> DomainShapeStats {
  read_domain_shape_stats(self.handle)
}

///|
pub fn AppContext::shape_wall_ns(self : AppContext) -> UInt64 {
  if self.handle == 0L {
    0UL
  } else {
    nb_host_domain_shape_wall_ns(self.handle)
  }
}

///|
pub fn AppContext::reset_shape_stats(self : AppContext) -> Unit {
  if self.handle != 0L {
    nb_host_domain_shape_stats_reset(self.handle)
  }
}

///|
pub fn AppContext::gpu_stats(self : AppContext) -> DomainGpuStats {
  read_domain_gpu_stats(self.handle)
}

///|
pub fn AppContext::reset_gpu_stats(self : AppContext) -> Unit {
  if self.handle != 0L {
    nb_host_domain_gpu_stats_reset(self.handle)
  }
}

///|
pub fn NativeWindow::shape_stats(self : NativeWindow) -> DomainShapeStats {
  if self.handle == 0L {
    read_domain_shape_stats(0L)
  } else {
    read_domain_shape_stats(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::reset_shape_stats(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_domain_shape_stats_reset(
      nb_host_window_resource_domain(self.handle),
    )
  }
}

///|
pub fn NativeWindow::gpu_stats(self : NativeWindow) -> DomainGpuStats {
  if self.handle == 0L {
    read_domain_gpu_stats(0L)
  } else {
    read_domain_gpu_stats(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::reset_gpu_stats(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_domain_gpu_stats_reset(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::display_hz(self : NativeWindow) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_window_display_hz(self.handle)
  }
}

///|
pub fn NativeWindow::reset_present_timestamps(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_window_present_reset(self.handle)
  }
}

///|
pub fn NativeWindow::present_timestamps(
  self : NativeWindow,
) -> WindowPresentTimeline {
  if self.handle == 0L {
    return {
      timestamps_ns: [],
      total_presented: 0UL,
      skipped_count: 0UL,
      first_present_ns: 0UL,
    }
  }
  let buf = FixedArray::make(512, 0UL)
  let meta = FixedArray::make(3, 0UL)
  let n = nb_host_window_present_timestamps(self.handle, buf, 512, meta)
  let out : Array[UInt64] = []
  for i = 0; i < n; i = i + 1 {
    out.push(buf[i])
  }
  {
    timestamps_ns: out,
    total_presented: meta[0],
    skipped_count: meta[1],
    first_present_ns: meta[2],
  }
}

///|
extern "C" fn nb_host_flush_stdout() = "nb_host_flush_stdout"

///|
pub fn host_flush_stdout() -> Unit {
  nb_host_flush_stdout()
}

///|
/// Wait for the last submitted GPU command buffer on this offscreen target without CPU readback,
/// returning `Some((gpu_ns, commit_to_complete_ns))` when completed successfully.
pub fn OffscreenTarget::wait_timing(
  self : OffscreenTarget,
) -> (UInt64, UInt64)? {
  if self.handle == 0L {
    return None
  }
  let out = FixedArray::make(2, 0UL)
  if nb_host_offscreen_wait_timing(self.handle, out) == 1 {
    Some((out[0], out[1]))
  } else {
    None
  }
}
