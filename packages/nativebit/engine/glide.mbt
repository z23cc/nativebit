///|
priv struct GlideSample {
  from : @nb.Rect
  target : @nb.Rect
  shown : @nb.Rect
  start : UInt64
  initial : Float
  alpha : Float
  active : Bool
}

///|
priv struct GlideItem {
  id : StableId
  track : MotionTrack
  shared : UInt64
  shared_group : UInt64
  fade : (SharedScale, Bool)?
  mut blend : (Blend, SharedBox)?
  returning : Bool
  mut visible : Bool
  mut enter : Bool
  mut accepted : GlideSample?
  mut staged : GlideSample?
}

///|
priv struct Projection {
  rect : LayoutRect
  alpha : Float
  clip : Bool
  stack : PictureStack?
  corners : @nb.Corners?
}

///|
struct Glides {
  scene : Scene
  items : Map[Int32, GlideItem]
  mut previous : Map[(UInt64, UInt64, UInt64), SharedBox?]
  mut destinations : Map[(UInt64, UInt64, UInt64), SharedBox?]
  sources : Map[Int32, (@nb.Rect, Float)]
  claimed : Map[Int32, Bool]
  ghosts : Array[Ghost]
  exits : Map[UInt64, (MotionTrack, Projection)]
  mut used : Int32
  draw : Map[Int32, Projection]
  trailing : Map[Int32, Array[Int32]]
  mut viewport : (Float, Float)?
  mut next : (Float, Float)
}

///|
pub fn Glides::new(scene : Scene) -> Glides {
  {
    scene,
    items: Map([]),
    previous: Map([]),
    destinations: Map([]),
    sources: Map([]),
    claimed: Map([]),
    ghosts: [],
    used: 0,
    exits: Map([]),
    trailing: Map([]),
    draw: Map([]),
    viewport: None,
    next: (0, 0),
  }
}

///|
pub fn Glides::watch(
  self : Glides,
  id : StableId,
  curve : Curve,
  shared~ : UInt64 = 0UL,
  shared_group~ : UInt64 = 0UL,
  fade? : SharedScale,
  clip~ : Bool = true,
) -> Bool {
  let scene = self.scene
  guard (fade is None || shared != 0) &&
    scene.is_valid(id) &&
    MotionTrack::to(0, 0, 1, curve) is Some(track) else {
    return false
  }
  if self.items.get(id.idx) is Some(item) && item.id == id {
    return false
  }
  let enter = scene.accepted_frame_id() != 0U &&
    scene.presented_rect(id) is None
  self.items[id.idx] = {
    id,
    track,
    shared,
    shared_group,
    fade: fade.map(mode => (mode, clip)),
    blend: None,
    visible: true,
    returning: false,
    enter,
    accepted: None,
    staged: None,
  }
  true
}

///|
/// Sum layout origins only. The encoder adds current scroll exactly once.
fn Scene::glide_box(self : Scene, slot : Int32) -> @nb.Rect? {
  let r = self.rects[slot]
  let mut x = 0.0
  let mut y = 0.0
  let mut i = slot
  while i >= 0 {
    if (self.control_flags[i] & ctrl_virtual_list) != 0U ||
      (
        self.cold is Some({ springs: Some(st), .. }) &&
        st.candidate_local_xforms.get(self.slot_pack(i)) is Some(xf) &&
        xf.turns()
      ) {
      return None
    }
    x += self.rects[i].x.to_double()
    y += self.rects[i].y.to_double()
    if i == self.root.idx {
      return Some(
        @nb.Rect::new(Float::from_double(x), Float::from_double(y), r.w, r.h),
      )
    }
    i = self.parents[i]
  }
  None
}

///|
fn GlideItem::sample(
  self : GlideItem,
  target : @nb.Rect,
  now : UInt64,
  still : Bool,
  origin : (@nb.Rect, Float)?,
) -> GlideSample {
  let (from, initial, start) = match origin {
    Some((r, alpha)) =>
      (@nb.Rect::new(target.x + r.x, target.y + r.y, r.w, r.h), alpha, now)
    None =>
      match self.accepted {
        Some(a) if a.target != target => (a.shown, a.alpha, now)
        Some(a) if a.active => (a.from, a.initial, a.start)
        None if self.enter => (target, 0.0F, now)
        _ => (target, 1.0F, now)
      }
  }
  let fade_only = still && self.blend is Some(_)
  let from = if fade_only { target } else { from }
  if (!still || fade_only) && (from != target || initial != 1) {
    let track = if fade_only {
      MotionTrack::to(0, 0, 1, Timed(100, Linear)).unwrap()
    } else {
      self.track
    }
    let (p, _, done) = track.sample(
      if now >= start {
        now - start
      } else {
        0UL
      },
    )
    if !done {
      let mix = (a : Float, b : Float) => a + (b - a) * Float::from_double(p)
      let shown = @nb.Rect::new(
        mix(from.x, target.x),
        mix(from.y, target.y),
        max_f(0, mix(from.w, target.w)),
        max_f(0, mix(from.h, target.h)),
      )
      let alpha = mix(initial, 1).clamp(min=0, max=1)
      return { from, target, shown, start, initial, alpha, active: true, }
    }
  }
  {
    from: target,
    target,
    shown: target,
    start: now,
    initial: 1,
    alpha: 1,
    active: false,
  }
}

