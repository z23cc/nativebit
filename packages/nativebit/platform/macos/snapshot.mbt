///|
#borrow(existing, new_path)
extern "C" fn posix_link(existing : Bytes, new_path : Bytes) -> Int32 = "link"

///|
#borrow(path)
extern "C" fn posix_unlink(path : Bytes) -> Int32 = "unlink"

///|
extern "C" fn posix_usleep(us : UInt32) -> Int32 = "usleep"

///|
#derive(Debug)
priv suberror SnapshotError {
  InvalidArgs(String)
  NotAccepted(Int32)
  /// An image was still loading after `snapshot_image_wait_ns`.
  ImagesNotLoaded
  /// The path already exists or its filesystem cannot hard-link.
  WriteRefused(String)
}

///|
priv struct SnapshotRequest {
  path : String
  size : (Int32, Int32)?
}

///|
/// Offscreen initial-frame snapshot, opted into only when argv[1] is `--nb-snapshot`:
/// `<exe> --nb-snapshot <path.png> [--nb-size WxH] [app args...]`. Arguments after this group are
/// left to the app, so a value such as `--open --nb-snapshot` never triggers it.
fn parse_snapshot_args(
  args : Array[String],
) -> SnapshotRequest? raise SnapshotError {
  guard args.length() >= 2 && args[1] == "--nb-snapshot" else { return None }
  guard args.length() >= 3 && args[2] != "" && !args[2].has_prefix("--") else {
    raise InvalidArgs("--nb-snapshot requires a PNG path")
  }
  guard args.length() >= 4 && args[3] == "--nb-size" else {
    return Some({ path: args[2], size: None, })
  }
  guard args.length() >= 5 && parse_snapshot_size(args[4]) is Some(size) else {
    raise InvalidArgs("--nb-size requires WIDTHxHEIGHT")
  }
  Some({ path: args[2], size: Some(size), })
}

///|
fn parse_snapshot_size(raw : String) -> (Int32, Int32)? {
  let parts = raw.split("x").collect()
  guard parts is [w, h] else { return None }
  guard parse_snapshot_dim(w) is Some(wv) && parse_snapshot_dim(h) is Some(hv) else {
    return None
  }
  Some((wv, hv))
}

///|
fn parse_snapshot_dim(s : StringView) -> Int32? {
  guard s.length() > 0 && s.length() <= 5 else { return None }
  let mut v = 0
  for ch in s {
    guard ch >= '0' && ch <= '9' else { return None }
    v = v * 10 + (ch.to_int() - '0'.to_int())
  }
  Some(v)
}

///|
fn c_path(s : String) -> Bytes {
  let utf8 = string_to_utf8_bytes(s)
  Bytes::makei(utf8.length() + 1, i => {
    if i < utf8.length() {
      utf8[i]
    } else {
      b'\x00'
    }
  })
}

///|
/// Encode to a sibling temp file, then hard-link it into place: `link` fails with EEXIST instead of
/// replacing, so an existing file at `path` is never overwritten. Filesystems without hard links
/// refuse the write the same way.
fn save_png_new(target : OffscreenTarget, path : String) -> Unit raise {
  let tmp = "\{path}.nb-snapshot-\{host_now_ns()}.tmp"
  let tmp_c = c_path(tmp)
  defer posix_unlink(tmp_c) |> ignore
  target.save_png(string_to_utf8_bytes(tmp))
  guard posix_link(tmp_c, c_path(path)) == 0 else { raise WriteRefused(path) }
}

///|
/// An offscreen target behind the Signal host loop: frames only, no IME, clipboard or AX client.
priv struct SnapshotPort {
  target : OffscreenTarget
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn submit(self, bytes) {
  self.target.submit_packet(bytes)
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn discard_ime(_, _) {
  ()
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn write_clipboard(
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn read_clipboard(_) {
  ""
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn ax_active(_) {
  false
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn publish_ax(_, _, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn now_ns(_) {
  host_now_ns()
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn supports_ext(_) {
  true
}

///|
impl @signal_host.SignalWindowPort for SnapshotPort with fn submit_ext(
  self,
  base_bytes,
  sidecar_bytes,
  _,
  _,
) {
  self.target.submit_packet_ext(base_bytes, sidecar_bytes)
}

///|
/// `run_signal`'s counterpart of `run_snapshot`: mounts `host` on an offscreen Metal target at
/// scale 1, renders until a frame is accepted and no image is loading, and writes it as a PNG.
/// The image depends only on what the bundle builds on mount and the size: an animation shows
/// its first frame.
fn run_signal_snapshot(
  host : @runtime_abi.RuntimeHost,
  req : SnapshotRequest,
  width : Int32,
  height : Int32,
) -> Unit raise {
  let (w, h) = req.size.unwrap_or((width, height))
  @signal_host.validate_window_size(w, h)
  let ctx = AppContext::new()
  defer ctx.destroy()
  @host.check_nbax_v7(ctx.shell_caps())
  let target = OffscreenTarget::new(ctx, w, h)
  defer target.destroy()
  let shaper = MacosTextShaper::new(ctx)
  host.driver().set_primary_mod(ctx.primary_mod())
  host
  .driver()
  .set_surface_host(Some(signal_surface_host(ctx, () => 1.0, still=true)))
  let sig = SignalMacHost::new(
    host,
    SnapshotPort::{ target, },
    width_pt=Float::from_int(w),
    height_pt=Float::from_int(h),
  )
  defer sig.shutdown() |> ignore
  settle_snapshot(
    step=() => {
      let report = sig.step_report(shaper)
      sig.check_mount()
      report
    },
    pictures_pending=() => host.driver().pictures_pending(),
    now_ns=host_now_ns,
    pump=() => {
      // The dispatch pump does not block without a window.
      posix_usleep(2000U) |> ignore
      ctx.ack_barrier(sig.process(ctx.poll_dispatch(wait_ms=0)))
    },
  )
  save_png_new(target, req.path)
  println("NATIVEBIT_SNAPSHOT_OK path=\{req.path} size=\{w}x\{h}")
}

///|
/// Steps until the last frame is accepted and no picture is loading.
///
/// `snapshot_max_frames` bounds the steps in a row that leave a frame missing: before the first
/// accepted one, and after one that failed or was not accepted. Once a frame is accepted, a step
/// that finds nothing to draw waits for the pictures, up to `snapshot_image_wait_ns`.
fn settle_snapshot(
  step~ : () -> @signal_host.StepReport raise,
  pictures_pending~ : () -> Bool,
  now_ns~ : () -> UInt64,
  pump~ : () -> Unit raise,
) -> Unit raise {
  let give_up_ns = now_ns() + snapshot_image_wait_ns
  let mut missing = true
  let mut tries = 0
  while true {
    let report = step()
    if report.code == 0 {
      missing = false
      tries = 0
    } else if missing || report.submitted is Some(_) || report.error != 0 {
      missing = true
      tries = tries + 1
      guard tries < snapshot_max_frames else {
        raise NotAccepted(snapshot_max_frames)
      }
      continue
    }
    if !pictures_pending() {
      break
    }
    guard now_ns() < give_up_ns else { raise ImagesNotLoaded }
    pump()
  }
}

///|
/// Steps in a row without the frame they owe before the snapshot gives up.
let snapshot_max_frames : Int32 = 16

///|
/// How long the snapshot waits for images that load on mount.
let snapshot_image_wait_ns : UInt64 = 10_000_000_000UL
