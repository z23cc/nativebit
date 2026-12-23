///|
#borrow(existing, new_path)
extern "C" fn posix_link(existing : Bytes, new_path : Bytes) -> Int32 = "link"

///|
#borrow(path)
extern "C" fn posix_unlink(path : Bytes) -> Int32 = "unlink"

///|
#derive(Debug)
priv suberror SnapshotError {
  InvalidArgs(String)
  NotAccepted(Int32)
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
/// `run_signal`'s counterpart of `run_snapshot`: mounts `host` on an offscreen Metal target at
/// scale 1, renders until a frame is accepted and writes it as a PNG. The image depends only on
/// what the bundle builds on mount and the size.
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
  @host.check_nbax_v6(ctx.shell_caps())
  let target = OffscreenTarget::new(ctx, w, h)
  defer target.destroy()
  let shaper = MacosTextShaper::new(ctx)
  host.driver().set_primary_mod(ctx.primary_mod())
  let sig = SignalMacHost::new(
    host,
    SnapshotPort::{ target, },
    width_pt=Float::from_int(w),
    height_pt=Float::from_int(h),
  )
  defer host.close() |> ignore
  let mut accepted = false
  for _i = 0; _i < snapshot_max_frames && !accepted; _i = _i + 1 {
    accepted = sig.step(shaper) == 0
    sig.check_mount()
  }
  guard accepted else { raise NotAccepted(snapshot_max_frames) }
  save_png_new(target, req.path)
  println("NATIVEBIT_SNAPSHOT_OK path=\{req.path} size=\{w}x\{h}")
}

///|
/// Maximum initial frames tried before the snapshot gives up.
let snapshot_max_frames : Int32 = 16
