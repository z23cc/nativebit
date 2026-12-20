///|
/// P4.5 Android spike core (`docs/phase4-spec.md` §4.3, P-AND-1). The C ABI is scalar-only and
/// mirrored in `platform/android_spike/native/nb_android_spike.h`; the host calls
/// `moonbit_init()` once, then the exported `nb_android_spike_run_*` entry points.
#borrow(out6)
extern "C" fn nb_android_spike_protocol_versions(
  out6 : FixedArray[UInt32],
) -> Int32 = "nb_android_spike_protocol_versions"

///|
extern "C" fn nb_android_spike_u64_roundtrip(x : UInt64) -> UInt64 = "nb_android_spike_u64_roundtrip"

///|
#borrow(packet, rgba, out_w, out_h)
extern "C" fn nb_android_vk_render_nbfp(
  packet : FixedArray[Byte],
  packet_len : Int32,
  rgba : FixedArray[Byte],
  out_cap : Int32,
  out_w : FixedArray[Int32],
  out_h : FixedArray[Int32],
) -> Int32 = "nb_android_vk_render_nbfp"

///|
#borrow(base_bytes, sidecar_bytes)
extern "C" fn nb_android_spike_host_submit(
  frame_index : Int32,
  base_bytes : FixedArray[Byte],
  base_len : Int32,
  sidecar_bytes : FixedArray[Byte],
  sidecar_len : Int32,
) -> Int32 = "nb_android_spike_host_submit"

///|
extern "C" fn nb_host_shell_caps(app_handle : Int64) -> UInt32 = "nb_host_shell_caps"

///|
extern "C" fn nb_host_primary_mod(app_handle : Int64) -> UInt32 = "nb_host_primary_mod"

///|
const ABI_VERSION : Int32 = 1

///|
const STAT_HANDSHAKE_OK : Int32 = 0

///|
const STAT_FX_STATUS : Int32 = 1

///|
const STAT_FX_PACKET_BYTES : Int32 = 2

///|
const STAT_FX_W : Int32 = 3

///|
const STAT_FX_H : Int32 = 4

///|
const STAT_FX_FNV_HI : Int32 = 5

///|
const STAT_FX_FNV_LO : Int32 = 6

///|
const STAT_FX_FAILED_PROBE : Int32 = 7

///|
const STAT_FX_PIXEL0 : Int32 = 8

///|
const STAT_WB_FRAMES_SUBMITTED : Int32 = 17

///|
const STAT_WB_FRAMES_ACCEPTED : Int32 = 18

///|
const STAT_WB_BASE_BYTES0 : Int32 = 19

///|
const STAT_WB_CMDS0 : Int32 = 21

///|
const STAT_WB_QUADS0 : Int32 = 23

///|
const STAT_WB_SIDECAR_BYTES0 : Int32 = 25

///|
const STAT_WB_DARK_AFTER : Int32 = 27

///|
const STAT_WB_TOTAL_ROWS : Int32 = 28

///|
const STAT_WB_LAST_RESULT : Int32 = 29

///|
const STAT_WB_EFFECTIVE_CAPS : Int32 = 30

///|
const STAT_WB_SHELL_CAPS : Int32 = 31

///|
const STAT_WB_PRIMARY_MOD : Int32 = 32

///|
const STAT_COUNT : Int32 = 33

///|
/// Per-frame workbench stats are recorded for the first two frames only.
const WB_TRACKED_FRAMES : Int32 = 2

///|
let stats : FixedArray[Int32] = FixedArray::make(STAT_COUNT, 0)

///|
#export_name("nb_android_spike_abi_version")
pub fn nb_android_spike_abi_version() -> Int32 {
  ABI_VERSION
}

///|
#export_name("nb_android_spike_stat")
pub fn nb_android_spike_stat(idx : Int32) -> Int32 {
  if idx < 0 || idx >= STAT_COUNT {
    -1
  } else {
    stats[idx]
  }
}

///|
fn handshake_ok() -> Bool {
  let versions = FixedArray::make(6, 0U)
  let abi_value = 0xfedcba9876543210UL
  nb_android_spike_protocol_versions(versions) == 1 &&
  versions.iter().all(v => v == 1U) &&
  nb_android_spike_u64_roundtrip(abi_value) == abi_value
}

