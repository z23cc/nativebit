///|
#borrow(png, paths, text)
extern "C" fn write_data(
  handle : Int64,
  kind : Int32,
  png : Bytes,
  n : Int32,
  paths : String,
  units : Int32,
  text : String,
  len : Int32,
) -> Int32 = "nb_host_transfer"

///|
pub fn NativeWindow::transfer(
  self : NativeWindow,
  kind : Int32,
  png : Bytes,
  paths : String,
  text : String,
) -> Int32 {
  let n = png.length()
  let units = paths.length()
  write_data(self.handle, kind, png, n, paths, units, text, text.length())
}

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
extern "C" fn nb_host_window_set_frame_demand(
  window_handle : Int64,
  active : Int32,
) = "nb_host_window_set_frame_demand"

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
/// Live interactive Win32 window + D3D11 flip-model swapchain (zero-reentry WndProc).
struct NativeWindow {
  mut handle : Int64
  mut views : ViewBindings?
  mut popups : @popups.Session?
  id : UInt32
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
  { handle, views: None, popups: None, id, }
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
/// On Windows, caps the pump wait at ~16 ms while demand is active and sleeps fully at zero demand.
pub fn NativeWindow::set_frame_demand(
  self : NativeWindow,
  active : Bool,
) -> Unit {
  if self.handle != 0L {
    nb_host_window_set_frame_demand(self.handle, if active { 1 } else { 0 })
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
  if self.views is Some(v) && !(v.stage)() {
    return NeedFull
  }
  self.with_popups(() => {
    decode_submit_code(
      nb_host_window_submit(self.handle, packet_bytes, packet_bytes.length()),
    )
  })
}

///|
pub fn NativeWindow::destroy(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    if self.views is Some(v) {
      self.views = None
      (v.close)()
    }
    if self.popups is Some(p) {
      p.detach()
      self.popups = None
    }
    nb_host_window_destroy(self.handle)
    self.handle = 0L
  }
}

///|
pub fn NativeWindow::set_cursor(
  self : NativeWindow,
  kind : @host.CursorKind,
) -> Unit {
  if self.handle == 0L {
    return
  }
  nb_host_window_set_cursor(self.handle, kind.code())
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
/// Query `(titlebar_h_pt, safe_left_pt)` of the fused Win32 titlebar (`safe_left` is 0: caption buttons sit on the right).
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
  if self.views is Some(v) && !(v.stage)() {
    return NeedFull
  }
  self.with_popups(() => {
    decode_submit_code(
      nb_host_window_submit_ext(
        self.handle,
        base_bytes,
        base_bytes.length(),
        sidecar_bytes,
        sidecar_bytes.length(),
      ),
    )
  })
}

///|
#borrow(title_utf8)
extern "C" fn nb_win_window_create_standard(
  app_handle : Int64,
  title_utf8 : Bytes,
  title_len : Int32,
  width_pt : Int32,
  height_pt : Int32,
) -> Int64 = "nb_win_window_create_standard"

///|
/// The standard top-level window `run` opens (system caption, standard frame), unlike the
/// `NativeWindow::open` peers.
pub fn NativeWindow::standard(
  app : AppContext,
  title : String,
  width_pt : Int32,
  height_pt : Int32,
) -> NativeWindow raise HostError {
  let name = @utf8.encode(title)
  let handle = nb_win_window_create_standard(
    app.handle,
    name,
    name.length(),
    width_pt,
    height_pt,
  )
  guard handle != 0L else { raise WindowInitFailed }
  { handle, views: None, popups: None, id: nb_host_window_id(handle), }
}

///|
#borrow(data)
extern "C" fn nb_win_set_controls(
  handle : Int64,
  gen : UInt32,
  data : FixedArray[Float],
  count : Int32,
) = "nb_win_set_controls"

///|
fn pack_hit_rects(items : Array[(Float, @nb.Rect)]) -> FixedArray[Float] {
  let flat = FixedArray::make(items.length() * 5, 0.0F)
  for i, item in items {
    let (kind, r) = item
    let o = i * 5
    flat[o] = r.x
    flat[o + 1] = r.y
    flat[o + 2] = r.w
    flat[o + 3] = r.h
    flat[o + 4] = kind
  }
  flat
}

///|
pub fn NativeWindow::set_window_controls(
  self : NativeWindow,
  gen : UInt32,
  controls : Array[(Float, @nb.Rect)],
) -> Unit {
  nb_win_set_controls(
    self.handle,
    gen,
    pack_hit_rects(controls),
    controls.length(),
  )
}

///|
#borrow(data)
extern "C" fn nb_win_set_resize_regions(
  handle : Int64,
  gen : UInt32,
  data : FixedArray[Float],
  count : Int32,
) = "nb_win_set_resize_regions"

///|
pub fn NativeWindow::set_resize_regions(
  self : NativeWindow,
  gen : UInt32,
  regions : Array[(Float, @nb.Rect)],
) -> Unit {
  nb_win_set_resize_regions(
    self.handle,
    gen,
    pack_hit_rects(regions),
    regions.length(),
  )
}

///|
extern "C" fn nb_win_window_action(handle : Int64, action : Int32) -> Int32 = "nb_win_window_action"

///|
pub fn NativeWindow::window_maximized(self : NativeWindow) -> Bool {
  nb_win_window_action(self.handle, 0) != 0
}

///|
pub fn NativeWindow::minimize_window(self : NativeWindow) -> Bool {
  nb_win_window_action(self.handle, 1) != 0
}

///|
pub fn NativeWindow::toggle_maximize_window(self : NativeWindow) -> Bool {
  nb_win_window_action(self.handle, 2) != 0
}

///|
pub fn NativeWindow::close_window(self : NativeWindow) -> Bool {
  nb_win_window_action(self.handle, 3) != 0
}
