///|
/// Nodes the GPU draws from an `@effect.Effect`, and the programs a window keeps for them.

///|
/// Boxes with an effect a window draws at once. One more shows its background.
let max_effect_boxes : Int32 = 64

///|
/// The most pixels an effect is drawn at, those of a 4K window. A larger box gets a coarser one.
let max_effect_pixels : Double = 8294400.0

///|
/// Programs a window keeps that no box in view needs: scrolling back compiles nothing.
let max_idle_programs : Int32 = 16

///|
/// Programs in the compiler at once. The others wait for their turn.
let max_compiling : Int32 = 8

///|
let day_ns : UInt64 = 86_400_000_000_000UL

///|
priv struct EffectProgram {
  source : String
  /// 0 until it is opened.
  mut id : UInt32
  mut state : @engine.EffectState
  /// The boxes that hold it.
  mut users : Int32
}

///|
fn EffectProgram::in_compiler(self : EffectProgram) -> Bool {
  self.id != 0U && self.state is Compiling
}

///|
/// The programs of one window by their source, so the same effect made anew compiles nothing, and
/// the boxes that hold one. The program left last comes last.
priv struct EffectTable {
  mut port : &@engine.EffectPort?
  /// The device generation the programs were opened for.
  mut device : UInt32
  programs : Map[String, EffectProgram]
  boxes : Array[EffectView]
}

///|
fn SceneDriver::effect_table(self : SceneDriver) -> EffectTable {
  let board = self.picture_board()
  if board.effects is Some(table) {
    return table
  }
  let table : EffectTable = {
    port: None,
    device: 0U,
    programs: Map([]),
    boxes: [],
  }
  board.effects = Some(table)
  board.works.push({
    desk: None,
    suspend: () => (),
    ready: _ => table.ready(),
    settle: _ => {
      table.settle()
      false
    },
    // A snapshot waits for the first picture, not the program: that may be ready before it is asked.
    pending: _ => table.boxes.iter().any(v => v.stale && v.fault is None),
    work: _ => (),
    close: () => table.close(),
  })
  table
}

///|
/// Closes the programs, and forgets those without a box.
fn EffectTable::close(self : EffectTable) -> Unit {
  for p in self.programs.values().collect() {
    if p.id != 0U && self.port is Some(port) {
      port.close(p.id)
    }
    p.id = 0U
    p.state = Compiling
    if p.users == 0 {
      self.programs.remove(p.source)
    }
  }
  self.port = None
}

///|
/// Opens the programs again when the window has another device.
fn EffectTable::follow(
  self : EffectTable,
  port : &@engine.EffectPort,
  device : UInt32,
) -> Unit {
  if self.port is None || self.device != device {
    self.close()
    self.port = Some(port)
    self.device = device
    for v in self.boxes {
      v.stale = true
    }
    self.start()
  }
}

///|
/// Hands the compiler what it has room for.
fn EffectTable::start(self : EffectTable) -> Unit {
  guard self.port is Some(port) else { return }
  let mut room = max_compiling
  for _, p in self.programs {
    if p.in_compiler() {
      room -= 1
    }
  }
  for _, p in self.programs {
    guard room > 0 else { break }
    if p.id == 0U && p.state is Compiling {
      p.id = port.open(p.source)
      if p.id == 0U {
        p.state = Refused("no graphics device")
      } else {
        room -= 1
      }
    }
  }
}

///|
/// Whether a program came out of the compiler.
fn EffectTable::ready(self : EffectTable) -> Bool {
  guard self.port is Some(port) else { return false }
  self.programs
  .values()
  .any(p => p.in_compiler() && !(port.state(p.id) is Compiling))
}

///|
fn EffectTable::settle(self : EffectTable) -> Unit {
  guard self.port is Some(port) else { return }
  for _, p in self.programs {
    if p.in_compiler() {
      p.state = port.state(p.id)
    }
  }
  self.start()
  self.trim()
}

