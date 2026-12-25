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
  wide : WidePort?
  video_context : Int64
  snapshot : Bool
  mut caps : UInt32
  caps_now : () -> UInt32
  pixels : &@engine.PixelPort
  icons : &@engine.IconPort?
  images : &@engine.ImagePort?
  fonts : FontHost?
  outlines : Outlines?
  effects : &@engine.EffectPort?
  reduced_motion : () -> Bool
  reduced_transparency : () -> Bool
  frame_cost_ms : () -> Double
}

///|
/// `caps` are the extended packet capabilities the window takes, `icons`
/// resolves icons and `images` decodes files; a window without one of them
/// draws the placeholder instead. `outlines` is for text in SVG pictures, and
/// `effects` draws what `bind_effect` binds.
/// `reduced_motion` and `reduced_transparency` answer the system settings, asked
/// while a frame that depends on one is encoded.
/// `caps_now` is for a host whose graphics device can be replaced by one of
/// another kind: it is asked while a box wants a blur, which not every device
/// offers. `0` is a device that is gone.
/// `frame_cost_ms` is for a host that draws on the app's own thread: how long a
/// frame lately took. `bind_canvas` loops and effects slow down by it.
pub fn SurfaceHost::new(
  pixels : &@engine.PixelPort,
  wide? : WidePort,
  video_context~ : Int64 = 0L,
  snapshot~ : Bool = false,
  caps~ : UInt32 = @engine.host_cap_all,
  caps_now? : () -> UInt32,
  icons? : &@engine.IconPort,
  images? : &@engine.ImagePort,
  fonts? : FontHost,
  outlines? : Outlines,
  effects? : &@engine.EffectPort,
  reduced_motion? : () -> Bool,
  reduced_transparency? : () -> Bool,
  frame_cost_ms? : () -> Double,
) -> SurfaceHost {
  {
    wide,
    video_context,
    snapshot,
    caps,
    caps_now: caps_now.unwrap_or(() => caps),
    pixels,
    icons,
    images,
    fonts,
    outlines,
    effects,
    reduced_motion: reduced_motion.unwrap_or(() => false),
    reduced_transparency: reduced_transparency.unwrap_or(() => false),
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
/// The outlines of one line of text: from the text, the families, the spans and whether it reads
/// from the right to the numbers that `platform/common/nb_outline.h` describes.
pub type Outlines = (String, String, FixedArray[Double], Bool) -> FixedArray[
  Double,
]

///|
pub fn SurfaceHost::outlines(self : SurfaceHost) -> Outlines? {
  self.outlines
}

///|
/// A node that draws a picture. Its closures take the size `Scene::picture_px`
/// answers for the node, `None` while the window draws nothing of it. That is
/// the encoder's answer, never a test of their own: `paint` gets the one for the
/// frame being made, the others the one for the last accepted frame.
///
/// The driver owns the board, so nothing on the board may hold the driver:
/// every closure is handed it instead, here and below. Native memory is
/// reference counted, and a closed window would never be freed.
priv struct Picture {
  id : @engine.StableId
  fit : @engine.SurfaceFit
  straight : () -> Bool
  drawn : @engine.DrawnWatch
  /// Whether the picture owes the window a frame.
  wants : (SceneDriver, SurfaceHost, (Int32, Int32)?) -> Bool
  /// Brings the picture up to date and answers the surface the node shows.
  paint : (SceneDriver, SurfaceHost, (Int32, Int32)?, Float) -> @engine.SurfaceRef?
  /// The window or the node is going, or the window cannot show the picture:
  /// gives back what the node holds.
  drop : (SurfaceHost) -> Unit
  /// How long until the picture moves on by itself. A deadline that `paint`
  /// would not take up is a wait of zero for ever.
  left_ns : (SceneDriver, SurfaceHost, (Int32, Int32)?) -> UInt64?
  /// What the node was last given to show. Its revision is in
  /// `WorkbenchExt::surface_revs` for as long.
  mut surface : @engine.SurfaceRef?
  mut live : Bool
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
  /// Draws on for so many milliseconds.
  work : (Int32) -> Unit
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
  /// What the app puts around the image port of a host.
  mut wrap : ((SurfaceHost) -> &@engine.ImagePort)?
  pictures : Array[Picture]
  works : Array[PictureWork]
  sizes : Array[SizeWatch]
  /// The videos open for `video_stills`, and what waits for one to close.
  mut stills : Int32
  still_queue : Array[() -> Unit]
  /// The images of an app that shares no `ImageCache` between its windows.
  mut cache : ImageCache?
  mut effects : EffectTable?
  /// A `WorkbenchExt` was just installed.
  installed : (SceneDriver) -> Unit
  settle : (SceneDriver) -> Bool
  /// The part of `settle` that a layout alone can ask for again.
  settle_sizes : (SceneDriver) -> Bool
  needs_frame : (SceneDriver, WorkbenchExt) -> Bool
  /// Called once per frame, after it was encoded; `true` when it has to be
  /// encoded again to show what was painted.
  paint : (SceneDriver, Float) -> Bool
}

///|
fn SceneDriver::picture_board(self : SceneDriver) -> PictureBoard {
  if self.pictures is Some(board) {
    return board
  }
  let board : PictureBoard = {
    host: None,
    wrap: None,
    pictures: [],
    works: [],
    sizes: [],
    stills: 0,
    still_queue: [],
    cache: None,
    effects: None,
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
  if !b.pictures.is_empty() {
    self.owe_paint()
  }
}

///|
/// Asks for one frame, in which the encoder finds the pictures it draws. The
/// frame in flight would take the request with it.
fn SceneDriver::owe_paint(self : SceneDriver) -> Unit {
  self.graph.run_or_defer(() => self.scene.mark_dirty(@engine.dirty_paint))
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
  guard !scope.is_disposed() && self.owns_node(node) else { return read }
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
/// The size of `p` as the window last showed it, `None` when it drew nothing of
/// it.
fn SceneDriver::shown_size(self : SceneDriver, p : Picture) -> (Int32, Int32)? {
  if p.drawn.shown() {
    self.scene.picture_px(p.id, self.last_scale)
  } else {
    None
  }
}

///|
/// Whether the window draws surfaces with `fit`. Until the extension has taken
/// the host's capabilities, those count.
fn SceneDriver::takes_surfaces(
  self : SceneDriver,
  fit~ : @engine.SurfaceFit = Stretch,
) -> Bool {
  let caps = match (self.workbench, self.surface_host()) {
    (Some(ext), _) if ext.host_caps != 0U => ext.effective_caps
    (_, Some(host)) => host.caps
    _ => 0U
  }
  (caps & fit.caps()) == fit.caps()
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
      board.pictures.iter().any(p => (p.wants)(self, host, self.shown_size(p))) ||
      (self.scene.ext_node_count() > 0 && ext.poll_surfaces(host.pixels))
    )
  )
}

///|
/// Paints what the frame just encoded draws. Pixels go to a surface the frame
/// names already, so only a picture that changes surfaces, as on its first
/// appearance, has the frame encoded again.
fn SceneDriver::paint_pictures(self : SceneDriver, scale : Float) -> Bool {
  guard self.pictures is Some(board) && board.host is Some(host) else {
    return false
  }
  let scene = self.scene
  // A copy: app code runs in here and may unmount.
  let pictures = board.pictures.copy()
  // What is not drawn may give its surface back. No frame shows the difference.
  for p in pictures {
    if p.live && !scene.draws(p.drawn) && self.takes_surfaces(fit=p.fit) {
      self.show_surface(p, host, (p.paint)(self, host, None, scale))
    }
  }
  let owed = scene.dirty_flags()
  scene.clear_dirty(owed)
  for p in pictures {
    if !p.live {
      continue
    }
    if !self.takes_surfaces(fit=p.fit) {
      (p.drop)(host)
      self.show_surface(p, host, None)
    } else if scene.draws(p.drawn) {
      let size = scene.picture_px(p.id, scale)
      self.show_surface(p, host, (p.paint)(self, host, size, scale))
    }
  }
  let changed = scene.dirty_flags() != 0U
  scene.mark_dirty(owed)
  changed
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
  if self.graph.is_write_gate_closed() {
    self.graph.run_or_defer(() => self.set_surface_host(host))
    return
  }
  self.end_exits()
  let board = self.picture_board()
  if board.host is Some(old) {
    if old.fonts is Some(f) {
      f.drivers.retain(d => !physical_equal(d, self))
    }
    for p in board.pictures {
      (p.drop)(old)
      self.forget_surface(p)
    }
    for w in board.works.copy() {
      (w.close)()
    }
  }
  board.host = match (host, board.wrap) {
    (Some(h), Some(wrap)) => Some({ ..h, images: Some(wrap(h)), })
    _ => host
  }
  if host is Some(h) {
    if h.fonts is Some(f) {
      f.drivers.push(self)
    }
    self.adopt_pictures()
  } else if self.ext is None {
    // Never installed, so no teardown lets go of it.
    self.workbench = None
  }
}

///|
/// Puts something around the image port of the window, now and when it gets its host. `false` when
/// there is something already. `@graphics.install_svg` uses this.
pub fn SceneDriver::wrap_images(
  self : SceneDriver,
  wrap : (SurfaceHost) -> &@engine.ImagePort,
) -> Bool {
  let board = self.picture_board()
  guard board.wrap is None else { return false }
  let host = board.host
  // The old port keeps what it started.
  if host is Some(_) {
    self.set_surface_host(None)
  }
  board.wrap = Some(wrap)
  if host is Some(_) {
    self.set_surface_host(host)
  }
  true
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
/// Adds the picture of node `id`, owned by `scope`. It leaves the board with
/// that scope; a packet in flight may still name its surface, so giving that
/// back waits for the gate.
fn SceneDriver::add_picture(
  self : SceneDriver,
  scope : Scope,
  id : @engine.StableId,
  fit~ : @engine.SurfaceFit = Stretch,
  straight~ : () -> Bool = () => true,
  wants~ : (SceneDriver, SurfaceHost, (Int32, Int32)?) -> Bool,
  paint~ : (SceneDriver, SurfaceHost, (Int32, Int32)?, Float) -> @engine.SurfaceRef?,
  drop~ : (SurfaceHost) -> Unit,
  left_ns~ : (SceneDriver, SurfaceHost, (Int32, Int32)?) -> UInt64?,
) -> Unit {
  let board = self.picture_board()
  let picture : Picture = {
    id,
    fit,
    straight,
    drawn: self.scene.watch_drawn(id, fit.caps()),
    wants,
    paint,
    drop,
    left_ns,
    surface: None,
    live: true,
  }
  board.pictures.push(picture)
  scope.on_cleanup(() => {
    picture.live = false
    self.scene.unwatch_drawn(picture.drawn)
    if board.pictures.search_by(p => physical_equal(p, picture)) is Some(i) {
      board.pictures.remove(i) |> ignore
      if board.pictures.is_empty() {
        board.pictures.shrink_to_fit()
      }
    }
    let owner = board.host
    self.graph.run_or_defer(() => {
      let release = () => {
        if owner is Some(host) {
          (picture.drop)(host)
        }
        self.forget_surface(picture)
      }
      if self.workbench is Some({ motion: Some({ glides: Some(g), .. }), .. }) &&
        g.hold(id, release) {
        return
      }
      release()
    })
  })
  self.surface_ext() |> ignore
  self.owe_paint()
}

///|
/// Ends what `p` knows of the surface it showed. Another node of the window may
/// show the same image.
fn SceneDriver::forget_surface(self : SceneDriver, p : Picture) -> Unit {
  guard p.surface is Some(s) else { return }
  p.surface = None
  if self.workbench is Some(ext) &&
    self.pictures is Some(board) &&
    !board.pictures.iter().any(o => o.surface == Some(s)) {
    ext.surface_revs.remove(s.pack())
  }
}

///|
/// Shows `surface` on the node of `p`, or nothing with `None`. What this window
/// just wrote to it is taken as seen, so the write asks for no frame beyond this
/// one.
fn SceneDriver::show_surface(
  self : SceneDriver,
  p : Picture,
  host : SurfaceHost,
  surface : @engine.SurfaceRef?,
) -> Unit {
  guard p.live else { return }
  if p.surface != surface {
    self.forget_surface(p)
    p.surface = surface
  }
  let spec : @engine.SurfaceSpec? = surface.map(surface => {
    surface,
    fit: p.fit,
    // `PixelPort` surfaces hold straight alpha: the premultiplied mode blends
    // in linear light, which would darken the soft edges of an sRGB picture.
    straight_alpha: (p.straight)(),
  })
  if self.scene.node_surface(p.id) != spec {
    self.scene.set_node_surface(p.id, spec) |> ignore
  }
  if surface is Some(s) && self.workbench is Some(ext) {
    ext.surface_revs[s.pack()] = @engine.SurfacePort::revision(host.pixels, s)
  }
}

///|
fn SceneDriver::frame_ns_until(self : SceneDriver, due : UInt64) -> UInt64 {
  if due > self.frame_ns {
    due - self.frame_ns
  } else {
    0UL
  }
}

///|
/// Bounds a host's wait by the next animation frame of a picture, from the
/// frame time last set. `current` is negative for no bound. A frame in flight
/// comes first: until it is settled nothing can be drawn, so nothing is due.
pub fn SceneDriver::picture_wait_ms(
  self : SceneDriver,
  current : Int32,
) -> Int32 {
  guard self.pictures is Some(board) &&
    board.host is Some(host) &&
    !self.paused() &&
    !(self.phase is InFlight) else {
    return current
  }
  let mut wait = current
  for p in board.pictures {
    if (p.left_ns)(self, host, self.shown_size(p)) is Some(ns) {
      let left = (ns / 1_000_000UL +
        (if ns % 1_000_000UL == 0UL { 0UL } else { 1UL }))
        .min(2_147_483_647UL)
        .to_int()
      if wait < 0 || left < wait {
        wait = left
      }
    }
  }
  wait
}

///|
/// Float uploads create an immutable, premultiplied linear-sRGB RGBA16F surface.
/// The display probe returns active mode, gamut, current and maximum headroom,
/// SDR white in nits and HDR capability. Negative readings mean unknown.
pub(all) struct WidePort {
  probe : (Int32) -> FixedArray[Float]
  upload : (Int32, Int32, FixedArray[UInt16]) -> UInt64
}

///|
pub fn SurfaceHost::wide(self : SurfaceHost) -> WidePort? {
  self.wide
}

///|
/// A visible, immutable upload. Recreate it when the source or device changes.
pub fn SceneDriver::bind_upload(
  self : SceneDriver,
  node : NodeHandle,
  source : () -> (SurfaceHost) -> @engine.SurfaceSpec?,
) -> Unit {
  let mut upload = (_ : SurfaceHost) => (None : @engine.SurfaceSpec?)
  let mut current : @engine.SurfaceSpec? = None
  let mut dirty = true
  fn drop(h : SurfaceHost) {
    if current is Some(s) {
      @engine.SurfacePort::release(h.pixels, s.surface)
    }
    current = None
    dirty = true
  }
  fn stale(h : SurfaceHost) {
    dirty ||
    (current is Some(s) && !@engine.SurfacePort::is_alive(h.pixels, s.surface))
  }
  self.add_picture(
    node.scope(),
    node.id(),
    straight=() => current is Some({ straight_alpha: true, .. }),
    wants=(_, h, size) => size is Some(_) && stale(h),
    paint=(_, h, size, _) => {
      if size is Some(_) && stale(h) {
        drop(h)
        current = upload(h)
        dirty = false
      }
      current.map(s => s.surface)
    },
    drop~,
    left_ns=(_, _, _) => None,
  )
  node
  .scope()
  .effect(() => {
    upload = source()
    dirty = true
    self.owe_paint()
  })
}

///|
/// Slices run in the picture budget. Publish once outside encoding.
pub fn[T] SceneDriver::picture_job(
  self : SceneDriver,
  scope : Scope,
  step : (Int32) -> T?,
  done : (T) -> Unit,
  cancel : () -> Unit,
) -> Unit {
  guard !scope.is_disposed() else { return }
  let b = self.picture_board()
  let mut result : T? = None
  let mut live = true
  let ready = (_ : SceneDriver) => live
  fn stop() {
    if live {
      live = false
      b.works.retain(w => !physical_equal(w.ready, ready))
      cancel()
    }
  }
  b.works.push({
    desk: None,
    ready,
    pending: ready,
    suspend: () => (),
    close: stop,
    work: n => if live && result is None { result = step(n) },
    settle: _ => {
      guard live && result is Some(v) else { return false }
      stop()
      done(v)
      true
    },
  })
  scope.on_cleanup(stop)
  self.surface_ext() |> ignore
  self.owe_paint()
}
