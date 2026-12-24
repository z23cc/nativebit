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
  /// The device the programs were opened for, as `device_of` has it.
  mut device : (UInt32, UInt32)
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
    device: (0U, 0U),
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
/// The generations of what holds the surfaces and of what draws into them.
fn device_of(
  host : SurfaceHost,
  port : &@engine.EffectPort,
) -> (UInt32, UInt32) {
  (host.pixels.device_gen(), port.device_gen())
}

///|
/// Opens the programs again and has every box drawn when the window has another device, or lost
/// the one it had.
fn EffectTable::follow(
  self : EffectTable,
  port : &@engine.EffectPort,
  device : (UInt32, UInt32),
) -> Unit {
  if self.port is None || self.device != device {
    self.close()
    self.port = Some(port)
    self.device = device
    for v in self.boxes {
      if v.effect.picture_mask() != 0 {
        v.drawn = false
      }
      v.stale = true
      v.refused = None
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
  mut running : Bool
  mut page : UInt64
  mut progress : Float
  /// `inputs` as a computation, run only from `paint`.
  read : Node
  mut inputs : Array[@effect.EffectInput]
  detail : Double
  step_ns : UInt64
  /// Held while the window shows the box, and with it a place in `EffectTable::boxes`.
  mut program : EffectProgram?
  mut surface : @engine.SurfaceRef?
  /// The surface holds a picture of this effect. The window shows it only then.
  mut drawn : Bool
  /// What it was last drawn at: the pixels, how many make a point, and whether it moved.
  mut size : (Int32, Int32)
  mut scale : Float
  mut moved : Bool
  /// The surface is behind the inputs, or there is none.
  mut stale : Bool
  /// The size there was no surface for.
  mut refused : (Int32, Int32)?
  /// Why it cannot be drawn, as the audit has it.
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
/// stays so and `@engine.audit_scene_ext` says why; while the graphics device is gone, a picture
/// that is still there stays. An effect takes the place of the fill but for `bg`, which shows
/// through where it is transparent. The border lies on it and the shadow around it.
pub fn SceneDriver::bind_effect(
  self : SceneDriver,
  node : NodeHandle,
  effect : @effect.Effect,
  inputs~ : () -> Array[@effect.EffectInput] = () => [],
  fps~ : Double = 30.0,
  detail~ : Double = 1.0,
  running~ : () -> Bool = () => effect.moves(),
  page~ : () -> UInt64 = () => 0UL,
  progress~ : () -> Double = () => 1.0,
) -> Unit {
  let scope = node.scope()
  guard !scope.is_disposed() && self.owns_node(node) else { return }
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
    running: false,
    page: 0,
    progress: 1,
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
    drawn: false,
    size: (0, 0),
    scale: 0.0,
    moved: false,
    stale: true,
    refused: None,
    fault: None,
    last_ns: 0UL,
    seen_ns: 0UL,
  }
  read.run = () => {
    view.inputs = inputs()
    view.running = running()
    view.page = page()
    view.progress = Float::from_double(progress().clamp(min=0, max=1))
  }
  let table = self.effect_table()
  self.add_picture(
    scope,
    id,
    wants=(d, host, size) => view.wants(d, table, host, size),
    paint=(d, host, size, scale) => view.paint(d, table, host, size, scale),
    drop=host => {
      view.drop(table, host)
      view.clear_picture(self.scene)
    },
    left_ns=(d, host, size) => {
      guard size is Some(_) &&
        view.fault is None &&
        view.program is Some({ state: Ready, .. }) &&
        view.runs(d, host) else {
        return None
      }
      let now = d.motion_ns()
      let due = view.due_ns(host)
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
  self.running && !d.is_still(host)
}

///|
/// From one draw to the next.
fn EffectView::pace_ns(self : EffectView, host : SurfaceHost) -> UInt64 {
  self.step_ns + host.steps_to_skip() * canvas_step_ns
}

///|
/// When a frame may draw it again. The clock of a frame is rounded and early at times: without
/// room for that, an effect as fast as the display would miss every other frame. `last_ns` keeps
/// to its grid, so there are no more draws for it.
fn EffectView::due_ns(self : EffectView, host : SurfaceHost) -> UInt64 {
  let pace = self.pace_ns(host)
  self.last_ns + pace - pace / 4UL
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
  let share = (if self.effect.picture_mask() != 0 { 1.0 } else { self.detail })
    .min((max_effect_pixels / (w * h)).sqrt())
    .min(longest.to_double() / w.max(h))
  let side = (v : Double) => {
    (v * share).ceil().to_int().clamp(min=1, max=longest)
  }
  (side(w), side(h), share)
}

///|
fn EffectView::lost(self : EffectView, host : SurfaceHost) -> Bool {
  self.effect.picture_mask() == 0 &&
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
  guard host.effects is Some(port) else { return self.fault is None }
  guard self.program is Some(program) else {
    return self.fault is None || table.boxes.length() < max_effect_boxes
  }
  if table.device != device_of(host, port) || self.read.is_stale() {
    return true
  }
  match program.state {
    _ if self.effect.misfit(self.inputs) is Some(_) => false
    Compiling => false
    Refused(_) => self.fault is None
    Ready => {
      let (w, h, _) = self.pixels(host, px)
      let runs = self.runs(d, host)
      self.refused != Some((w, h)) &&
      (
        self.stale ||
        self.lost(host) ||
        (w, h) != self.size ||
        runs != self.moved ||
        (runs && d.motion_ns() >= self.due_ns(host))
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
  let why = match size {
    Some(px) => self.draw(d, table, host, px, scale)
    None => {
      self.drop(table, host)
      None
    }
  }
  if why is Some(_) || size is None || !self.drawn {
    self.clear_picture(d.scene)
  }
  let fault = why.map(effect_fault)
  if fault != self.fault && !self.read.disposed {
    self.fault = fault
    d.scene.set_picture_fault(self.id, fault)
  }
  if self.drawn && !self.lost(host) {
    self.surface
  } else {
    None
  }
}

///|
/// Brings the surface up to date, or answers why it cannot be. It is not touched before there is a
/// program and a device to draw it with.
fn EffectView::draw(
  self : EffectView,
  d : SceneDriver,
  table : EffectTable,
  host : SurfaceHost,
  px : (Int32, Int32),
  scale : Float,
) -> String? {
  guard host.effects is Some(port) else {
    return Some("this window has no effects")
  }
  table.follow(port, device_of(host, port))
  let program = match self.program {
    Some(p) => p
    None if table.boxes.length() < max_effect_boxes => table.enter(self)
    None => return Some("\{max_effect_boxes} others are in view")
  }
  if self.read.is_stale() {
    self.read.settle() |> ignore
    // `inputs` is app code: it may have unmounted the node.
    guard !self.read.disposed else { return None }
    self.stale = true
  }
  if self.effect.misfit(self.inputs) is Some(why) {
    self.drawn = false
    return Some(why)
  }
  match program.state {
    Refused(why) => {
      // Without a device, which is no id, the last picture may stay.
      self.drawn = self.drawn && program.id == 0U
      return Some(why)
    }
    Compiling => return None
    Ready => ()
  }
  let (w, h, share) = self.pixels(host, px)
  let runs = self.runs(d, host)
  let now = d.motion_ns()
  let pace = self.pace_ns(host)
  let due = runs && now >= self.due_ns(host)
  // On its own grid, or a frame that comes a little late would delay all after it.
  let now = if due && now < self.last_ns + 2UL * pace {
    self.last_ns + pace
  } else {
    now.max(self.last_ns)
  }
  if self.lost(host) {
    self.stale = true
  }
  if !(self.stale ||
    due ||
    (w, h) != self.size ||
    scale != self.scale ||
    runs != self.moved) {
    return None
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
  if self.effect.picture_mask() != 0 {
    self.stale = false
    guard w == px.0 &&
      h == px.1 &&
      d.scene.set_picture_program(
        self.id,
        program.id,
        self.effect.picture_mask(),
        self.page,
        if d.is_still(host) {
          1
        } else {
          self.progress
        },
        self.effect.block(
          w,
          h,
          (self.seen_ns % day_ns).to_double() / 1.0e9,
          scale.to_double(),
          self.inputs,
        ),
      ) else {
      self.refused = Some((w, h))
      return Some("picture group budget exceeded")
    }
    self.drawn = true
    return None
  }
  if !(self.surface is Some(s) &&
    @engine.SurfacePort::size_px(host.pixels, s) == Some((w, h))) {
    self.drawn = false
    if !(self.surface is Some(s) && host.pixels.resize(s, w, h)) {
      self.drop_surface(host)
      self.surface = port.surface(w, h)
    }
  }
  guard self.surface is Some(s) else {
    self.refused = Some((w, h))
    return Some("no surface of \{w} by \{h} pixels")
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
  // Otherwise the next frame tries again: every buffer of the surface is in use, or the device went.
  if port.draw(program.id, s, block) {
    self.stale = false
    self.drawn = true
  }
  None
}

///|
fn EffectView::drop_surface(self : EffectView, host : SurfaceHost) -> Unit {
  if self.surface is Some(s) {
    @engine.SurfacePort::release(host.pixels, s)
    self.surface = None
    self.drawn = false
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

///|
fn EffectView::clear_picture(self : EffectView, scene : @engine.Scene) -> Unit {
  if self.effect.picture_mask() != 0 {
    scene.set_picture_program(self.id, 0, 0, 0, 0, []) |> ignore
  }
}