///|
fn EffectTable::enter(self : EffectTable, view : EffectView) -> EffectProgram {
  let source = view.effect.source()
  let p = self.programs.get_or_init(source, () => {
    source,
    id: 0U,
    state: Compiling,
    users: 0,
  })
  p.users += 1
  view.program = Some(p)
  self.boxes.push(view)
  self.start()
  p
}

///|
fn EffectTable::leave(self : EffectTable, view : EffectView) -> Unit {
  guard view.program is Some(p) else { return }
  view.program = None
  if self.boxes.search_by(v => physical_equal(v, view)) is Some(i) {
    self.boxes.remove(i) |> ignore
  }
  p.users -= 1
  if p.users == 0 {
    self.programs.remove(p.source)
    // One that never got to the compiler has nothing to keep.
    if p.id != 0U || p.state is Refused(_) {
      self.programs[p.source] = p
      self.trim()
    }
  }
}

///|
fn EffectTable::trim(self : EffectTable) -> Unit {
  let idle = self.programs
    .values()
    .filter(p => p.users == 0 && !p.in_compiler())
    .collect()
  for i in 0..<(idle.length() - max_idle_programs) {
    if idle[i].id != 0U && self.port is Some(port) {
      port.close(idle[i].id)
    }
    self.programs.remove(idle[i].source)
  }
}

///|
/// A node whose picture the GPU draws from an `@effect.Effect`.
priv struct EffectView {
  id : @engine.StableId
  effect : @effect.Effect
  /// `inputs` as a computation, run only from `paint`.
  read : Node
  mut inputs : Array[@effect.EffectInput]
  detail : Double
  step_ns : UInt64
  /// Held while the window shows the box, and with it a place in `EffectTable::boxes`.
  mut program : EffectProgram?
  mut surface : @engine.SurfaceRef?
  /// What it was last drawn at: the pixels, how many make a point, and whether it moved.
  mut size : (Int32, Int32)
  mut scale : Float
  mut moved : Bool
  /// The surface is behind the inputs, or there is none.
  mut stale : Bool
  /// The size and device generation there was no surface for.
  mut refused : (Int32, Int32, UInt32)?
  /// Why it shows its background, as the audit has it.
  mut fault : String?
  /// The clock when it was last drawn, 0 out of view, and how long it has been in view by then.
  mut last_ns : UInt64
  mut seen_ns : UInt64
}

///|
/// Fills `node` with `effect` (`docs/effects.md`).
///
/// `inputs` answers the values the effect asks for, in its order. A signal it reads draws the effect
/// again and compiles nothing. An effect that reads the time is drawn up to `fps` times a second
/// while it is in view, less often where a frame takes long, and stays at 0 seconds while motion is
/// reduced; any other is drawn once. `detail` is the share of the window's pixels it is drawn at: a
/// soft one looks the same at 0.5 and costs a quarter.
///
/// The box shows its own paint until the program is compiled. When the effect cannot be drawn, it
/// stays so and `@engine.audit_scene_ext` says why. An effect takes the place of the paint but for
/// `bg`, which shows through where it is transparent.
pub fn SceneDriver::bind_effect(
  self : SceneDriver,
  node : NodeHandle,
  effect : @effect.Effect,
  inputs~ : () -> Array[@effect.EffectInput] = () => [],
  fps~ : Double = 30.0,
  detail~ : Double = 1.0,
) -> Unit {
  let scope = node.scope()
  guard !scope.is_disposed() && node.is_alive() else { return }
  let id = node.id()
  if effect.error() is Some(why) {
    let watch = self.scene.watch_drawn(id, 0U)
    scope.on_cleanup(() => self.scene.unwatch_drawn(watch))
    self.scene.set_picture_fault(id, Some(effect_fault(why)))
    return
  }
  let read = scope.computation()
  let view : EffectView = {
    id,
    effect,
    read,
    inputs: [],
    detail: if detail.is_nan() {
      1.0
    } else {
      detail.clamp(min=0.05, max=1.0)
    },
    step_ns: if fps.is_nan() {
      canvas_step_ns
    } else {
      (1.0e9 / fps.clamp(min=1.0, max=120.0)).to_uint64()
    },
    program: None,
    surface: None,
    size: (0, 0),
    scale: 0.0,
    moved: false,
    stale: true,
    refused: None,
    fault: None,
    last_ns: 0UL,
    seen_ns: 0UL,
  }
  read.run = () => view.inputs = inputs()
  let table = self.effect_table()
  self.add_picture(
    scope,
    id,
    wants=(d, host, size) => view.wants(d, table, host, size),
    paint=(d, host, size, scale) => view.paint(d, table, host, size, scale),
    drop=host => view.drop(table, host),
    left_ns=(d, host, size) => {
      guard size is Some(_) &&
        view.fault is None &&
        view.program is Some({ state: Ready, .. }) &&
        view.runs(d, host) else {
        return None
      }
      let now = d.motion_ns()
      let due = view.last_ns + view.pace_ns(host)
      Some(if due > now { due - now } else { 0UL })
    },
  )
}

