///|
/// A node the app draws itself, pixel by pixel.

///|
/// What a canvas draws at: its size in device pixels, and how many of them
/// make a point.
struct CanvasSize {
  width_px : Int32
  height_px : Int32
  scale : Float
  canvas : Canvas
}

///|
pub fn CanvasSize::width_px(self : CanvasSize) -> Int32 {
  self.width_px
}

///|
pub fn CanvasSize::height_px(self : CanvasSize) -> Int32 {
  self.height_px
}

///|
pub fn CanvasSize::scale(self : CanvasSize) -> Float {
  self.scale
}

///|
/// How far the loop of `bind_canvas(loop_ms~)` has come, from 0 up to 1. Always
/// 0 without a loop and while motion is reduced.
pub fn CanvasSize::phase(self : CanvasSize) -> Double {
  self.canvas.phase()
}

///|
/// A transparent buffer of this size to fill and return. The canvas keeps it
/// from one draw to the next, so redrawing at the same size allocates nothing;
/// do not hold on to it.
pub fn CanvasSize::buffer(self : CanvasSize) -> @engine.PixelBuffer {
  match self.canvas.buffer {
    Some(b) if b.width_px == self.width_px && b.height_px == self.height_px => {
      b.clear()
      b
    }
    _ => {
      // `Canvas::fits` let only sizes through that a buffer can have.
      let b = @engine.PixelBuffer::new(self.width_px, self.height_px).unwrap()
      self.canvas.buffer = Some(b)
      b
    }
  }
}

///|
priv struct Canvas {
  node : NodeHandle
  /// The draw function as a computation: a signal it reads paints it `Dirty`,
  /// and it runs only from `paint`.
  draw : Node
  mut surface : @engine.SurfaceRef?
  fit : @engine.SurfaceFit
  /// What the last draw ran at.
  mut size : (Int32, Int32)
  mut scale : Float
  mut buffer : @engine.PixelBuffer?
  /// Drawn and not written to the surface yet.
  mut ready : @engine.PixelBuffer?
  /// The node size and device generation at which the last drawing got no
  /// surface: it was too large, or there was no room. The canvas sleeps until
  /// one of them or what `draw` reads changes.
  mut refused : (Int32, Int32, UInt32)?
  keep : Bool
  /// How long one turn of the loop takes, 0 without one.
  loop_ns : UInt64
  /// The loop step of the last draw, 0 at rest.
  mut step : UInt64
}

///|
/// A loop redraws at most this often: each draw is an upload, and a surface
/// that changed repaints more than a box fill does.
let canvas_step_ns : UInt64 = 33_333_333UL

///|
/// Draws `node` with `draw`: premultiplied BGRA8 pixels, sRGB encoded, for the
/// size it is given (`CanvasSize::buffer`). A buffer of another size goes over
/// the node by `fit`; one over `PixelPort::max_size` is not shown.
///
/// `draw` runs just before a frame is sent, at most once per frame: when a
/// signal or memo it read last time changed, when the node's size in device
/// pixels or the window's scale changed, and when the device was lost. While
/// the node is hidden, scrolled out of view or empty it does not run; what
/// changed meanwhile is drawn once when it shows again. A `draw` that changes a
/// signal it reads runs again next frame. The surface goes with the node or
/// with its window.
///
/// The node's `bg` shows through transparent pixels, and alone where the
/// window has no surfaces; its border and shadow are not drawn. One canvas per
/// node.
///
/// `keep=false` gives the surface and its buffer back while the node is out of
/// sight, and draws again when it returns: for many small drawings in a long
/// page.
///
/// With `loop_ms` above 0 the drawing moves: `draw` also runs up to 30 times a
/// second, less often where a frame takes long, and reads `CanvasSize::phase`
/// off the clock that `WorkbenchExt::loop_fill_phase` goes by. The window sleeps
/// while nothing of the node shows, and motion rests at phase 0 while it is
/// reduced.
pub fn SceneDriver::bind_canvas(
  self : SceneDriver,
  node : NodeHandle,
  draw : (CanvasSize) -> @engine.PixelBuffer,
  keep~ : Bool = true,
  loop_ms~ : UInt64 = 0UL,
  fit~ : @engine.SurfaceFit = Stretch,
) -> Unit {
  let scope = node.scope()
  guard !scope.is_disposed() && node.is_alive() else { return }
  let compute = scope.computation()
  let canvas : Canvas = {
    node,
    draw: compute,
    surface: None,
    fit,
    size: (0, 0),
    scale: 0.0,
    buffer: None,
    ready: None,
    refused: None,
    keep,
    loop_ns: loop_ms * 1_000_000UL,
    step: 0UL,
  }
  compute.run = () => {
    let (width_px, height_px) = canvas.size
    canvas.ready = Some(
      draw({ width_px, height_px, scale: canvas.scale, canvas, }),
    )
  }
  self.add_picture(scope, {
    id: node.id(),
    wants: (d, host, size) => canvas.wants(d, host, size),
    paint: (d, host, size, scale) => canvas.paint(d, host, size, scale),
    drop: host => canvas.drop(host),
    due_ns: d => canvas.due_ns(d),
  })
}

