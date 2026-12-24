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
/// Install or update this `Peer` window's native `NSMenu` bar from a pure `MenuSnapshot`.
/// Strict wire validation retains the previous valid menu on any error. Frozen while a menu is
/// actively tracking and applied atomically upon tracking end (`docs/phase3-spec.md` §2.2.1).
pub fn NativeWindow::set_menu(
  self : NativeWindow,
  snap : @menu_codec.MenuSnapshot,
) -> Bool {
  if self.handle == 0L {
    return false
  }
  if snap.revision != 0UL && snap.revision == self.last_menu_revision {
    return true
  }
  let wire = @menu_codec.encode_menu_snapshot(snap) catch { _ => return false }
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
  snap : @menu_codec.MenuSnapshot,
  x_pt : Float,
  y_pt : Float,
  trigger_seq_id : UInt32,
) -> Bool {
  if self.handle == 0L {
    return false
  }
  let wire = @menu_codec.encode_menu_snapshot(snap) catch { _ => return false }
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
  kind : @host.FileDialogKind,
  spec : @host.FileDialogSpec,
) -> UInt64 raise HostError {
  guard self.handle != 0L && win.handle != 0L else { raise DialogBeginFailed }
  let wire = @dialog_codec.encode_file_dialog_spec(spec)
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
/// clamped to `[150ms, 2000ms]`.
pub fn double_click_interval_ns() -> UInt64 {
  nb_host_double_click_interval_ns()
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
  pkt : @host.AxEncodedPacket,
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
extern "C" fn nb_host_prefers_reduced_motion() -> Int32 = "nb_host_prefers_reduced_motion"

///|
/// Reads the desktop motion preference for the current session.
pub fn prefers_reduced_motion() -> Bool {
  nb_host_prefers_reduced_motion() != 0
}

///|
extern "C" fn nb_host_prefers_reduced_transparency() -> Int32 = "nb_host_prefers_reduced_transparency"

///|
/// Whether the desktop asks for less transparency, now.
pub fn prefers_reduced_transparency() -> Bool {
  nb_host_prefers_reduced_transparency() != 0
}
