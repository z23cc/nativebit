///|
extern "C" fn nb_win_test_create_logical_window(
  app_handle : Int64,
  width_pt : Int32,
  height_pt : Int32,
  scale_factor : Float,
) -> Int64 = "nb_win_test_create_logical_window"

///|
#borrow(text_utf16)
extern "C" fn nb_win_test_enqueue_key(
  app_handle : Int64,
  window_id : UInt32,
  vk : UInt32,
  extended_flag : UInt32,
  mods : UInt32,
  phase : Int32,
  text_utf16 : String,
  text_len : Int32,
) -> Int32 = "nb_win_test_enqueue_key"

///|
extern "C" fn nb_win_test_enqueue_focus_barrier(
  app_handle : Int64,
  from_window_id : UInt32,
  to_window_id : UInt32,
) -> UInt64 = "nb_win_test_enqueue_focus_barrier"

///|
#borrow(out_ltrb4, out_session_id, out_edit_seq)
extern "C" fn nb_win_test_query_tsf_caret_screen_rect(
  window_handle : Int64,
  out_ltrb4 : FixedArray[Int32],
  out_session_id : FixedArray[UInt32],
  out_edit_seq : FixedArray[UInt64],
) -> Int32 = "nb_win_test_query_tsf_caret_screen_rect"

///|
#borrow(out_ltrb4, out_rev)
extern "C" fn nb_win_test_query_uia_node_screen_rect(
  window_handle : Int64,
  packed_id : UInt64,
  out_ltrb4 : FixedArray[Int32],
  out_rev : FixedArray[UInt32],
) -> Int32 = "nb_win_test_query_uia_node_screen_rect"

///|
extern "C" fn nb_win_test_window_set_origin_px(
  window_handle : Int64,
  origin_x_px : Int32,
  origin_y_px : Int32,
  scale_factor : Float,
) -> Int32 = "nb_win_test_window_set_origin_px"

///|
extern "C" fn nb_win_test_window_set_next_submit_retry(
  window_handle : Int64,
  force_retry : Int32,
) -> Int32 = "nb_win_test_window_set_next_submit_retry"

///|
extern "C" fn nb_win_test_idle_pump_count(app_handle : Int64) -> Int32 = "nb_win_test_idle_pump_count"

///|
/// Headless test hook: a logical (HWND-less) window rendered offscreen by the host.
pub fn AppContext::test_create_logical_window(
  self : AppContext,
  width_pt : Int32,
  height_pt : Int32,
  scale : Float,
) -> NativeWindow raise HostError {
  guard self.handle != 0L else { raise WindowInitFailed }
  let handle = nb_win_test_create_logical_window(
    self.handle,
    width_pt,
    height_pt,
    scale,
  )
  guard handle != 0L else { raise WindowInitFailed }
  { handle, views: None, popups: None, id: nb_host_window_id(handle), }
}

///|
/// Headless test hook: inject one Win32 key (`phase` 0 down / 1 up / 2 repeat) exactly as the
/// WndProc would encode it; `text` carries the WM_CHAR characters (may be empty).
pub fn AppContext::test_enqueue_key(
  self : AppContext,
  window_id : UInt32,
  vk : UInt32,
  extended : Bool,
  mods : UInt32,
  phase : Int32,
  text : String,
) -> Bool {
  self.handle != 0L &&
  nb_win_test_enqueue_key(
    self.handle,
    window_id,
    vk,
    if extended {
      1U
    } else {
      0U
    },
    mods,
    phase,
    text,
    text.length(),
  ) ==
  1
}

///|
/// Headless test hook: WindowFocusChanged(false) for `from` + WindowFocusChanged(true) for `to`
/// carrying a fresh 64-bit focus barrier serial (returned).
pub fn AppContext::test_enqueue_focus_barrier(
  self : AppContext,
  from_window_id : UInt32,
  to_window_id : UInt32,
) -> UInt64 {
  if self.handle == 0L {
    0UL
  } else {
    nb_win_test_enqueue_focus_barrier(self.handle, from_window_id, to_window_id)
  }
}

///|
/// Number of pump wakes that produced no work (0 while the app is silent).
pub fn AppContext::test_idle_pump_count(self : AppContext) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_win_test_idle_pump_count(self.handle)
  }
}

///|
pub fn NativeWindow::test_set_origin_px(
  self : NativeWindow,
  x_px : Int32,
  y_px : Int32,
  scale : Float,
) -> Bool {
  self.handle != 0L &&
  nb_win_test_window_set_origin_px(self.handle, x_px, y_px, scale) == 1
}

///|
pub fn NativeWindow::test_set_next_submit_retry(
  self : NativeWindow,
  force_retry : Bool,
) -> Bool {
  self.handle != 0L &&
  nb_win_test_window_set_next_submit_retry(
    self.handle,
    if force_retry {
      1
    } else {
      0
    },
  ) ==
  1
}

///|
/// TSF `GetTextExt` result for the last Accepted frame: `(l, t, r, b, session, edit_seq)`.
pub fn NativeWindow::test_query_tsf_caret_screen_rect(
  self : NativeWindow,
) -> (Int32, Int32, Int32, Int32, UInt32, UInt64)? {
  if self.handle == 0L {
    return None
  }
  let r : FixedArray[Int32] = FixedArray::make(4, 0)
  let sess : FixedArray[UInt32] = FixedArray::make(1, 0U)
  let seq : FixedArray[UInt64] = FixedArray::make(1, 0UL)
  if nb_win_test_query_tsf_caret_screen_rect(self.handle, r, sess, seq) == 1 {
    Some((r[0], r[1], r[2], r[3], sess[0], seq[0]))
  } else {
    None
  }
}

///|
/// UIA `BoundingRectangle` of `packed_id` for the last Accepted frame: `(l, t, r, b, rev)`.
pub fn NativeWindow::test_query_uia_node_screen_rect(
  self : NativeWindow,
  packed_id : UInt64,
) -> (Int32, Int32, Int32, Int32, UInt32)? {
  if self.handle == 0L {
    return None
  }
  let r : FixedArray[Int32] = FixedArray::make(4, 0)
  let rev : FixedArray[UInt32] = FixedArray::make(1, 0U)
  if nb_win_test_query_uia_node_screen_rect(self.handle, packed_id, r, rev) == 1 {
    Some((r[0], r[1], r[2], r[3], rev[0]))
  } else {
    None
  }
}

///|
#borrow(paths_utf16)
extern "C" fn nb_win_test_push_files_dropped(
  window_handle : Int64,
  paths_utf16 : String,
  len_u16 : Int32,
  x_pt : Float,
  y_pt : Float,
) -> Int32 = "nb_win_test_push_files_dropped"

///|
/// Headless test hook: deliver `paths` as an Explorer drop at the window origin.
pub fn NativeWindow::test_push_files_dropped(
  self : NativeWindow,
  paths : Array[String],
) -> Bool {
  let joined = paths.join("\u{0}")
  nb_win_test_push_files_dropped(self.handle, joined, joined.length(), 0.0, 0.0) ==
  1
}

///|
/// Test value: a window with id `id` and no native window behind it; every native call on it
/// is a no-op.
pub fn NativeWindow::test_detached(id : UInt32) -> NativeWindow {
  { handle: 0L, views: None, popups: None, id, }
}