///|
fn effect_fault(why : String) -> String {
  "effect not drawn: \{why}"
}

///|
fn EffectView::runs(
  self : EffectView,
  d : SceneDriver,
  host : SurfaceHost,
) -> Bool {
  self.effect.moves() && !d.is_still(host)
}

///|
/// From one draw to the next.
fn EffectView::pace_ns(self : EffectView, host : SurfaceHost) -> UInt64 {
  self.step_ns + host.steps_to_skip() * canvas_step_ns
}

///|
/// The pixels it is drawn at in a box of `size`, and how many of them make one of the window's.
fn EffectView::pixels(
  self : EffectView,
  host : SurfaceHost,
  size : (Int32, Int32),
) -> (Int32, Int32, Double) {
  let longest = host.pixels.max_size()
  let (w, h) = (size.0.to_double(), size.1.to_double())
  let share = self.detail
    .min((max_effect_pixels / (w * h)).sqrt())
    .min(longest.to_double() / w.max(h))
  let side = (v : Double) => {
    (v * share).ceil().to_int().clamp(min=1, max=longest)
  }
  (side(w), side(h), share)
}

///|
fn EffectView::lost(self : EffectView, host : SurfaceHost) -> Bool {
  !(self.surface is Some(s) && @engine.SurfacePort::is_alive(host.pixels, s))
}

