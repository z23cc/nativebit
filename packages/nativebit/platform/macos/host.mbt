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
extern "C" fn nb_host_now_ns() -> UInt64 = "nb_host_now_ns"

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
struct AppContext {
  mut fonts : @signal.FontHost?
  mut handle : Int64
  mut poll_buf : FixedArray[Byte]
  mut resize_poll_buf : FixedArray[Byte]
  dispatch_buf : FixedArray[UInt64]
  mut cmd_str_buf : FixedArray[Byte]
  mut in_poll : Bool
  mut pending_poll_error : Bool
  mut stop_services : (() -> Unit)?
  /// By ticket, which belongs to the context like its format.
  image_formats : Map[Int32, @engine.ImageFormat]
  mut view_focus : Map[UInt32, () -> Unit]?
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
    fonts: None,
    poll_buf: FixedArray::make(65536, b'\x00'),
    resize_poll_buf: FixedArray::make(4096, b'\x00'),
    dispatch_buf: FixedArray::make(128 * 3, 0UL),
    cmd_str_buf: FixedArray::make(4096, b'\x00'),
    in_poll: false,
    pending_poll_error: false,
    stop_services: None,
    image_formats: Map([]),
    view_focus: None,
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
pub fn AppContext::attach_services(
  self : AppContext,
  attach : (Int64) -> (() -> Unit, () -> Unit),
) -> () -> Unit {
  guard self.handle != 0L && self.stop_services is None else { return () => () }
  let (drain, stop) = attach(self.handle)
  self.stop_services = Some(stop)
  drain
}

///|
pub fn AppContext::destroy(self : AppContext) -> Unit {
  if self.stop_services is Some(stop) {
    self.stop_services = None
    stop()
  }
  if self.handle != 0L {
    active_live_resize_hooks.remove(self.handle)
    nb_host_clear_live_resize_callback(self.handle)
    self.view_focus = None
    self.fonts = None
    nb_host_app_destroy(self.handle)
    self.handle = 0L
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
/// Group 2 host shell & input capabilities (`@host.shell_cap_*`).
pub fn AppContext::shell_caps(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    @host.shell_cap_none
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
