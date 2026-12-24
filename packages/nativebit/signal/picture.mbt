///|
/// Pictures of an ordinary window: what its host lends it to show surfaces and
/// icons, and the nodes that draw one (`canvas.mbt`, `image.mbt`).
///
/// A host only attaches a `SurfaceHost`; that installs nothing. The first
/// canvas, image, `bind_surface` or `bind_icon` asks for the window's
/// `WorkbenchExt` (`SceneDriver::surface_ext`), which installs one when the app
/// has none. A window without a picture therefore has no hook, polls nothing
/// and submits base packets only.

///|
/// What a window lends its pictures, for as long as it is open.
struct SurfaceHost {
  video_context : Int64
  snapshot : Bool
  caps : UInt32
  pixels : &@engine.PixelPort
  icons : &@engine.IconPort?
  images : &@engine.ImagePort?
  reduced_motion : () -> Bool
  frame_cost_ms : () -> Double
}

///|
/// `caps` are the extended packet capabilities the window takes, `icons`
/// resolves icons and `images` decodes files; a window without one of them
/// draws the placeholder instead. `reduced_motion` answers the system setting.
/// `frame_cost_ms` is for a host that draws on the app's own thread: how long a
/// frame lately took. `bind_canvas` loops slow down by it.
pub fn SurfaceHost::new(
  pixels : &@engine.PixelPort,
  video_context~ : Int64 = 0L,
  snapshot~ : Bool = false,
  caps~ : UInt32 = @engine.host_cap_all,
  icons? : &@engine.IconPort,
  images? : &@engine.ImagePort,
  reduced_motion? : () -> Bool,
  frame_cost_ms? : () -> Double,
) -> SurfaceHost {
  {
    video_context,
    snapshot,
    caps,
    pixels,
    icons,
    images,
    reduced_motion: reduced_motion.unwrap_or(() => false),
    frame_cost_ms: frame_cost_ms.unwrap_or(() => 0.0),
  }
}

///|
/// Creates and writes the surfaces an app shows with `bind_surface`.
pub fn SurfaceHost::pixels(self : SurfaceHost) -> &@engine.PixelPort {
  self.pixels
}

///|
pub fn SurfaceHost::images(self : SurfaceHost) -> &@engine.ImagePort? {
  self.images
}

///|
/// A node that draws a picture. Its closures take what `Scene::picture_px`
/// answers for the node: `None` while the window shows nothing of it.
///
/// The driver owns the board, so nothing on the board may hold the driver:
/// every closure is handed it instead, here and below. Native memory is
/// reference counted, and a closed window would never be freed.
priv struct Picture {
  id : @engine.StableId
  /// Whether the picture owes the window a frame at this size.
  wants : (SceneDriver, SurfaceHost, (Int32, Int32)?) -> Bool
  /// Brings the node's surface up to date just before the frame is encoded.
  paint : (SceneDriver, SurfaceHost, (Int32, Int32)?, Float) -> Unit
  /// The window or the node is going, or the window takes no surfaces: gives
  /// back what the node holds.
  drop : (SurfaceHost) -> Unit
  /// When the picture moves on by itself, on the frame clock.
  due_ns : (SceneDriver) -> UInt64?
}

///|
/// Work that finishes outside the frame: decodes and loads (`ImageCache`).
priv struct PictureWork {
  desk : ImageDesk?
  suspend : () -> Unit
  /// Whether `settle` would do something now.
  ready : (SceneDriver) -> Bool
  /// Takes up what finished; `true` when that wrote a signal.
  settle : (SceneDriver) -> Bool
  /// Whether anything the window shows is still on its way.
  pending : (SceneDriver) -> Bool
  /// The window takes its host away.
  close : () -> Unit
}

///|
/// A node whose size someone reads (`watch_node_size`).
priv struct SizeWatch {
  id : @engine.StableId
  size : Signal[(Float, Float)]
}

///|
/// The pictures of one driver, made on first use. `WorkbenchExt` reaches them
/// only through these closures, so one that shows none links none of this.
priv struct PictureBoard {
  mut host : SurfaceHost?
  pictures : Array[Picture]
  works : Array[PictureWork]
  sizes : Array[SizeWatch]
  /// The images of an app that shares no `ImageCache` between its windows.
  mut cache : ImageCache?
  /// A `WorkbenchExt` was just installed.
  installed : (SceneDriver) -> Unit
  settle : (SceneDriver) -> Bool
  /// The part of `settle` that a layout alone can ask for again.
  settle_sizes : (SceneDriver) -> Bool
  needs_frame : (SceneDriver, WorkbenchExt) -> Bool
  paint : (SceneDriver, Float) -> Unit
}

