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
}

///|
/// Draws `node` with `draw`: premultiplied BGRA8 pixels, sRGB encoded, for the
/// size it is given (`CanvasSize::buffer`). A buffer of another size is
/// stretched over the node; one over `PixelPort::max_size` is not shown.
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
pub fn SceneDriver::bind_canvas(
  self : SceneDriver,
  node : NodeHandle,
  draw : (CanvasSize) -> @engine.PixelBuffer,
  keep~ : Bool = true,
) -> Unit {
  let scope = node.scope()
  guard !scope.is_disposed() && node.is_alive() else { return }
  let compute = scope.computation()
  let canvas : Canvas = {
    node,
    draw: compute,
    surface: None,
    size: (0, 0),
    scale: 0.0,
    buffer: None,
    ready: None,
    refused: None,
    keep,
  }
  compute.run = () => {
    let (width_px, height_px) = canvas.size
    canvas.ready = Some(
      draw({ width_px, height_px, scale: canvas.scale, canvas, }),
    )
  }
  self.add_picture(scope, {
    id: node.id(),
    wants: (_, host, size) => canvas.wants(host, size),
    paint: (d, host, size, scale) => canvas.paint(d, host, size, scale),
    drop: host => canvas.drop(host),
    due_ns: _ => None,
  })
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
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Bool {
  guard size is Some(px) && host.fits(px) else { return false }
  self.ready is Some(_) ||
  px != self.size ||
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
    (self.lost(host) && !self.is_refused(host, px)) {
    self.size = px
    self.scale = scale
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
  driver.show_surface(self.node.id(), host, Some(s))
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
