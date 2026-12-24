///|
/// Controlled host offscreen surface escape hatch port & pure-value descriptors
/// (`docs/phase3-spec.md` §3.3).
/// Pure MoonBit, R1/R2/R3 compliant; completely unreachable from `examples/web_preview.wasm`.
#derive(Eq, Debug)
pub(all) struct SurfaceRef {
  id : UInt32
  gen : UInt32
}

///|
pub fn SurfaceRef::invalid() -> SurfaceRef {
  { id: 0U, gen: 0U, }
}

///|
pub fn SurfaceRef::is_valid(self : SurfaceRef) -> Bool {
  self.id > 0U && self.gen > 0U
}

///|
pub fn SurfaceRef::pack(self : SurfaceRef) -> UInt64 {
  (self.gen.to_uint64() << 32) | self.id.to_uint64()
}

///|
/// Texture-to-quad fit policy for `NB_EXT_SURFACE_QUAD` (`p3 & 0xFF`).
#derive(Eq, Debug)
pub(all) enum SurfaceFit {
  Stretch
  TopLeft1to1
  /// The surface over and over from the top left, one of its pixels for one of the screen. A host
  /// without `host_cap_surface_tile` shows the background alone.
  Tile
}

///|
/// The capabilities a host needs to draw a surface this way.
pub fn SurfaceFit::caps(self : SurfaceFit) -> UInt32 {
  if self is Tile {
    host_cap_offscreen_surface | host_cap_surface_tile
  } else {
    host_cap_offscreen_surface
  }
}

///|
pub fn SurfaceFit::to_wire(self : SurfaceFit) -> UInt32 {
  match self {
    Stretch => 0U
    TopLeft1to1 => 1U
    Tile => 2U
  }
}

///|
pub fn SurfaceFit::from_wire(code : UInt32) -> SurfaceFit? {
  match code {
    0U => Some(Stretch)
    1U => Some(TopLeft1to1)
    2U => Some(Tile)
    _ => None
  }
}

///|
/// Cold per-node surface declaration attached to a `FrameArena` Box node.
#derive(Eq, Debug)
pub(all) struct SurfaceSpec {
  surface : SurfaceRef
  fit : SurfaceFit
  straight_alpha : Bool
}

///|
pub fn SurfaceSpec::wire_flags(self : SurfaceSpec) -> UInt32 {
  let fit_bits = self.fit.to_wire()
  if self.straight_alpha {
    fit_bits | 0x100U
  } else {
    fit_bits
  }
}

///|
/// Static-generic-only host surface port (`docs/phase3-spec.md` §3.3.1, zero trait objects).
/// - Live surfaces MUST report monotonic non-zero `revision >= 1UL` (incremented on publish/resize).
/// - Destroyed / unknown / stale-gen surfaces MUST report `is_alive == false` and `revision == 0UL`
///   so `Runtime::poll_surfaces` detects destruction as a revision transition and repaints placeholder.
pub(open) trait SurfacePort {
  fn is_alive(Self, SurfaceRef) -> Bool
  fn size_px(Self, SurfaceRef) -> (Int32, Int32)?
  fn revision(Self, SurfaceRef) -> UInt64
  fn release(Self, SurfaceRef) -> Unit
}

///|
priv struct MockSurfaceEntry {
  gen : UInt32
  mut width_px : Int32
  mut height_px : Int32
  mut rev : UInt64
  mut alive : Bool
}

///|
/// Pure MoonBit deterministic `SurfacePort` for 4-target tests and headless `--script surface-ext`.
struct MockSurfacePort {
  mut next_id : UInt32
  mut next_gen : UInt32
  entries : Map[UInt32, MockSurfaceEntry]
  mut release_count : Int32
}

///|
pub fn MockSurfacePort::new() -> MockSurfacePort {
  { next_id: 1U, next_gen: 1U, entries: Map([]), release_count: 0, }
}

///|
pub fn MockSurfacePort::create(
  self : MockSurfacePort,
  width_px : Int32,
  height_px : Int32,
) -> SurfaceRef {
  if width_px <= 0 || height_px <= 0 {
    return SurfaceRef::invalid()
  }
  let id = self.next_id
  let gen = self.next_gen
  self.next_id = self.next_id + 1U
  if self.next_id == 0U {
    self.next_id = 1U
  }
  self.next_gen = self.next_gen + 1U
  if self.next_gen == 0U {
    self.next_gen = 1U
  }
  self.entries[id] = { gen, width_px, height_px, rev: 1UL, alive: true, }
  { id, gen, }
}

///|
pub fn MockSurfacePort::publish(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> Bool {
  if !ref_.is_valid() {
    return false
  }
  match self.entries.get(ref_.id) {
    Some(e) if e.alive && e.gen == ref_.gen => {
      e.rev = e.rev + 1UL
      if e.rev == 0UL {
        e.rev = 1UL
      }
      true
    }
    _ => false
  }
}

///|
pub fn MockSurfacePort::resize(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
  width_px : Int32,
  height_px : Int32,
) -> Bool {
  if !ref_.is_valid() || width_px <= 0 || height_px <= 0 {
    return false
  }
  match self.entries.get(ref_.id) {
    Some(e) if e.alive && e.gen == ref_.gen => {
      e.width_px = width_px
      e.height_px = height_px
      e.rev = e.rev + 1UL
      if e.rev == 0UL {
        e.rev = 1UL
      }
      true
    }
    _ => false
  }
}

///|
pub fn MockSurfacePort::destroy(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> Bool {
  if !ref_.is_valid() {
    return false
  }
  match self.entries.get(ref_.id) {
    Some(e) if e.alive && e.gen == ref_.gen => {
      e.alive = false
      e.rev = 0UL
      true
    }
    _ => false
  }
}

///|
pub fn MockSurfacePort::release_count(self : MockSurfacePort) -> Int32 {
  self.release_count
}

///|
pub fn MockSurfacePort::is_alive(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> Bool {
  if !ref_.is_valid() {
    return false
  }
  match self.entries.get(ref_.id) {
    Some(e) => e.alive && e.gen == ref_.gen
    None => false
  }
}

///|
pub fn MockSurfacePort::size_px(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> (Int32, Int32)? {
  if !ref_.is_valid() {
    return None
  }
  match self.entries.get(ref_.id) {
    Some(e) if e.alive && e.gen == ref_.gen => Some((e.width_px, e.height_px))
    _ => None
  }
}

///|
pub fn MockSurfacePort::revision(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> UInt64 {
  if !ref_.is_valid() {
    return 0UL
  }
  match self.entries.get(ref_.id) {
    Some(e) if e.alive && e.gen == ref_.gen => e.rev
    _ => 0UL
  }
}

///|
pub fn MockSurfacePort::release(
  self : MockSurfacePort,
  ref_ : SurfaceRef,
) -> Unit {
  self.release_count = self.release_count + 1
  let _ = self.destroy(ref_)
}

///|
pub impl SurfacePort for MockSurfacePort with fn is_alive(self, ref_) {
  self.is_alive(ref_)
}

///|
pub impl SurfacePort for MockSurfacePort with fn size_px(self, ref_) {
  self.size_px(ref_)
}

///|
pub impl SurfacePort for MockSurfacePort with fn revision(self, ref_) {
  self.revision(ref_)
}

///|
pub impl SurfacePort for MockSurfacePort with fn release(self, ref_) {
  self.release(ref_)
}