///|
fn SceneDriver::picture_board(self : SceneDriver) -> PictureBoard {
  if self.pictures is Some(board) {
    return board
  }
  let board : PictureBoard = {
    host: None,
    pictures: [],
    works: [],
    sizes: [],
    cache: None,
    installed: d => d.adopt_pictures(),
    settle: d => d.settle_pictures(),
    settle_sizes: d => d.settle_sizes(),
    needs_frame: (d, ext) => d.pictures_want(ext),
    paint: (d, scale) => d.paint_pictures(scale),
  }
  self.pictures = Some(board)
  board
}

///|
/// Installs the extension for what was mounted or bound before the window had a
/// host, and gives an app's own one the host's capabilities.
fn SceneDriver::adopt_pictures(self : SceneDriver) -> Unit {
  guard self.pictures is Some(b) else { return }
  if !(b.pictures.is_empty() && b.works.is_empty() && b.sizes.is_empty()) ||
    (self.workbench is Some(_) && self.ext is None) {
    self.surface_ext() |> ignore
  }
}

///|
/// The size of `node` in points, as a tracked read: `(0, 0)` until the window
/// has laid it out. A change is taken up in the frame that made it, so a node
/// inside may size itself after it, for a few steps of nesting per frame; the
/// window stays awake until every size has been read. A node must not change
/// its own size with it for ever.
///
/// Kept up to date in a window with a `SurfaceHost`; it is what fits a picture
/// to its box.
pub fn SceneDriver::watch_node_size(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> (Float, Float) {
  let scope = node.scope()
  let size : Signal[(Float, Float)] = scope.signal((0.0, 0.0))
  let read = () => size.get()
  guard !scope.is_disposed() && node.is_alive() else { return read }
  let watch : SizeWatch = { id: node.id(), size, }
  let board = self.picture_board()
  board.sizes.push(watch)
  scope.on_cleanup(() => {
    if board.sizes.search_by(w => physical_equal(w, watch)) is Some(i) {
      board.sizes.remove(i) |> ignore
    }
  })
  self.surface_ext() |> ignore
  read
}

///|
fn SizeWatch::laid_out(
  self : SizeWatch,
  scene : @engine.Scene,
) -> (Float, Float) {
  match scene.abs_rect(self.id) {
    Some(r) => (r.w, r.h)
    None => self.size.peek()
  }
}

///|
fn SceneDriver::settle_sizes(self : SceneDriver) -> Bool {
  guard self.pictures is Some(board) else { return false }
  let mut wrote = false
  for w in board.sizes {
    if w.size.set_if_changed(w.laid_out(self.scene)) {
      wrote = true
    }
  }
  wrote
}

///|
fn SceneDriver::settle_pictures(self : SceneDriver) -> Bool {
  guard self.pictures is Some(board) else { return false }
  let mut wrote = self.settle_sizes()
  // A copy: a desk without views leaves, and a loader is app code.
  for w in board.works.copy() {
    if (w.settle)(self) {
      wrote = true
    }
  }
  wrote
}

///|
fn SceneDriver::picture_size(
  self : SceneDriver,
  id : @engine.StableId,
  scale : Float,
) -> (Int32, Int32)? {
  self.scene.picture_px(id, scale, self.vw, self.vh)
}

///|
/// Whether the window draws surfaces. Until the extension has taken the host's
/// capabilities, those count.
fn SceneDriver::takes_surfaces(self : SceneDriver) -> Bool {
  let caps = match (self.workbench, self.surface_host()) {
    (Some(ext), _) if ext.host_caps != 0U => ext.effective_caps
    (_, Some(host)) => host.caps
    _ => 0U
  }
  (caps & @engine.host_cap_offscreen_surface) != 0U
}

///|
/// Also owes a repaint for a shown surface that another window or the app
/// wrote to. A window without a `SurfaceHost` polls through `poll_surfaces`
/// itself.
fn SceneDriver::pictures_want(self : SceneDriver, ext : WorkbenchExt) -> Bool {
  guard self.pictures is Some(board) && board.host is Some(host) else {
    return false
  }
  board.works.iter().any(w => (w.ready)(self)) ||
  board.sizes.iter().any(w => w.size.peek() != w.laid_out(self.scene)) ||
  (
    self.takes_surfaces() &&
    (
      board.pictures
      .iter()
      .any(p => (p.wants)(self, host, self.picture_size(p.id, self.last_scale))) ||
      (self.scene.ext_node_count() > 0 && ext.poll_surfaces(host.pixels))
    )
  )
}

///|
fn SceneDriver::paint_pictures(self : SceneDriver, scale : Float) -> Unit {
  guard self.pictures is Some(board) && board.host is Some(host) else { return }
  let shown = self.takes_surfaces()
  // A copy: app code runs in here and may unmount.
  for p in board.pictures.copy() {
    if shown {
      (p.paint)(self, host, self.picture_size(p.id, scale), scale)
    } else {
      self.show_surface(p.id, host, None)
      (p.drop)(host)
    }
  }
}

///|
/// Attaches what the window lends its pictures, or takes it away with `None`:
/// their surfaces are given back first. A host calls it before the first frame
/// and again as it closes (`SignalHost::shutdown`); pictures mounted before it
/// start drawing with the next frame.
pub fn SceneDriver::set_surface_host(
  self : SceneDriver,
  host : SurfaceHost?,
) -> Unit {
  guard host is Some(_) || self.pictures is Some(_) else { return }
  let board = self.picture_board()
  if board.host is Some(old) {
    for p in board.pictures {
      (p.drop)(old)
    }
    for w in board.works {
      (w.close)()
    }
  }
  board.host = host
  if host is Some(_) {
    self.adopt_pictures()
  } else if self.ext is None {
    // Never installed, so no teardown lets go of it.
    self.workbench = None
  }
}

///|
/// Device pixels per point of the window, now.
pub fn SurfaceHost::device_scale(self : SurfaceHost) -> Float {
  self.pixels.device_scale()
}

///|
pub fn SceneDriver::surface_host(self : SceneDriver) -> SurfaceHost? {
  match self.pictures {
    Some(board) => board.host
    None => None
  }
}

///|
/// The window's extension, for `bind_surface` and `bind_icon` in an app that
/// installs none itself: the one installed, else a new one, installed once the
/// window has a `SurfaceHost`. Either way it takes the host's capabilities and
/// icon port where it has none of its own.
pub fn SceneDriver::surface_ext(self : SceneDriver) -> WorkbenchExt {
  let board = self.picture_board()
  let ext = match self.workbench {
    Some(ext) => ext
    None => {
      let ext = WorkbenchExt::new(self)
      self.workbench = Some(ext)
      ext
    }
  }
  guard board.host is Some(host) else { return ext }
  if ext.host_caps == 0U {
    ext.set_host_caps(host.caps)
  }
  if ext.icon_port is None && host.icons is Some(_) {
    ext.set_icon_port(host.icons)
  }
  // A frame in flight belongs to the hook that staged it, so a first picture
  // mounted meanwhile waits. Another package's own hook is never replaced.
  if self.ext is None {
    self.graph.run_or_defer(() => {
      if self.ext is None && board.host is Some(_) {
        ext.install() |> ignore
      }
    })
  }
  ext
}

///|
/// Whether a picture the window shows is still to be loaded or decoded: a
/// snapshot waits for it.
pub fn SceneDriver::pictures_pending(self : SceneDriver) -> Bool {
  self.pictures is Some(board) && board.works.iter().any(w => (w.pending)(self))
}

///|
/// Adds a picture owned by `scope`. It leaves the board with that scope; a
/// packet in flight may still name its surface, so giving that back waits for
/// the gate.
fn SceneDriver::add_picture(
  self : SceneDriver,
  scope : Scope,
  picture : Picture,
) -> Unit {
  let board = self.picture_board()
  board.pictures.push(picture)
  scope.on_cleanup(() => {
    if board.pictures.search_by(p => physical_equal(p, picture)) is Some(i) {
      board.pictures.remove(i) |> ignore
      if board.pictures.is_empty() {
        board.pictures.shrink_to_fit()
      }
    }
    self.graph.run_or_defer(() => {
      if board.host is Some(host) {
        (picture.drop)(host)
      }
    })
  })
  self.surface_ext() |> ignore
}

///|
/// Shows `surface` on `id`, or nothing with `None`. What this window just wrote
/// to it is taken as seen, so the write asks for no frame beyond this one.
fn SceneDriver::show_surface(
  self : SceneDriver,
  id : @engine.StableId,
  host : SurfaceHost,
  surface : @engine.SurfaceRef?,
  fit~ : @engine.SurfaceFit = Stretch,
) -> Unit {
  let spec : @engine.SurfaceSpec? = surface.map(surface => {
    surface,
    fit,
    // `PixelPort` surfaces hold straight alpha: the premultiplied mode blends
    // in linear light, which would darken the soft edges of an sRGB picture.
    straight_alpha: true,
  })
  if self.scene.node_surface(id) != spec {
    self.scene.set_node_surface(id, spec) |> ignore
  }
  if surface is Some(s) && self.workbench is Some(ext) {
    ext.surface_revs[s.pack()] = @engine.SurfacePort::revision(host.pixels, s)
  }
}

///|
/// Bounds a host's wait by the next animation frame of a picture, from the
/// frame time last set. `current` is negative for no bound.
pub fn SceneDriver::picture_wait_ms(
  self : SceneDriver,
  current : Int32,
) -> Int32 {
  guard self.pictures is Some(board) && !self.paused() else { return current }
  let mut wait = current
  for p in board.pictures {
    if (p.due_ns)(self) is Some(due) {
      let left = if due > self.frame_ns {
        ((due - self.frame_ns + 999_999UL) / 1_000_000UL)
        .min(2_147_483_647UL)
        .to_int()
      } else {
        0
      }
      if wait < 0 || left < wait {
        wait = left
      }
    }
  }
  wait
}