///|
fn Canvas::phase(self : Canvas) -> Double {
  guard self.step != 0UL else { return 0.0 }
  (self.step * canvas_step_ns % self.loop_ns).to_double() /
  self.loop_ns.to_double()
}

///|
/// The step the loop is at now, 0 at rest.
fn Canvas::step_now(
  self : Canvas,
  d : SceneDriver,
  host : SurfaceHost,
) -> UInt64 {
  if self.loop_ns == 0UL || d.is_still(host) {
    0UL
  } else {
    d.frame_ns / canvas_step_ns
  }
}

///|
/// The step to draw after the last one. Where frames are slow and take the
/// app's own thread, it leaves some out: a loop never fills more than an eighth
/// of the time.
fn Canvas::next_step(self : Canvas, host : SurfaceHost) -> UInt64 {
  let slow = ((host.frame_cost_ms)() / 4.0).clamp(min=0.0, max=14.0)
  self.step + 1UL + slow.to_uint64()
}

///|
/// Whether the loop has moved on from what the surface shows.
fn Canvas::moved(self : Canvas, d : SceneDriver, host : SurfaceHost) -> Bool {
  guard self.surface is Some(_) else { return false }
  let now = self.step_now(d, host)
  if now == 0UL || now < self.step {
    now != self.step
  } else {
    now >= self.next_step(host)
  }
}

///|
/// Only where `paint` would draw: a deadline nothing takes up is a wait of zero
/// for ever.
fn Canvas::due_ns(self : Canvas, d : SceneDriver) -> UInt64? {
  guard self.loop_ns != 0UL &&
    d.surface_host() is Some(host) &&
    !d.is_still(host) &&
    self.surface is Some(_) &&
    d.takes_surfaces() &&
    d.picture_size(self.node.id(), d.last_scale) is Some(px) &&
    host.fits(px) else {
    return None
  }
  Some(self.next_step(host) * canvas_step_ns)
}