///|
pub fn Glides::stage(
  self : Glides,
  now : UInt64,
  viewport : (Float, Float),
  still : Bool,
  project~ : Bool = true,
) -> Bool {
  let scene = self.scene
  self.next = viewport
  let still = still ||
    !project ||
    (self.viewport is Some(old) && old != viewport)
  self.draw.clear()
  let dead = []
  self.pair(still, project && self.viewport == Some(viewport))
  let mut moving = self.stage_exits(now, still)
  for slot, item in self.items {
    if !scene.is_valid(item.id) {
      dead.push(slot)
    } else if item.visible && scene.glide_box(slot) is Some(target) {
      let s = item.sample(target, now, still, self.sources.get(slot))
      item.staged = Some(s)
      moving = moving || s.active
    } else {
      item.staged = None
    }
  }
  for i in dead {
    self.items.remove(i)
  }
  guard moving else { return false }
  for slot, item in self.items {
    guard item.staged is Some(s) else { continue }
    let mut dx = s.shown.x - s.target.x
    let mut dy = s.shown.y - s.target.y
    // The nearest projected ancestor already carries its full window displacement.
    let mut i = scene.parents[slot]
    while i >= 0 {
      if self.items.get(i) is Some({ staged: Some(a), .. }) {
        dx -= a.shown.x - a.target.x
        dy -= a.shown.y - a.target.y
        break
      }
      i = scene.parents[i]
    }
    if s.active || dx != 0 || dy != 0 {
      let r = scene.rects[slot]
      let rect = { ..r, x: r.x + dx, y: r.y + dy, w: s.shown.w, h: s.shown.h, }
      self.draw[slot] = {
        rect,
        alpha: s.alpha,
        clip: r.w != rect.w || r.h != rect.h,
        stack: self.mix(item, s),
        corners: None,
      }
    }
  }
  true
}

///|
pub fn Glides::accept(self : Glides) -> Unit {
  self.viewport = Some(self.next)
  self.accept_shared()
  self.finish_exits(false)
  // A key can return without opting into later layout motion.
  self.items.retain((_, item) => {
    !item.returning || item.staged is Some({ active: true, .. })
  })
  for pk, entry in self.exits {
    let i = unpack_stable_id(pk).idx
    let frame = self.draw
      .get(i)
      .unwrap_or({
        rect: self.scene.rects[i],
        alpha: 1,
        clip: false,
        stack: None,
        corners: None,
      })
    self.exits[pk] = (entry.0, frame)
  }
  for _, item in self.items {
    item.accepted = item.staged
    if item.enter && self.scene.presented_rect(item.id) is Some(_) {
      item.enter = false
    }
  }
}

///|
priv struct GlidePass {
  sidecar : SidecarEncoder
  draw : Map[Int32, Projection]
  trailing : Map[Int32, Array[Int32]]
}

///|
impl HostPass for GlidePass with fn sidecar(self) {
  self.sidecar
}

///|
impl HostPass for GlidePass with fn capture(_) {
  None
}

///|
impl HostPass for GlidePass with fn has_view_in(_, _) {
  false
}

///|
impl HostPass for GlidePass with fn projections(self) {
  Some(self.draw)
}

///|
pub fn Glides::encode(
  self : Glides,
  w : Float,
  h : Float,
  scale : Float,
  clear : @nb.Color,
  caps : UInt32,
  revs : Map[UInt64, UInt64],
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise PacketError {
  let scene = self.scene
  let cold = scene.ensure_cold()
  let ext = cold.ensure_ext()
  // Rounded clips, turns and strokes derive hit geometry during encoding.
  // Keep their ordinary layout snapshot, even for nodes culled in the drawing.
  // Even a host without rounded clips uses the snapped inner scissor for hits.
  let capture = (
      ext.ext_node_count > 0 &&
      scene.control_flags.any(f => (f & ctrl_clip_rounded) != 0U)
    ) ||
    ext.strokes is Some(_) ||
    (
      cold.springs is Some(st) &&
      st.candidate_local_xforms.values().any(xf => xf.turns())
    )
  if capture {
    scene.encode_ext(w, h, scale, clear, caps, surface_revs=revs) |> ignore
  }
  let rounds = ext.candidate_rounds
  let strokes = ext.strokes_next
  let turns = cold.turns
  let packet = scene.encode_pass(
    w,
    h,
    scale,
    clear,
    caps,
    revs,
    sidecar => GlidePass::{ sidecar, draw: self.draw, trailing: self.trailing, },
    reuse_frame=capture,
  )
  if capture {
    ext.candidate_rounds = rounds
    ext.strokes_next = strokes
    cold.turns = turns
  }
  packet
}
