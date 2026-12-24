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
#borrow(out5)
extern "C" fn nb_host_app_resource_counts(
  app_handle : Int64,
  out5 : FixedArray[UInt32],
) -> Int32 = "nb_host_app_resource_counts"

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
  AppInitFailed
  TargetInitFailed
  WindowInitFailed
  EventPollFailed
  CommandPending
  SavePngFailed
  DialogBeginFailed
}

///|
/// Opaque handle to a Windows host `AppContext` (zero global singleton).
struct AppContext {
  mut handle : Int64
  mut poll_buf : FixedArray[Byte]
  mut resize_poll_buf : FixedArray[Byte]
  dispatch_buf : FixedArray[UInt64]
  mut cmd_str_buf : FixedArray[Byte]
  mut view_focus : Map[UInt32, () -> Unit]?
  mut in_poll : Bool
  mut pending_poll_error : Bool
  mut fonts : @signal.FontHost?
  mut font_jobs : Array[FontJob]?
  mut stop_services : (() -> Unit)?
  /// By ticket, which belongs to the context like its format.
  image_formats : Map[Int32, @engine.ImageFormat]
}

///|
pub fn AppContext::new() -> AppContext raise HostError {
  AppContext::from_handle(nb_host_app_create())
}

///|
/// Explicit WARP (software D3D11) AppContext for headless CI and `--ci-smoke`.
pub fn AppContext::new_warp() -> AppContext raise HostError {
  AppContext::from_handle(nb_host_app_create_warp())
}

///|
fn AppContext::from_handle(handle : Int64) -> AppContext raise HostError {
  guard handle != 0L else { raise AppInitFailed }
  {
    handle,
    poll_buf: FixedArray::make(65536, b'\x00'),
    resize_poll_buf: FixedArray::make(4096, b'\x00'),
    dispatch_buf: FixedArray::make(128 * 3, 0UL),
    cmd_str_buf: FixedArray::make(4096, b'\x00'),
    in_poll: false,
    view_focus: None,
    pending_poll_error: false,
    fonts: None,
    font_jobs: None,
    stop_services: None,
    image_formats: Map([]),
  }
}

///|
pub fn AppContext::is_alive(self : AppContext) -> Bool {
  self.handle != 0L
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
/// Host resource counters for benchmarks (`docs/phase5-spec.md` §7). Reading them never takes an
/// Inspector snapshot. `surface_slots_in_flight` counts offscreen surface slots whose GPU
/// completion query has not signalled; swapchain presents are not tracked.
#derive(Eq, Debug, ToJson)
pub(all) struct WinResourceCounts {
  atlas_mono_pages : UInt32
  atlas_color_pages : UInt32
  atlas_evictions : UInt32
  surface_slots_in_flight : UInt32
  submits_accepted : UInt32
}

///|
pub fn AppContext::resource_counts(self : AppContext) -> WinResourceCounts? {
  let out = FixedArray::make(5, 0U)
  guard self.handle != 0L && nb_host_app_resource_counts(self.handle, out) != 0 else {
    return None
  }
  Some({
    atlas_mono_pages: out[0],
    atlas_color_pages: out[1],
    atlas_evictions: out[2],
    surface_slots_in_flight: out[3],
    submits_accepted: out[4],
  })
}

///|
/// Monotonic host timestamp in nanoseconds (`QueryPerformanceCounter`).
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
    self.view_focus = None
    self.fonts = None
    self.font_jobs = None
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
/// Host primary editing modifier (`@engine.mod_ctrl` on Windows).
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
/// Thread CPU time (`GetThreadTimes`).
extern "C" fn nb_host_thread_cpu_ns() -> UInt64 = "nb_host_thread_cpu_ns"

///|
/// Thread CPU clock (`GetThreadTimes`, 100 ns resolution) in nanoseconds.
pub fn host_thread_cpu_ns() -> UInt64 {
  nb_host_thread_cpu_ns()
}

///|
extern "C" fn nb_host_flush_stdout() = "nb_host_flush_stdout"

///|
pub fn host_flush_stdout() -> Unit {
  nb_host_flush_stdout()
}

///|
extern "C" fn nb_host_app_create_warp() -> Int64 = "nb_host_app_create_warp"

///|
extern "C" fn nb_host_app_d3d11_available(app_handle : Int64) -> Int32 = "nb_host_app_d3d11_available"

///|
extern "C" fn nb_host_app_is_warp(app_handle : Int64) -> Int32 = "nb_host_app_is_warp"

///|
extern "C" fn nb_host_app_device_gen(app_handle : Int64) -> UInt32 = "nb_host_app_device_gen"

///|
/// `true` when a D3D11 device (hardware or WARP) backs this AppContext.
pub fn AppContext::d3d11_available(self : AppContext) -> Bool {
  self.handle != 0L && nb_host_app_d3d11_available(self.handle) != 0
}

///|
/// `true` when this AppContext renders through the WARP software rasterizer.
pub fn AppContext::is_warp(self : AppContext) -> Bool {
  self.handle != 0L && nb_host_app_is_warp(self.handle) != 0
}

///|
/// D3D11 device generation (bumped after device-lost recovery).
pub fn AppContext::device_gen(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_device_gen(self.handle)
  }
}

///|
extern "C" fn nb_host_app_recover_device(app_handle : Int64) -> Int32 = "nb_host_app_recover_device"

///|
/// Makes a new D3D11 device when the last one was lost; `true` when one is there. Surfaces and
/// glyphs of the lost device stay gone, and every window is woken to draw again.
pub fn AppContext::recover_device(self : AppContext) -> Bool {
  self.handle != 0L && nb_host_app_recover_device(self.handle) != 0
}
