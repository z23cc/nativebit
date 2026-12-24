///|
#derive(Eq, Debug)
pub(all) enum VideoError {
  LoadFailed
  UnsupportedFormat
  Network
  AutoplayBlocked
  MissingDecoder
}

///|
pub fn VideoError::message(self : VideoError) -> String {
  match self {
    LoadFailed => "Video could not be loaded"
    UnsupportedFormat => "Unsupported video format"
    Network => "Video unavailable"
    AutoplayBlocked => "Playback blocked"
    MissingDecoder => "Video decoder unavailable"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct VideoWish {
  src : String
  paused : Bool
  muted : Bool
  volume : Double
  rate : Double
  repeat : Bool
}

///|
pub fn VideoWish::new(
  src : String,
  paused~ : Bool = true,
  muted~ : Bool = false,
  volume~ : Double = 1.0,
  rate~ : Double = 1.0,
  repeat~ : Bool = false,
) -> VideoWish {
  { src, paused, muted, volume, rate, repeat, }
}

///|
#derive(Eq, Debug)
pub(all) enum VideoPicture {
  New
  Same
  NoPicture
}

///|
/// One read of the player's clock. A frame stays available until placed or superseded.
#derive(Eq, Debug)
pub(all) struct VideoSample {
  generation : Int32
  width : Int32
  height : Int32
  time : Double
  duration : Double
  completed : Int32
  picture : VideoPicture
  network_wait : Bool
  buffering : Bool
  ended : Bool
  error : VideoError?
}

///|
/// One instance per source generation. Only the UI thread may publish a frame.
pub(all) struct VideoPlayer {
  control : (Bool, Double, Double) -> Unit
  seek : (Int32, Double) -> Unit
  /// Check for a change while awaiting a seek. A negative delay cancels the wake.
  changed : (Int32) -> Bool
  sample : () -> VideoSample
  place : (@engine.SurfaceRef) -> Bool
  close : () -> Unit
}

///|
pub(all) enum VideoBase {
  Desktop(String)
  Page
}

///|
pub(all) struct VideoPort {
  base : VideoBase
  open : (Int64, String, Int32) -> VideoPlayer?
}

///|
fn VideoBase::resolve(base : VideoBase, src : String) -> String? {
  guard !src.is_empty() && !src.iter().any(c => c.is_ascii_control()) else {
    return None
  }
  if base is Page && src.has_prefix("data:video/") {
    return Some(src)
  }
  if src.to_lower().has_prefix("https://") {
    let rest = src[8:]
    guard !rest.is_empty() &&
      !rest.contains_any(chars=" \\") &&
      !rest.has_prefix("/") &&
      !rest.has_prefix("?") &&
      !rest.has_prefix("#") else {
      return None
    }
    return Some("https://" + rest.to_owned())
  }
  let path = src.replace_all(old="\\", new="/")
  guard !path.has_prefix("//") else { return None }
  match base {
    Page =>
      if src.has_prefix("blob:") || !src.contains(":") {
        Some(src)
      } else {
        None
      }
    Desktop(cwd) => {
      let dir = cwd.replace_all(old="\\", new="/")
      let drive = (p : String) => {
        p.length() >= 3 &&
        p[1:3] == ":/" &&
        p.iter().next().unwrap().is_ascii_alphabetic()
      }
      if drive(path) {
        guard drive(dir) && !path[2:].contains(":") else { return None }
        return Some(path)
      }
      guard !path.contains(":") && !dir.has_prefix("//") else { return None }
      if path.has_prefix("/") {
        return if dir.has_prefix("/") { Some(path) } else { None }
      }
      guard dir.has_prefix("/") || drive(dir) else { return None }
      Some(dir.trim_end(chars="/").to_owned() + "/" + path)
    }
  }
}

///|
#derive(Eq, Debug)
pub struct VideoState {
  time : Double
  duration : Double
  width : Int32
  height : Int32
  buffering : Bool
  completed : Int32
  ends : Int32
  ended : Bool
  error : VideoError?
}

///|
fn empty_video() -> VideoState {
  {
    time: 0.0,
    duration: 0.0,
    width: 0,
    height: 0,
    buffering: false,
    completed: 0,
    ends: 0,
    ended: false,
    error: None,
  }
}

///|
struct Video {
  report : Signal[VideoState]
  request : Signal[(Int32, Double)]
  retries : Signal[Int32]
}

///|
pub fn Video::state(self : Video) -> VideoState {
  self.report.get()
}

///|
/// Returns the request number that will appear in `completed` on publication.
pub fn Video::seek(self : Video, seconds : Double) -> Int32 {
  let n = self.request.peek().0 + 1
  self.request.set(
    (n, if seconds.is_finite() { seconds.max(0.0) } else { 0.0 }),
  )
  n
}

///|
/// Start a new source generation on the next update, even when the wish is unchanged.
pub fn Video::retry(self : Video) -> Int32 {
  let n = self.retries.peek() + 1
  self.retries.set(n)
  n
}

///|
priv struct VideoView {
  mut retried : Int32
  api : Video
  port : VideoPort
  frame : @engine.StableId
  picture : @engine.StableId
  mut wish : VideoWish
  mut generation : Int32
  mut player : VideoPlayer?
  mut sent : (Bool, Double, Double)?
  mut pending : (Int32, Double)?
  mut issued : Int32
  mut observed : Int32
  mut surface : @engine.SurfaceRef?
  mut active : Bool
  mut owes : Bool
  mut device : UInt32
  mut position : Double
  mut last : UInt64?
  mut progress : UInt64
  mut at_end : Bool
  mut deadline : UInt64?
  mut waiting : (UInt64, Int32)?
}

///|
fn VideoView::control(v : VideoView, play : Bool) -> Unit {
  guard v.player is Some(p) else { return }
  let w = v.wish
  let volume = if w.muted || !w.volume.is_finite() {
    0.0
  } else {
    w.volume.clamp(min=0.0, max=1.0)
  }
  let rate = if w.rate.is_finite() && w.rate > 0.0 { w.rate } else { 1.0 }
  if v.sent != Some((play, volume, rate)) {
    v.sent = Some((play, volume, rate))
    (p.control)(play, volume, rate)
  }
}

///|
fn VideoView::suspend(v : VideoView) -> Unit {
  v.waiting = None
  if v.deadline is Some(_) && v.player is Some(p) {
    (p.changed)(-1) |> ignore
  }
  v.deadline = None
  v.active = false
  v.control(false)
}

///|
fn VideoView::close(v : VideoView) -> Unit {
  v.suspend()
  if v.player is Some(p) {
    v.player = None
    (p.close)()
  }
  v.owes = false
  v.sent = None
  v.issued = 0
}

///|
fn VideoView::release(v : VideoView, host : SurfaceHost) -> Unit {
  if v.surface is Some(s) {
    @engine.SurfacePort::release(host.pixels, s)
    v.surface = None
  }
}

///|
fn VideoView::fail(v : VideoView, host : SurfaceHost, e : VideoError) -> Bool {
  v.close()
  v.release(host)
  v.api.report.set_if_changed({ ..empty_video(), error: Some(e), })
}

///|
fn VideoView::lost(v : VideoView, h : SurfaceHost) -> Bool {
  v.player is Some(_) &&
  (
    v.device != h.pixels.device_gen() ||
    (v.surface is Some(s) && !@engine.SurfacePort::is_alive(h.pixels, s))
  )
}

///|
fn VideoView::ready(v : VideoView, d : SceneDriver) -> Bool {
  if v.deadline is Some(due) && v.player is Some(p) {
    d.frame_ns >= due ||
    (p.changed)(((due - d.frame_ns + 999_999UL) / 1_000_000UL).to_int())
  } else {
    v.active
  }
}

///|
fn VideoView::step(v : VideoView, d : SceneDriver) -> Bool {
  guard d.surface_host() is Some(h) &&
    !h.snapshot &&
    !d.paused() &&
    d.scene.in_view(v.frame, d.vw, d.vh) else {
    v.suspend()
    return false
  }
  let state = v.api.report.peek()
  guard state.error is None && v.last != Some(d.frame_ns) else { return false }
  let recovering = v.lost(h)
  if recovering {
    v.close()
    v.release(h)
    v.generation += 1
    // A fresh device needs a fresh decoder. Never replace a user seek.
    if v.pending is None {
      v.pending = Some((-2147483648, v.position))
    }
  }
  let playing = !v.wish.paused && (!state.ended || v.pending is Some(_))
  guard playing || v.pending is Some(_) || v.owes else { return false }
  v.last = Some(d.frame_ns)
  guard d.takes_surfaces() else { return v.fail(h, MissingDecoder) }
  if v.player is None {
    v.device = h.pixels.device_gen()
    guard v.port.base.resolve(v.wish.src) is Some(src) else {
      return v.fail(h, LoadFailed)
    }
    v.player = (v.port.open)(h.video_context, src, v.generation)
    if recovering && v.player is None {
      // Win32 replaces the lost device on submit. Give it that one submit.
      v.active = true
      d.scene.mark_dirty(@engine.dirty_paint)
      return v.api.report.set_if_changed({
        ..state,
        width: 0,
        height: 0,
        buffering: true,
      })
    }
  }
  guard v.player is Some(p) else { return v.fail(h, MissingDecoder) }
  v.owes = true
  v.active = true
  v.control(playing && v.pending is None)
  if v.pending is Some((n, t)) && n != v.issued {
    v.waiting = None
    v.deadline = None
    v.issued = n
    (p.seek)(n, if state.duration > 0.0 { t.min(state.duration) } else { t })
  }
  // Other pictures can make the window draw while this player is asleep.
  if !playing && !v.ready(d) {
    return false
  }
  let tick = (p.sample)()
  guard tick.generation == v.generation else { return false }
  if tick.error is Some(e) {
    return v.fail(h, e)
  }
  let awaiting = v.pending is Some((n, _)) && tick.completed != n
  let fresh = tick.picture is New
  let limit = if tick.network_wait {
    60_000_000_000UL
  } else {
    10_000_000_000UL
  }
  v.deadline = None
  // Metadata buys one more interval. For an audio-only source the clock itself is progress.
  if awaiting ||
    (
      playing &&
      !fresh &&
      !tick.ended &&
      ((tick.width > 0 && state.width == 0) || tick.time <= state.time)
    ) {
    let stage = if tick.duration > 0.0 { 1 } else { 0 }
    if v.waiting is Some((since, old)) && old >= stage && d.frame_ns >= since {
      if d.frame_ns - since >= limit {
        return v.fail(
          h,
          if tick.network_wait {
            Network
          } else {
            MissingDecoder
          },
        )
      }
    } else {
      v.waiting = Some((d.frame_ns, stage))
    }
  } else {
    v.waiting = None
  }
  if awaiting {
    if !playing && v.waiting is Some((since, _)) {
      v.deadline = Some(since + limit)
    }
    return v.api.report.set_if_changed({ ..state, buffering: true, })
  }
  v.position = tick.time
  let size = (tick.width, tick.height)
  if tick.picture is NoPicture {
    v.release(h)
  }
  if fresh {
    guard size.0 > 0 && size.1 > 0 && h.fits(size) else {
      return v.fail(h, UnsupportedFormat)
    }
    if v.surface is Some(s) &&
      @engine.SurfacePort::size_px(h.pixels, s) != Some(size) {
      v.release(h)
    }
    if v.surface is None {
      v.surface = h.pixels.create(size.0, size.1)
    }
    guard v.surface is Some(s) else { return v.fail(h, MissingDecoder) }
    // A full ring keeps the pending seek and the last pause frame alive.
    guard (p.place)(s) else { return false }
    d.scene.mark_dirty(@engine.dirty_paint)
  }
  let sought = v.pending is Some(_)
  v.pending = None
  let at_end = tick.ended &&
    (!sought || (tick.duration > 0.0 && tick.time >= tick.duration))
  let update = at_end ||
    sought ||
    !playing ||
    state.width == 0 ||
    d.frame_ns >= v.progress
  if update {
    v.progress = d.frame_ns + 250_000_000UL
  }
  let ends = state.ends + (if at_end && !v.at_end { 1 } else { 0 })
  v.at_end = at_end
  if at_end && v.wish.repeat && playing {
    v.control(false)
    // Negative tickets keep loop seeks distinct from both user requests
    // and late completions of earlier turns through the same source.
    v.pending = Some((0 - ends, 0.0))
  } else if at_end || !playing {
    v.owes = false
    v.suspend()
  } else if sought {
    v.control(true)
  }
  v.api.report.set_if_changed({
    time: if update {
      tick.time
    } else {
      state.time
    },
    duration: tick.duration,
    width: if fresh {
      size.0
    } else if v.surface is None {
      0
    } else {
      state.width
    },
    height: if fresh {
      size.1
    } else if v.surface is None {
      0
    } else {
      state.height
    },
    buffering: tick.buffering && playing && !at_end,
    completed: if sought && tick.completed > 0 {
      tick.completed
    } else {
      state.completed
    },
    ends,
    ended: at_end && !v.wish.repeat,
    error: None,
  })
}

///|
pub fn SceneDriver::bind_video(
  self : SceneDriver,
  node : NodeHandle,
  frame : NodeHandle,
  port : VideoPort,
  read : () -> VideoWish,
) -> Video {
  let sc = node.scope()
  let api : Video = {
    report: sc.signal(empty_video()),
    request: sc.signal((0, 0.0)),
    retries: sc.signal(0),
  }
  let v : VideoView = {
    api,
    port,
    frame: frame.id(),
    picture: node.id(),
    wish: VideoWish::new(""),
    generation: 0,
    player: None,
    sent: None,
    pending: None,
    issued: 0,
    observed: 0,
    retried: 0,
    surface: None,
    active: false,
    owes: false,
    device: 0U,
    position: 0.0,
    last: None,
    progress: 0UL,
    waiting: None,
    deadline: None,
    at_end: false,
  }
  let board = self.picture_board()
  let work : PictureWork = {
    desk: None,
    suspend: () => v.suspend(),
    ready: d => v.ready(d),
    settle: d => v.step(d),
    pending: _ => false,
    work: _ => (),
    close: () => v.close(),
  }
  board.works.push(work)
  sc.effect(() => {
    let w = read()
    let req = api.request.get()
    let retry = api.retries.get()
    if v.generation == 0 || v.wish.src != w.src || v.retried != retry {
      v.retried = retry
      v.position = 0.0
      v.close()
      if board.host is Some(h) {
        v.release(h)
      }
      v.at_end = false
      v.generation += 1
      v.pending = None
      api.report.set_if_changed(empty_video()) |> ignore
    }
    if req.0 != v.observed {
      v.observed = req.0
      v.pending = Some(req)
    }
    v.wish = w
    v.last = None
    self.scene.mark_dirty(@engine.dirty_paint)
  })
  sc.on_cleanup(() => {
    v.close()
    if board.works.search_by(x => physical_equal(x, work)) is Some(i) {
      board.works.remove(i) |> ignore
    }
  })
  self.add_picture(
    sc,
    v.picture,
    wants=(d, h, _) => v.lost(h) && d.scene.in_view(v.frame, d.vw, d.vh),
    paint=(_, _, _, _) => v.surface,
    drop=h => v.release(h),
    left_ns=(d, _, _) => v.deadline.map(due => d.frame_ns_until(due)),
  )
  api
}
