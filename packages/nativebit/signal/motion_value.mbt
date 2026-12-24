///|
pub(all) enum MotionEnd {
  Finished
  Interrupted
}

///|
priv struct MotionBook {
  values : Array[MotionValue]
  links : Array[ScrollValue]
  mut link_frame : ((&@engine.TextLayoutPort) -> Unit)?
  ready : Array[(Scope, () -> Unit)]
  mut wake : Bool
  sample : (UInt64, Bool) -> Unit
  mut glides : @engine.Glides?
  mut draw : ((Float, Float, Float, @nb.Color, UInt32, Map[UInt64, UInt64]) -> (
    FixedArray[Byte],
    FixedArray[Byte],
    UInt32,
  ) raise @engine.PacketError)?
  conflicts : (@engine.StableId, Array[@engine.SpringSpec]) -> Bool
}

///|
priv struct MotionBinding {
  id : @engine.StableId
  prop : @engine.SpringProp
  write : (@engine.Scene, @engine.StableId, Double) -> Unit
}

///|
struct MotionValue {
  ext : WorkbenchExt
  owner : Scope
  bindings : Array[MotionBinding]
  mut x : Double
  mut start : UInt64
  mut due : UInt64
  mut interval : UInt64
  mut speed : Double
  mut track : @engine.MotionTrack?
  mut done : ((MotionEnd) -> Unit)?
  mut terminal : Bool
  mut live : Bool
}

///|
/// The two closures keep the sampler and binding lookup out of windows with no values.
fn WorkbenchExt::motion_book(self : WorkbenchExt) -> MotionBook {
  if self.motion is Some(m) {
    return m
  }
  let d = self.driver
  let values : Array[MotionValue] = []
  let ready : Array[(Scope, () -> Unit)] = []
  let lifetime = d.root_scope.child()
  lifetime.on_cleanup(() => d.end_exits())
  let timer = d.timer(lifetime, () => {
    if self.motion is Some(m) {
      m.wake = true
    }
  })
  let book : MotionBook = {
    values,
    links: [],
    link_frame: None,
    ready,
    wake: false,
    conflicts: (id, specs) => {
      values.any(v => {
        v.bindings.any(b => b.id == id && specs.any(s => s.prop == b.prop))
      })
    },
    glides: None,
    draw: None,
    sample: (now, project) => {
      guard self.motion is Some(m) else { return }
      m.wake = false
      timer.stop()
      let mut delay = 0UL
      if m.link_frame is Some(stage) && d.text_shaper is Some(shaper) {
        stage(shaper)
      }
      let still = self.motion_still()
      for v in values {
        if v.track is Some(t) {
          if still || now >= v.due {
            let elapsed = if still {
              0xffff_ffff_ffff_ffffUL
            } else {
              now - v.start
            }
            let (x, speed, finished) = t.sample(elapsed)
            v.x = x
            v.speed = speed
            v.terminal = finished
            if !finished && v.interval > 0UL {
              let wait = t.next_delay_ns(elapsed, v.interval)
              v.due = now + wait.min(0xffff_ffff_ffff_ffffUL - now)
            }
          }
          if !v.terminal {
            if v.due <= now {
              m.wake = true
            } else if delay == 0UL || v.due - now < delay {
              delay = v.due - now
            }
          }
        }
        v.bindings.retain(b => d.scene.is_valid(b.id))
        for b in v.bindings {
          (b.write)(d.scene, b.id, v.x)
        }
      }
      if m.glides is Some(g) {
        if g.stage(now, d.viewport(), still, project~) {
          m.wake = true
          m.draw = Some((w, h, s, c, caps, revs) => {
            g.encode(w, h, s, c, caps, revs)
          })
        } else {
          m.draw = None
        }
      }
      // Already inside the frame, so arm against this clock without waiting another frame.
      if delay > 0UL {
        timer.state = Due(
          d.frame_ms() +
          (d.frame_ns % 1_000_000UL + delay + 999_999UL) / 1_000_000UL,
        )
      }
    },
  }
  self.motion = Some(book)
  self.attach(
    ExtPart::new(
      needs_frame=() => book.wake || !ready.is_empty(),
      before_layout=_ => {
        guard !ready.is_empty() else { return }
        let batch = ready.copy()
        ready.clear()
        ready.shrink_to_fit()
        for item in batch {
          if !item.0.is_disposed() {
            d.invoke_app(item.1)
          }
        }
      },
      on_submit=res => {
        if res is Retry {
          return
        }
        guard res is Accepted else {
          book.wake = true
          return
        }
        if book.glides is Some(g) {
          g.accept()
        }
        for v in values {
          if v.terminal {
            v.end(Finished)
          }
        }
      },
      teardown=() => {
        lifetime.dispose()
        for v in values {
          v.live = false
          v.done = None
        }
        values.clear()
        values.shrink_to_fit()
        ready.clear()
        ready.shrink_to_fit()
      },
    ),
    owner=lifetime,
  )
  book
}

