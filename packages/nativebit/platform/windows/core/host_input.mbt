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
#borrow(text)
extern "C" fn nb_host_clipboard_set_utf16(text : String, len : Int32) -> Int32 = "nb_host_clipboard_set_utf16"

///|
#borrow(text)
extern "C" fn nb_host_clipboard_write_system_utf16(
  text : String,
  len : Int32,
) -> Int32 = "nb_host_clipboard_write_system_utf16"

///|
#borrow(out_bytes)
extern "C" fn nb_host_clipboard_get_utf16(
  out_bytes : FixedArray[Byte],
  cap_u16 : Int32,
) -> Int32 = "nb_host_clipboard_get_utf16"

///|
#borrow(text, html)
extern "C" fn nb_host_clipboard_set_rich(
  text : String,
  len : Int32,
  html : Bytes,
  html_len : Int32,
) -> Int32 = "nb_host_clipboard_set_rich"

///|
#borrow(out_bytes)
extern "C" fn nb_host_clipboard_get_rich(
  out_bytes : FixedArray[Byte],
  cap : Int32,
  max_html : Int32,
) -> Int32 = "nb_host_clipboard_get_rich"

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
pub fn clipboard_set_text(text : String) -> Bool {
  nb_host_clipboard_set_utf16(text, text.length()) != 0
}

///|
/// Write the system clipboard with no in-process fallback: `true` only when the OS took the
/// text, so an acknowledged copy is a real one.
pub fn clipboard_write_system_text(text : String) -> Bool {
  nb_host_clipboard_write_system_utf16(text, text.length()) != 0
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
/// Puts text and its HTML there as one.
pub fn clipboard_set_rich(text : String, html : String) -> Bool {
  let bytes = @clip_codec.write_cf_html(html)
  nb_host_clipboard_set_rich(text, text.length(), bytes, bytes.length()) != 0
}

///|
/// The text there and its HTML, "" for none, for a wrong header and for more than a paste takes.
pub fn clipboard_get_rich() -> (String, String) {
  let (text, html) = @clip_codec.read_rich((buf, cap, max) => {
    nb_host_clipboard_get_rich(buf, cap, max)
  })
  (
    decode_utf16_le_bytes(text.to_fixedarray(), text.length() / 2),
    @clip_codec.read_cf_html(html),
  )
}

///|
extern "C" fn nb_win_translate_vk(
  vk : UInt32,
  extended_flag : UInt32,
) -> UInt32 = "nb_win_translate_vk"

///|
/// Win32 virtual-key -> frozen NB Virtual Key Table v1 (macOS kVK numbering).
pub fn translate_vk(vk : UInt32, extended : Bool) -> UInt32 {
  nb_win_translate_vk(vk, if extended { 1U } else { 0U })
}
