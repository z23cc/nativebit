///|
/// iOS-P1 runtime probe (`docs/phase4-spec.md` §2.3 & §6.2 P-IOS-1): runs the real
/// `examples/workbench_app` through its Signal `RuntimeHost` and hands every NBFP v1 + NBEX v1 frame to
/// the shared Metal renderer (offscreen self-test or UIKit drawable) and receives the real
/// `NB_SUBMIT_*` code. The C ABI is scalar-only: the host must call `moonbit_init()` once first.
#borrow(base_bytes, sidecar_bytes)
extern "C" fn nb_ios_probe_host_submit(
  frame_index : Int32,
  base_bytes : FixedArray[Byte],
  base_len : Int32,
  sidecar_bytes : FixedArray[Byte],
  sidecar_len : Int32,
) -> Int32 = "nb_ios_probe_host_submit"

///|
extern "C" fn nb_host_app_caps(app_handle : Int64) -> UInt32 = "nb_host_app_caps"

///|
extern "C" fn nb_host_shell_caps(app_handle : Int64) -> UInt32 = "nb_host_shell_caps"

///|
extern "C" fn nb_host_primary_mod(app_handle : Int64) -> UInt32 = "nb_host_primary_mod"

///|
pub const IOS_PROBE_ABI_VERSION : Int32 = 1

///|
/// Indices into the stats returned by `nb_ios_probe_stat` after `nb_ios_probe_run_workbench`.
pub const STAT_FRAMES_SUBMITTED : Int32 = 0

///|
pub const STAT_FRAMES_ACCEPTED : Int32 = 1

///|
pub const STAT_SHAPES : Int32 = 2

///|
pub const STAT_ICONS : Int32 = 3

///|
pub const STAT_DARK_AFTER : Int32 = 4

///|
pub const STAT_TOTAL_ROWS : Int32 = 5

///|
pub const STAT_LAST_RESULT : Int32 = 6

///|
pub const STAT_EFFECTIVE_CAPS : Int32 = 7

///|
pub const STAT_SHELL_CAPS : Int32 = 8

///|
pub const STAT_PRIMARY_MOD : Int32 = 9

///|
pub const STAT_COUNT : Int32 = 10

///|
let stats : FixedArray[Int32] = FixedArray::make(STAT_COUNT, 0)

///|
fn decode_submit(code : Int32) -> @engine.SubmitResult {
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
fn submit_code(result : @engine.SubmitResult?) -> Int32 {
  match result {
    Some(Accepted) => 0
    Some(Retry) => 1
    Some(NeedFull) => 2
    Some(NeedReshape) => 3
    Some(UnsupportedFeature) => 4
    Some(NeedIconRefresh) => 5
    None => -1
  }
}

///|
#export_name("nb_ios_probe_abi_version")
pub fn nb_ios_probe_abi_version() -> Int32 {
  IOS_PROBE_ABI_VERSION
}

///|
#export_name("nb_ios_probe_stat")
pub fn nb_ios_probe_stat(idx : Int32) -> Int32 {
  if idx < 0 || idx >= STAT_COUNT {
    -1
  } else {
    stats[idx]
  }
}

///|
/// Build the workbench at `w_pt x h_pt @ scale`, render the first frame, toggle the theme as a
/// command, and render again. Returns 0 when both frames were Accepted, 1 when frames were
/// produced but not Accepted (e.g. no Metal device), and -1 when the workbench failed to load.
#export_name("nb_ios_probe_run_workbench")
pub fn nb_ios_probe_run_workbench(
  app_handle : Int64,
  w_pt : Float,
  h_pt : Float,
  scale : Float,
  now_ns : UInt64,
) -> Int32 {
  stats.fill(0)
  let shaper = IosTextShaper::new(app_handle)
  let icons = IosIconPort::new(app_handle)
  // Startup capability negotiation (`docs/phase4-spec.md` §1.3): Group 1 render caps gate NBEX,
  // the primary modifier comes from the iOS shell. Signal keeps no runtime copy of the Group 2
  // shell caps (hosts check them where they use them), so the probe reports the shell's value.
  let primary_mod = nb_host_primary_mod(app_handle)
  stats[STAT_SHELL_CAPS] = nb_host_shell_caps(app_handle).reinterpret_as_int()
  let wb = @wb_app.Workbench::load(
    platform="ios",
    width=w_pt,
    height=h_pt,
    safe_left=0.0,
    unified_titlebar=false,
    primary_mod~,
    host_caps=nb_host_app_caps(app_handle),
    icon_port=icons,
  ) catch {
    _ => return -1
  }
  let host = wb.host()
  if host.state() is Loaded && host.mount() != 0 {
    return -1
  }
  stats[STAT_EFFECTIVE_CAPS] = wb.ext().effective_caps().reinterpret_as_int()
  stats[STAT_PRIMARY_MOD] = wb.primary_mod().reinterpret_as_int()
  let d = host.driver()
  let submit = fn(bytes : FixedArray[Byte]) {
    let (base, sidecar) = match d.staged_ext_packet() {
      Some({ base, sidecar: Some(sidecar), .. }) => (base, sidecar)
      _ => (bytes, [])
    }
    let idx = stats[STAT_FRAMES_SUBMITTED]
    stats[STAT_FRAMES_SUBMITTED] = idx + 1
    let result = decode_submit(
      nb_ios_probe_host_submit(
        idx,
        base,
        base.length(),
        sidecar,
        sidecar.length(),
      ),
    )
    if result is Accepted {
      stats[STAT_FRAMES_ACCEPTED] = stats[STAT_FRAMES_ACCEPTED] + 1
    }
    result
  }
  let frame = fn(t : UInt64) {
    d.set_frame_time_ns(t)
    match
      host.flush_ext(
        shaper,
        submit~,
        viewport_w=w_pt,
        viewport_h=h_pt,
        scale~,
        clear_color=@nb.Color::rgb(15, 23, 42),
      ) {
      Frame(_, r) => r
      Refused(_) => None
    }
  }
  let first = frame(now_ns)
  wb.run_command(@wb_app.wb_cmd_toggle_theme)
  let second = frame(now_ns + 16_666_667UL)
  stats[STAT_LAST_RESULT] = submit_code(second)
  let status = if first is Some(Accepted) && second is Some(Accepted) {
    0
  } else {
    1
  }
  stats[STAT_SHAPES] = shaper.shaped
  stats[STAT_ICONS] = icons.resolved
  stats[STAT_DARK_AFTER] = if wb.dark() { 1 } else { 0 }
  stats[STAT_TOTAL_ROWS] = wb.total_rows()
  d.scene().release_all_shapes(shaper)
  wb.ext().release_icons()
  status
}
