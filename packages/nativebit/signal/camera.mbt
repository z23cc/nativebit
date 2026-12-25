///|
#derive(Eq, Debug)
pub(all) struct CameraDevice {
  id : String
  label : String
}

///|
#derive(Eq, Debug)
pub(all) enum CameraState {
  Idle
  Requesting
  Starting
  Live(Int32, Int32, Int32)
  Stopped
  Hidden
  Denied
  NotFound
  Busy
  Unsupported
  DeviceLost
  Timeout
  Failed
  MissingUsage
}

///|
pub(all) struct CameraPort {
  watch : (Int64, UInt32) -> CameraSession?
}

///|
pub(all) struct CameraSession {
  open : (String, Int32, Int32, Int32, Bool) -> Unit
  stop : () -> Unit
  changed : () -> Bool
  read : (Int32) -> Int32
  text : (Int32) -> String
  source : (Int32, Int32) -> FrameSource
  close : () -> Unit
}

///|
struct Camera {
  status : Signal[CameraState]
  list : Signal[Array[CameraDevice]]
  picture : Signal[FrameSource?]
  mut session : CameraSession?
  mut live : Bool
  connect : () -> CameraSession?
}

///|
pub fn Camera::state(c : Camera) -> CameraState {
  c.status.get()
}

///|
pub fn Camera::devices(c : Camera) -> Array[CameraDevice] {
  c.list.get().copy()
}

///|
pub fn Camera::frames(c : Camera) -> FrameSource? {
  c.picture.get()
}

///|
/// Only this explicit call may request permission.
pub fn Camera::open(
  c : Camera,
  id~ : String = "",
  width~ : Int32 = 1280,
  height~ : Int32 = 720,
  fps~ : Int32 = 30,
  stop_when_hidden~ : Bool = true,
) -> Unit {
  c.request(id, width, height, fps, stop_when_hidden)
}

///|
fn Camera::request(
  c : Camera,
  id : String,
  width : Int32,
  height : Int32,
  fps : Int32,
  flag : Bool,
) -> Unit {
  guard c.live else { return }
  if c.session is None {
    c.session = (c.connect)()
  }
  guard c.session is Some(s) else {
    c.status.set(Unsupported)
    return
  }
  guard width > 0 &&
    height > 0 &&
    width <= 16384 &&
    height <= 16384 &&
    fps > 0 &&
    fps <= 1000 &&
    !id.contains("\u{0}") else {
    if c.picture.peek() is None {
      c.status.set(Failed)
    }
    return
  }
  c.picture.set(None)
  c.status.set(Requesting)
  (s.open)(id, width, height, fps, flag)
}

///|
pub fn Camera::stop(c : Camera) -> Unit {
  guard c.live && c.session is Some(s) else { return }
  (s.stop)()
  c.picture.set(None)
  c.status.set(Stopped)
}

///|
fn Camera::poll(c : Camera, s : CameraSession) -> Bool {
  let r = s.read
  let status : CameraState = match r(0) {
    0 => Idle
    1 => Requesting
    2 => Starting
    3 => Live(r(1), r(2), r(3))
    4 => Stopped
    5 => Hidden
    6 => Denied
    7 => NotFound
    8 => Busy
    9 => Unsupported
    10 => DeviceLost
    11 => Timeout
    13 => MissingUsage
    _ => Failed
  }
  let devices = Array::makei(r(4), i => CameraDevice::{
    id: (s.text)(2 * i),
    label: (s.text)(2 * i + 1),
  })
  let changed = c.list.set_if_changed(devices)
  guard c.status.set_if_changed(status) else { return changed }
  match status {
    Live(w, h, _) => c.picture.set(Some((s.source)(w, h)))
    _ => c.picture.set(None)
  }
  true
}

///|
/// Enumerates without prompting, until the scope or its window closes.
pub fn SceneDriver::watch_camera(
  d : SceneDriver,
  sc : Scope,
  port : CameraPort,
) -> Camera {
  let b = d.picture_board()
  let c : Camera = {
    status: sc.signal(Idle),
    list: sc.signal([]),
    picture: sc.signal(None),
    session: None,
    live: true,
    connect: () => {
      if b.host is Some(h) && !h.snapshot {
        (port.watch)(h.video_context, d.window_id())
      } else {
        None
      }
    },
  }
  let close = () => {
    c.live = false
    if c.session is Some(s) {
      c.session = None
      (s.close)()
    }
  }
  let work : PictureWork = {
    desk: None,
    suspend: () => (),
    pending: _ => false,
    work: _ => (),
    close,
    ready: _ => {
      c.live &&
      (match c.session {
        Some(s) => (s.changed)()
        None => b.host is Some(_)
      })
    },
    settle: _ => {
      guard c.live && b.host is Some(_) else { return false }
      if c.session is None {
        guard (c.connect)() is Some(s) else {
          c.live = false
          return c.status.set_if_changed(Unsupported)
        }
        c.session = Some(s)
      }
      c.session is Some(s) && (s.changed)() && c.poll(s)
    },
  }
  b.works.push(work)
  d.surface_ext() |> ignore
  sc.on_cleanup(() => {
    close()
    if b.works.search_by(x => physical_equal(x, work)) is Some(i) {
      b.works.remove(i) |> ignore
    }
  })
  c
}