///|
fn EffectView::wants(
  self : EffectView,
  d : SceneDriver,
  table : EffectTable,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Bool {
  guard size is Some(px) else { return false }
  guard host.effects is Some(_) else { return self.fault is None }
  guard self.program is Some(program) else {
    return self.fault is None || table.boxes.length() < max_effect_boxes
  }
  let device = host.pixels.device_gen()
  if table.device != device || self.read.is_stale() {
    return true
  }
  match program.state {
    _ if self.effect.misfit(self.inputs) is Some(_) => false
    Compiling => false
    Refused(_) => self.fault is None
    Ready => {
      let (w, h, _) = self.pixels(host, px)
      let runs = self.runs(d, host)
      self.refused != Some((w, h, device)) &&
      (
        self.stale ||
        self.lost(host) ||
        (w, h) != self.size ||
        runs != self.moved ||
        (runs && d.motion_ns() >= self.last_ns + self.pace_ns(host))
      )
    }
  }
}

///|
fn EffectView::paint(
  self : EffectView,
  d : SceneDriver,
  table : EffectTable,
  host : SurfaceHost,
  size : (Int32, Int32)?,
  scale : Float,
) -> @engine.SurfaceRef? {
  let shown = match size {
    Some(px) => self.show(d, table, host, px, scale)
    None => {
      self.drop(table, host)
      Ok(None)
    }
  }
  let (surface, fault) = match shown {
    Ok(surface) => (surface, None)
    Err(why) => (None, Some(effect_fault(why)))
  }
  if fault != self.fault && !self.read.disposed {
    self.fault = fault
    d.scene.set_picture_fault(self.id, fault)
  }
  surface
}

///|
/// Brings the surface up to date and answers it, or why there is none. `Ok(None)` is one that is
/// still to come.
fn EffectView::show(
  self : EffectView,
  d : SceneDriver,
  table : EffectTable,
  host : SurfaceHost,
  px : (Int32, Int32),
  scale : Float,
) -> Result[@engine.SurfaceRef?, String] {
  guard host.effects is Some(port) else {
    return Err("this window has no effects")
  }
  table.follow(port, host.pixels.device_gen())
  let program = match self.program {
    Some(p) => p
    None if table.boxes.length() < max_effect_boxes => table.enter(self)
    None => return Err("\{max_effect_boxes} others are in view")
  }
  if self.read.is_stale() {
    self.read.settle() |> ignore
    // `inputs` is app code: it may have unmounted the node.
    guard !self.read.disposed else { return Ok(self.surface) }
    self.stale = true
  }
  if self.effect.misfit(self.inputs) is Some(why) {
    return Err(why)
  }
  match program.state {
    Refused(why) => return Err(why)
    Compiling => return Ok(self.surface)
    Ready => ()
  }
  let (w, h, share) = self.pixels(host, px)
  let runs = self.runs(d, host)
  let now = d.motion_ns()
  let pace = self.pace_ns(host)
  let due = runs && now >= self.last_ns + pace
  // On its own grid, or a frame that comes a little late would delay all after it.
  let now = if due && now < self.last_ns + 2UL * pace {
    self.last_ns + pace
  } else {
    now
  }
  if self.lost(host) {
    self.stale = true
  }
  if !(self.stale ||
    due ||
    (w, h) != self.size ||
    scale != self.scale ||
    runs != self.moved) {
    return Ok(self.surface)
  }
  self.stale = true
  self.size = (w, h)
  self.scale = scale
  self.moved = runs
  if runs && self.last_ns != 0UL && now > self.last_ns {
    // A window that slept did not show it.
    self.seen_ns += (now - self.last_ns).min(4UL * pace)
  }
  self.last_ns = now
  self.surface = match self.surface {
    Some(s) if @engine.SurfacePort::size_px(host.pixels, s) == Some((w, h)) ||
      host.pixels.resize(s, w, h) => Some(s)
    _ => {
      self.drop_surface(host)
      port.surface(w, h)
    }
  }
  guard self.surface is Some(s) else {
    self.refused = Some((w, h, table.device))
    return Err("no surface of \{w} by \{h} pixels")
  }
  self.refused = None
  let block = self.effect.block(
    w,
    h,
    // What `Point::time` promises.
    if runs {
      (self.seen_ns % day_ns).to_double() / 1.0e9
    } else {
      0.0
    },
    scale.to_double() * share,
    self.inputs,
  )
  if port.draw(program.id, s, block) {
    self.stale = false
  } else {
    // Every buffer of the surface is in use and the next frame tries again, or the device went and
    // compiles the program anew.
    program.state = port.state(program.id)
  }
  Ok(self.surface)
}

///|
fn EffectView::drop_surface(self : EffectView, host : SurfaceHost) -> Unit {
  if self.surface is Some(s) {
    @engine.SurfacePort::release(host.pixels, s)
    self.surface = None
  }
}

///|
/// Gives back what the box holds. The program stays in the table for a while.
fn EffectView::drop(
  self : EffectView,
  table : EffectTable,
  host : SurfaceHost,
) -> Unit {
  table.leave(self)
  self.drop_surface(host)
  self.refused = None
  self.stale = true
  self.last_ns = 0UL
}
