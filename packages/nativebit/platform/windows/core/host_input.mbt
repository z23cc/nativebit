///|
#borrow(text)
extern "C" fn nb_host_clipboard_write_system_utf16(
  text : String,
  len : Int32,
) -> Int32 = "nb_host_clipboard_write_system_utf16"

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
  @bindings.ime_edit_seq(self.handle)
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
  @bindings.sync_ime_model(
    self.handle,
    ime_active,
    ime_session_id,
    confirmed_edit_seq,
    text,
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
  @bindings.sync_ime_geometry(
    self.handle,
    ime_session_id,
    caret_utf16,
    caret_rect_pt,
    invalidate_coords~,
  )
}

///|
/// Explicitly discard active IME composition for `ime_session_id` (0 = unconditional).
pub fn NativeWindow::discard_ime(
  self : NativeWindow,
  ime_session_id : UInt32,
) -> Unit {
  @bindings.discard_ime(self.handle, ime_session_id)
}

///|
pub fn clipboard_set_text(text : String) -> Bool {
  @bindings.clipboard_set_text(text)
}

///|
/// Write the system clipboard with no in-process fallback: `true` only when the OS took the
/// text, so an acknowledged copy is a real one.
pub fn clipboard_write_system_text(text : String) -> Bool {
  nb_host_clipboard_write_system_utf16(text, text.length()) != 0
}

///|
pub fn clipboard_get_text() -> String {
  @bindings.clipboard_get_text()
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
    @bindings.decode_utf16_le_bytes(text.to_fixedarray(), text.length() / 2),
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
