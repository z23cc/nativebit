///|
pub(all) struct FrameSource {
  width : Int32
  height : Int32
  open : (Int64) -> FrameWriter?
}

///|
pub(all) struct FrameWriter {
  ready : () -> Bool
  place : (@engine.SurfaceRef) -> Bool
  close : () -> Unit
}

///|
#derive(Eq, Debug)
pub(all) enum FrameState {
  Empty
  Showing
  InvalidSize
  Unsupported
  DeviceLost
}

///|
fn SurfaceHost::frame_slot(
  h : SurfaceHost,
  size : (Int32, Int32),
  last : @engine.SurfaceRef?,
) -> @engine.SurfaceRef? {
  if last is Some(s) {
    if @engine.SurfacePort::size_px(h.pixels, s) == Some(size) {
      return last
    }
    @engine.SurfacePort::release(h.pixels, s)
  }
  h.pixels.create(size.0, size.1)
}

///|
fn SceneDriver::publish_frame(
  d : SceneDriver,
  s : @engine.SurfaceRef,
  place : (@engine.SurfaceRef) -> Bool,
) -> Bool {
  guard place(s) else { return false }
  d.scene.mark_dirty(@engine.dirty_paint)
  true
}

///|
/// Only a change of source or state notifies readers. A new frame only paints.
pub fn SceneDriver::bind_frames(
  self : SceneDriver,
  node : NodeHandle,
  read : () -> FrameSource?,
) -> () -> FrameState {
  let sc = node.scope()
  let state = sc.signal(FrameState::Empty)
  let board = self.picture_board()
  let source : Ref[FrameSource?] = Ref(None)
  let writer : Ref[FrameWriter?] = Ref(None)
  let slot : Ref[@engine.SurfaceRef?] = Ref(None)
  let device = Ref(0U)
  let release = (h : SurfaceHost) => {
    if slot.val is Some(s) {
      slot.val = None
      @engine.SurfacePort::release(h.pixels, s)
    }
    if writer.val is Some(w) {
      writer.val = None
      (w.close)()
    }
  }
  let lost = (h : SurfaceHost) => {
    writer.val is Some(_) &&
    (
      device.val != h.pixels.device_gen() ||
      (slot.val is Some(s) && !@engine.SurfacePort::is_alive(h.pixels, s))
    )
  }
  let ready = (d : SceneDriver) => {
    board.host is Some(h) &&
    !h.snapshot &&
    !d.paused() &&
    source.val is Some(_) &&
    (match writer.val {
      None => state.peek() == Empty
      Some(w) => lost(h) || (w.ready)()
    })
  }
  sc.effect(() => {
    let next = read()
    if board.host is Some(h) {
      release(h)
    }
    source.val = next
    state.set_if_changed(Empty) |> ignore
    self.scene.mark_dirty(@engine.dirty_paint)
  })
  let work : PictureWork = {
    desk: None,
    suspend: () => (),
    pending: _ => false,
    work: _ => (),
    close: () => (),
    ready,
    settle: d => {
      guard ready(d) && board.host is Some(h) && source.val is Some(src) else {
        return false
      }
      if lost(h) {
        release(h)
        d.scene.mark_dirty(@engine.dirty_paint)
        return state.set_if_changed(DeviceLost)
      }
      let size = (src.width, src.height)
      if writer.val is None {
        guard size.0 > 0 && size.1 > 0 && h.fits(size) else {
          return state.set_if_changed(InvalidSize)
        }
        guard d.takes_surfaces() && (src.open)(h.video_context) is Some(w) else {
          return state.set_if_changed(Unsupported)
        }
        device.val = h.pixels.device_gen()
        writer.val = Some(w)
      }
      guard writer.val is Some(w) && (w.ready)() else { return false }
      slot.val = h.frame_slot(size, slot.val)
      guard slot.val is Some(s) else {
        release(h)
        return state.set_if_changed(DeviceLost)
      }
      d.publish_frame(s, w.place) && state.set_if_changed(Showing)
    },
  }
  board.works.push(work)
  sc.on_cleanup(() => {
    if board.works.search_by(x => physical_equal(x, work)) is Some(i) {
      board.works.remove(i) |> ignore
    }
  })
  self.add_picture(
    sc,
    node.id(),
    wants=(_, _, _) => false,
    paint=(_, _, _, _) => if state.peek() == Showing { slot.val } else { None },
    drop=release,
    left_ns=(_, _, _) => None,
  )
  () => state.get()
}