///|
/// A box drawn by `draw` (`bind_canvas`), owned by `scope`.
pub fn SceneDriver::canvas(
  self : SceneDriver,
  scope : Scope,
  key : UInt64,
  draw : (CanvasSize) -> @engine.PixelBuffer,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> NodeHandle {
  let node = NodeHandle::box(scope, self.scene, key, layout~)
  self.bind_canvas(node, draw)
  node
}

///|
/// Whether the surface has to be made again: never made, or lost.
fn Canvas::lost(self : Canvas, host : SurfaceHost) -> Bool {
  !(self.surface is Some(s) && @engine.SurfacePort::is_alive(host.pixels, s))
}

///|
fn Canvas::is_refused(
  self : Canvas,
  host : SurfaceHost,
  size : (Int32, Int32),
) -> Bool {
  self.refused == Some((size.0, size.1, host.pixels.device_gen()))
}

///|
/// Whether a surface can be this large, whatever room there is.
fn SurfaceHost::fits(self : SurfaceHost, size : (Int32, Int32)) -> Bool {
  let longest = self.pixels.max_size()
  size.0 <= longest &&
  size.1 <= longest &&
  size.0.to_int64() * size.1.to_int64() * 4L <= 0x7fff_ffffL
}

///|
fn Canvas::wants(
  self : Canvas,
  d : SceneDriver,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Bool {
  guard size is Some(px) && host.fits(px) else { return false }
  self.ready is Some(_) ||
  px != self.size ||
  self.moved(d, host) ||
  (self.lost(host) && !self.is_refused(host, px)) ||
  self.draw.is_stale()
}

///|
fn Canvas::paint(
  self : Canvas,
  driver : SceneDriver,
  host : SurfaceHost,
  size : (Int32, Int32)?,
  scale : Float,
) -> Unit {
  guard size is Some(px) else {
    if !self.keep && (self.surface is Some(_) || self.buffer is Some(_)) {
      self.drop(host)
      driver.show_surface(self.node.id(), host, None)
    }
    return
  }
  guard host.fits(px) else {
    self.drop(host)
    driver.show_surface(self.node.id(), host, None)
    return
  }
  if px != self.size ||
    scale != self.scale ||
    (self.lost(host) && !self.is_refused(host, px)) ||
    self.moved(driver, host) {
    self.size = px
    self.scale = scale
    self.step = self.step_now(driver, host)
    self.draw.state = Dirty
  }
  self.draw.settle() |> ignore
  // `draw` is app code: it may have unmounted the node.
  guard !self.draw.disposed && self.ready is Some(pixels) else { return }
  self.refused = None
  let port = host.pixels
  let (w, h) = (pixels.width_px, pixels.height_px)
  let surface = match self.surface {
    _ if !host.fits((w, h)) => {
      self.drop_surface(host)
      None
    }
    Some(s) if @engine.SurfacePort::size_px(port, s) == Some((w, h)) => Some(s)
    Some(s) if port.resize(s, w, h) => Some(s)
    _ => {
      self.drop_surface(host)
      port.create(w, h)
    }
  }
  self.surface = surface
  guard surface is Some(s) else {
    self.ready = None
    self.refused = Some((px.0, px.1, port.device_gen()))
    driver.show_surface(self.node.id(), host, None)
    return
  }
  // Refused while every buffer of the surface is in use: `ready` stays, and
  // the next frame tries again.
  if port.upload(
      s,
      { x: 0, y: 0, w, h, },
      pixels.pixels,
      offset=0,
      stride=pixels.stride,
    ) {
    self.ready = None
  }
  driver.show_surface(self.node.id(), host, Some(s), fit=self.fit)
}

///|
fn Canvas::drop_surface(self : Canvas, host : SurfaceHost) -> Unit {
  if self.surface is Some(s) {
    @engine.SurfacePort::release(host.pixels, s)
    self.surface = None
  }
}

///|
fn Canvas::drop(self : Canvas, host : SurfaceHost) -> Unit {
  self.drop_surface(host)
  self.ready = None
  self.buffer = None
  self.refused = None
}

///|
/// A computation that runs when its owner settles it, never from the effect
/// queue, and dies with the scope.
fn Scope::computation(self : Scope) -> Node {
  let node : Node = {
    graph: self.graph,
    id: self.graph.alloc_id(),
    state: Dirty,
    sources: [],
    out: None,
    run: () => (),
    is_effect: false,
    disposed: self.disposed,
    queued: false,
  }
  if !self.disposed {
    self.nodes.push(node)
  }
  node
}

///|
/// Whether `settle` would run the body, pulling the memos it reads to find out.
fn Node::is_stale(self : Node) -> Bool {
  if self.state is Check {
    self.state = Settling
    for source in self.sources.copy() {
      if source.owner is Some(owner) {
        owner.settle() |> ignore
      }
      if self.state is Dirty {
        break
      }
    }
    if self.state is Settling {
      self.state = Clean
    }
  }
  self.state is Dirty
}