///|
fn WorkbenchExt::motion_still(self : WorkbenchExt) -> Bool {
  self.reduced_motion ||
  (self.driver.surface_host() is Some(host) && (host.reduced_motion)())
}

///|
/// None for a nonfinite initial value, a dead or foreign owner or an uninstalled extension.
pub fn WorkbenchExt::motion_value(
  self : WorkbenchExt,
  owner : Scope,
  x : Double,
) -> MotionValue? {
  guard x.is_finite() &&
    self.driver.owns_scope(owner) &&
    self.driver.ext is Some(_) &&
    self.driver.workbench is Some(installed) &&
    physical_equal(self, installed) else {
    return None
  }
  let book = self.motion_book()
  let v : MotionValue = {
    ext: self,
    owner,
    x,
    start: 0UL,
    due: 0UL,
    interval: 0UL,
    speed: 0,
    track: None,
    done: None,
    bindings: [],
    terminal: false,
    live: true,
  }
  book.values.push(v)
  owner.on_cleanup(() => {
    v.live = false
    v.done = None
    forget(book.values, v)
    book.ready.retain(r => !r.0.is_disposed())
    book.ready.shrink_to_fit()
    book.wake = true
  })
  Some(v)
}

///|
fn MotionValue::end(self : MotionValue, result : MotionEnd) -> Unit {
  if self.done is Some(f) && self.ext.motion is Some(m) {
    m.ready.push((self.owner, () => f(result)))
  }
  self.done = None
  self.track = None
  self.terminal = false
}

///|
fn MotionValue::start_track(
  self : MotionValue,
  x : Double,
  track : @engine.MotionTrack?,
  delay : Int32,
  done : ((MotionEnd) -> Unit)?,
  max_fps : Int32?,
) -> Bool {
  let interval = match max_fps {
    Some(hz) if hz > 0 => 999_999_999UL / hz.to_uint64() + 1UL
    Some(_) => return false
    None => 0UL
  }
  self.end(Interrupted)
  self.x = x
  let now = (self.ext.clock)()
  let wait = delay.to_uint64() * 1_000_000UL
  self.start = now + wait.min(0xffff_ffff_ffff_ffffUL - now)
  self.due = self.start
  self.interval = interval
  self.speed = 0
  self.track = track
  self.done = done
  if self.ext.motion is Some(m) {
    m.wake = true
  }
  true
}

///|
/// Current position and velocity per second, without subscribing.
pub fn MotionValue::read(self : MotionValue) -> (Double, Double) {
  guard self.live && self.track is Some(t) else { return (self.x, 0) }
  let now = (self.ext.clock)()
  let still = self.ext.motion_still()
  if !still && now < self.start {
    return (self.x, 0)
  }
  if !still && now < self.due {
    return (self.x, self.speed)
  }
  let (x, v, _) = t.sample(
    if still {
      0xffff_ffff_ffff_ffffUL
    } else {
      now - self.start
    },
  )
  (x, v)
}