///|
/// Version handshake + high-bit `UInt64` round-trip, then renders the WARP fixture through the
/// host's Vulkan 1.1 offscreen renderer and checks all 9 reference pixels (2 LSB). Returns 0 on
/// success, 1 on a handshake mismatch, 2 when the render was not Accepted, 3 on a size mismatch,
/// 4 on a pixel mismatch (`STAT_FX_FAILED_PROBE`), and -1 on an encoder error.
#export_name("nb_android_spike_run_fixture")
pub fn nb_android_spike_run_fixture() -> Int32 {
  for i in STAT_HANDSHAKE_OK..<STAT_WB_FRAMES_SUBMITTED {
    stats[i] = 0
  }
  stats[STAT_FX_FAILED_PROBE] = -1
  if !handshake_ok() {
    return 1
  }
  stats[STAT_HANDSHAKE_OK] = 1
  let packet = fixture_packet() catch { _ => return -1 }
  stats[STAT_FX_PACKET_BYTES] = packet.length()
  let rgba = FixedArray::make(Width * Height * 4, b'\x00')
  let out_w = FixedArray::make(1, 0)
  let out_h = FixedArray::make(1, 0)
  let status = nb_android_vk_render_nbfp(
    packet,
    packet.length(),
    rgba,
    rgba.length(),
    out_w,
    out_h,
  )
  stats[STAT_FX_STATUS] = status
  if status != 0 {
    return 2
  }
  stats[STAT_FX_W] = out_w[0]
  stats[STAT_FX_H] = out_h[0]
  if out_w[0] != Width || out_h[0] != Height {
    return 3
  }
  let hash = fnv1a(rgba)
  stats[STAT_FX_FNV_HI] = hi32(hash)
  stats[STAT_FX_FNV_LO] = lo32(hash)
  for i, probe in probes {
    let actual = pixel(rgba, Width, probe.x, probe.y)
    stats[STAT_FX_PIXEL0 + i] = pack_rgba(actual)
    if stats[STAT_FX_FAILED_PROBE] < 0 &&
      !within_tolerance(actual, probe.expected) {
      stats[STAT_FX_FAILED_PROBE] = i
    }
  }
  if stats[STAT_FX_FAILED_PROBE] >= 0 {
    4
  } else {
    0
  }
}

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
fn record_frame(
  idx : Int32,
  base : FixedArray[Byte],
  sidecar : FixedArray[Byte],
) -> Unit raise {
  if idx >= WB_TRACKED_FRAMES {
    return
  }
  let packet = @engine.decode_packet(base)
  stats[STAT_WB_BASE_BYTES0 + idx] = base.length()
  stats[STAT_WB_CMDS0 + idx] = packet.cmds.length()
  stats[STAT_WB_QUADS0 + idx] = packet.quads.length()
  stats[STAT_WB_SIDECAR_BYTES0 + idx] = sidecar.length()
}

///|
/// Runs the real `examples/workbench_app` (100k-row VirtualList) through its Signal
/// `RuntimeHost`: first frame, the theme toggle as a command, second frame. Each NBFP v1 frame is
/// decoded here for stats and handed to `nb_android_spike_host_submit`. Returns 0 when both frames
/// were Accepted, 1 when frames were produced but not Accepted, and -1 on a load/decode error.
#export_name("nb_android_spike_run_workbench")
pub fn nb_android_spike_run_workbench(
  w_pt : Float,
  h_pt : Float,
  scale : Float,
  now_ns : UInt64,
) -> Int32 {
  for i in STAT_WB_FRAMES_SUBMITTED..<STAT_COUNT {
    stats[i] = 0
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  // The thin Vulkan renderer consumes NBFP v1 only, so no NBEX render capability is advertised.
  // Signal keeps no runtime copy of the shell caps, so the spike reports the shell's value.
  let primary_mod = nb_host_primary_mod(0L)
  stats[STAT_WB_SHELL_CAPS] = nb_host_shell_caps(0L).reinterpret_as_int()
  let wb = @wb_app.Workbench::load(
    platform="android",
    width=w_pt,
    height=h_pt,
    primary_mod~,
    host_caps=@engine.host_cap_none,
    icon_port=icons,
  ) catch {
    _ => return -1
  }
  let host = wb.host()
  if host.state() is Loaded && host.mount() != 0 {
    return -1
  }
  stats[STAT_WB_EFFECTIVE_CAPS] = wb.ext().effective_caps().reinterpret_as_int()
  stats[STAT_WB_PRIMARY_MOD] = wb.primary_mod().reinterpret_as_int()
  let d = host.driver()
  let mut decode_failed = false
  let submit = fn(bytes : FixedArray[Byte]) {
    let (base, sidecar) = match d.staged_ext_packet() {
      Some({ base, sidecar: Some(sidecar), .. }) => (base, sidecar)
      _ => (bytes, [])
    }
    let idx = stats[STAT_WB_FRAMES_SUBMITTED]
    stats[STAT_WB_FRAMES_SUBMITTED] = idx + 1
    record_frame(idx, base, sidecar) catch {
      _ => decode_failed = true
    }
    let result = decode_submit(
      nb_android_spike_host_submit(
        idx,
        base,
        base.length(),
        sidecar,
        sidecar.length(),
      ),
    )
    if result is Accepted {
      stats[STAT_WB_FRAMES_ACCEPTED] = stats[STAT_WB_FRAMES_ACCEPTED] + 1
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
  stats[STAT_WB_LAST_RESULT] = submit_code(second)
  let status = if decode_failed {
    -1
  } else if first is Some(Accepted) && second is Some(Accepted) {
    0
  } else {
    1
  }
  stats[STAT_WB_DARK_AFTER] = if wb.dark() { 1 } else { 0 }
  stats[STAT_WB_TOTAL_ROWS] = wb.total_rows()
  d.scene().release_all_shapes(shaper)
  wb.ext().release_icons()
  status
}
