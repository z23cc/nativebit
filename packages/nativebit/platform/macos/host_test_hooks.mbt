///|
extern "C" fn nb_host_test_enqueue_sample_events(
  app_handle : Int64,
  window_id : UInt32,
) -> Int32 = "nb_host_test_enqueue_sample_events"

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
#borrow(text, html)
extern "C" fn nb_host_test_clipboard_set_rich(
  text : String,
  len : Int32,
  html : Bytes,
  html_len : Int32,
) -> Int32 = "nb_host_test_clipboard_set_rich"

///|
#borrow(out_bytes)
extern "C" fn nb_host_test_clipboard_get_rich(
  out_bytes : FixedArray[Byte],
  cap : Int32,
  max_html : Int32,
) -> Int32 = "nb_host_test_clipboard_get_rich"

///|
#borrow(text)
extern "C" fn nb_host_test_ime_matches(
  window_handle : Int64,
  session_id : UInt32,
  text : String,
  len : Int32,
  caret : Int32,
) -> Int32 = "nb_host_test_ime_matches"

///|
extern "C" fn nb_host_test_simulate_ime_session(window_handle : Int64) -> Int32 = "nb_host_test_simulate_ime_session"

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
/// Check the active NSTextInputClient's committed text, collapsed selection
/// and published caret geometry without exposing the mirror to the caller.
pub fn NativeWindow::test_ime_matches(
  self : NativeWindow,
  session_id : UInt32,
  text : String,
  caret_utf16 : Int32,
) -> Bool {
  nb_host_test_ime_matches(
    self.handle,
    session_id,
    text,
    text.length(),
    caret_utf16,
  ) !=
  0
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
/// Test-only pasteboard writer backed by a private named `NSPasteboard` (never touches user clipboard).
pub fn test_clipboard_set_text(text : String) -> Bool {
  nb_host_test_clipboard_set_utf16(text, text.length()) != 0
}

///|
/// Test-only pasteboard reader backed by a private named `NSPasteboard` (never touches user clipboard).
pub fn test_clipboard_get_text() -> String {
  @bindings.read_pasteboard_utf16(fn(buf, cap) {
    nb_host_test_clipboard_get_utf16(buf, cap)
  })
}

///|
/// `clipboard_set_rich` for the private pasteboard of tests.
pub fn test_clipboard_set_rich(text : String, html : String) -> Bool {
  let bytes = @clip_codec.write_public_html(html)
  nb_host_test_clipboard_set_rich(text, text.length(), bytes, bytes.length()) !=
  0
}

///|
/// `clipboard_get_rich` for the private pasteboard of tests.
pub fn test_clipboard_get_rich() -> (String, String) {
  let (text, html) = @clip_codec.read_rich((buf, cap, max) => {
    nb_host_test_clipboard_get_rich(buf, cap, max)
  })
  (
    @bindings.decode_utf16_le_bytes(text.to_fixedarray(), text.length() / 2),
    @clip_codec.read_public_html(html),
  )
}