///|
/// False for a dead value, negative delay or duration, nonfinite target or invalid Bézier.
/// Springs inherit velocity. Timed curves start at the current position with their own slope.
pub fn MotionValue::to(
  self : MotionValue,
  target : Double,
  curve : @engine.Curve,
  delay_ms~ : Int32 = 0,
  max_fps? : Int32,
  done? : (MotionEnd) -> Unit,
) -> Bool {
  guard self.live && delay_ms >= 0 else { return false }
  let (x, v) = self.read()
  guard @engine.MotionTrack::to(
      x,
      if delay_ms == 0 {
        v
      } else {
        0
      },
      target,
      curve,
    )
    is Some(t) else {
    return false
  }
  self.start_track(x, Some(t), delay_ms, done, max_fps)
}

///|
/// False for a dead value, nonfinite speed or bounds, or an interval missing the current position.
pub fn MotionValue::coast(
  self : MotionValue,
  min~ : Double,
  max~ : Double,
  speed? : Double,
  max_fps? : Int32,
  done? : (MotionEnd) -> Unit,
) -> Bool {
  guard self.live else { return false }
  let (x, v) = self.read()
  guard @engine.MotionTrack::coast(x, speed.unwrap_or(v), min, max) is Some(t) else {
    return false
  }
  self.start_track(x, Some(t), 0, done, max_fps)
}

///|
pub fn MotionValue::stop(self : MotionValue) -> Unit {
  self.jump(self.read().0) |> ignore
}

///|
pub fn MotionValue::jump(self : MotionValue, x : Double) -> Bool {
  guard self.live && x.is_finite() else { return false }
  self.start_track(x, None, 0, None, None)
}

///|
/// Apply x * gain + bias. False for dead or foreign nodes, dead values, nonfinite
/// coefficients, a color property or a writer already bound to this property.
pub fn MotionValue::bind(
  self : MotionValue,
  node : NodeHandle,
  prop : @engine.SpringProp,
  gain~ : Double = 1,
  bias~ : Double = 0,
) -> Bool {
  guard gain.is_finite() && bias.is_finite() else { return false }
  match prop {
    Bg | BorderColor | TextColor | OutlineColor | ShadowColor => return false
    _ => ()
  }
  self.add_binding(node, prop, (scene, id, x) => {
    scene.apply_motion_scalar(id, prop, x * gain + bias)
  })
}

///|
fn MotionValue::add_binding(
  self : MotionValue,
  node : NodeHandle,
  prop : @engine.SpringProp,
  write : (@engine.Scene, @engine.StableId, Double) -> Unit,
) -> Bool {
  guard self.live &&
    self.ext.motion is Some(m) &&
    node.is_alive() &&
    physical_equal(node.scene(), self.ext.driver.scene) else {
    return false
  }
  let id = node.id()
  if (
      self.ext.springs.get((id.idx, id.gen)) is Some(specs) &&
      specs.any(s => s.prop == prop)
    ) ||
    m.values.any(v => v.bindings.any(b => b.id == id && b.prop == prop)) {
    return false
  }
  self.bindings.push({ id, prop, write, })
  m.wake = true
  true
}

///|
/// Glide a layout box or fade in an insertion. Matching nonzero shared keys
/// pass the last visible box within a layer and group. Set fade on both ends
/// to retain their content. A fade requires a nonzero key. False for a dead or
/// foreign node, an uninstalled extension, a second registration or a bad curve.
pub fn WorkbenchExt::glide(
  self : WorkbenchExt,
  node : NodeHandle,
  curve : @engine.Curve,
  shared~ : UInt64 = 0UL,
  shared_group~ : UInt64 = 0UL,
  fade? : @engine.SharedScale,
  clip~ : Bool = true,
) -> Bool {
  guard node.is_alive() &&
    physical_equal(node.scene(), self.driver.scene) &&
    self.driver.ext is Some(_) &&
    self.driver.workbench is Some(installed) &&
    physical_equal(self, installed) else {
    return false
  }
  let book = self.motion_book()
  let glides = match book.glides {
    Some(g) => g
    None => @engine.Glides::new(self.driver.scene)
  }
  guard glides.watch(node.id(), curve, shared~, shared_group~, fade?, clip~) else {
    return false
  }
  book.glides = Some(glides)
  if fade is Some(_) {
    self.register_exit(node, curve, true) |> ignore
  }
  book.wake = true
  true
}
