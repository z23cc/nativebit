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
/// Maximum initial frames tried before the snapshot gives up.
let snapshot_max_frames : Int32 = 16

///|
/// Render the app's initial state once into an offscreen Metal target and write it as a PNG.
/// Opens no window and never bootstraps NSApplication; frame tasks, sources, files and commands
/// are not driven, so the image depends only on `init` and the size.
fn[S, M] run_snapshot(
  app : @element.App[S, M],
  init : S,
  req : SnapshotRequest,
  width : Int32,
  height : Int32,
  nbax_v2 : Bool,
  nbax_v3 : Bool,
  nbax_v4 : Bool,
  nbax_v5 : Bool,
) -> Unit raise {
  let (w, h) = req.size.unwrap_or((width, height))
  @element.validate_window_size(w, h)
  let ctx = AppContext::new()
  defer ctx.destroy()
  check_run_nbax(ctx, nbax_v2, nbax_v3, nbax_v4, nbax_v5)
  let target = OffscreenTarget::new(ctx, w, h)
  defer target.destroy()
  let shaper = MacosTextShaper::new(ctx)
  let icons = MacosIconPort::new(ctx)
  let host = @element.NoopHostOutbound::new()
  let clipboard = @element.NoopClipboard::new()
  let w_f = Float::from_int(w)
  let h_f = Float::from_int(h)
  let rt = @element.Runtime::new(app, init, w_f, h_f, 1.0)
  defer rt.dispose(shaper, icons)
  rt.set_host_caps(ctx.caps())
  rt.set_shell_caps(
    ctx.shell_caps() &
    (run_shell_caps | run_nbax_cap(nbax_v2, nbax_v3, nbax_v4, nbax_v5)),
  )
  rt.set_primary_mod(ctx.primary_mod())
  rt.set_double_click_interval_ns(double_click_interval_ns())
  // A live window reports its first layout through the same signal.
  rt.process_events_with_host(
    [Signal(0U, host_now_ns(), ViewportChanged(w, h, 1.0))],
    host_now_ns(),
    shaper,
    host,
    clipboard,
  )
  let session = @element.WindowSession::new(rt, 0U)
  let submit = fn(base : FixedArray[Byte], sidecar : FixedArray[Byte]) {
    target.submit_packet_ext(base, sidecar)
  }
  let metrics = fn() -> (Int32, Int32, Float)? { Some((w, h, 1.0)) }
  let mut accepted = false
  for _i = 0; _i < snapshot_max_frames && !accepted; _i = _i + 1 {
    let res = session.render(
      host_now_ns(),
      shaper,
      icons,
      host,
      clipboard,
      submit,
      metrics,
    )
    accepted = res is Some(Accepted)
  }
  guard accepted else { raise NotAccepted(snapshot_max_frames) }
  save_png_new(target, req.path)
  println("NATIVEBIT_SNAPSHOT_OK path=\{req.path} size=\{w}x\{h}")
}
