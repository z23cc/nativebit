///|
/// Declarative icon source (pure MoonBit, 4-target, R1/R2/R3: zero closures, zero trait objects).
#derive(Eq, Debug)
pub(all) enum IconSource {
  SfSymbol(String, Float, Int32) // name, point_size_pt, weight (0..3)
  RawR8(UInt64) // stable business key resolved via IconPort
}

///|
/// Resolved icon handle and intrinsic logical point size returned by `IconPort::resolve_icon`.
#derive(Eq, Debug)
pub(all) struct IconMetrics {
  icon_id : UInt32
  icon_epoch : UInt32
  width_pt : Float
  height_pt : Float
}

///|
/// Platform icon resolution and lifecycle port (`docs/phase2-p211-inspector-spec.md` §4.1).
/// `release_icon` carries `expected_epoch` so hosts compare-and-remove under a single domain lock.
pub(open) trait IconPort {
  fn icon_epoch(Self) -> UInt32
  fn resolve_icon(Self, source : IconSource) -> IconMetrics?
  fn release_icon(Self, icon_id : UInt32, expected_epoch : UInt32) -> Unit
}

///|
/// Deterministic canonical string key for `IconSource` (uses IEEE-754 hex for floats, zero `Hash`).
pub fn icon_source_key(source : IconSource) -> String {
  match source {
    SfSymbol(name, point_size_pt, weight) => {
      let clean_pt = @nb.sanitize_float(point_size_pt)
      let norm_pt : Float = if clean_pt == 0.0 { 0.0 } else { clean_pt }
      let w = weight.clamp(min=0, max=3)
      "sf|\{format_f32_hex(norm_pt)}|\{w}|\{name}"
    }
    RawR8(key) => "r8|\{key}"
  }
}

///|
/// Pure MoonBit deterministic `IconPort` usable across all 4 targets (`wasm`, `wasm-gc`, `js`,
/// `native`) for unit tests, `--script` replay, and headless hosts.
pub struct DeterministicIconPort {
  priv mut epoch : UInt32
  priv mut next_id : UInt32
  priv raw_specs : Map[UInt64, (Int32, Int32, Bytes)]
  priv live_icons : Map[UInt32, (String, UInt32, Float, Float)]
  priv key_to_id : Map[String, UInt32]
  priv mut release_calls : Int32
}

///|
pub fn DeterministicIconPort::new() -> DeterministicIconPort {
  {
    epoch: 1U,
    next_id: 1U,
    raw_specs: Map([]),
    live_icons: Map([]),
    key_to_id: Map([]),
    release_calls: 0,
  }
}

///|
/// Register a stable `RawR8(key)` bitmap specification so it can be lazily materialized and
/// automatically recreated after `bump_icon_epoch()`.
pub fn DeterministicIconPort::register_raw_r8(
  self : DeterministicIconPort,
  key : UInt64,
  width_px : Int32,
  height_px : Int32,
  alpha : Bytes,
) -> Bool {
  if width_px <= 0 || height_px <= 0 {
    return false
  }
  let expected = width_px.to_int64() * height_px.to_int64()
  if alpha.length().to_int64() != expected {
    return false
  }
  self.raw_specs[key] = (width_px, height_px, alpha)
  true
}

///|
/// Increment `icon_epoch` and invalidate all currently live handles (preserving `raw_specs`).
pub fn DeterministicIconPort::bump_icon_epoch(
  self : DeterministicIconPort,
) -> UInt32 {
  self.epoch = self.epoch + 1U
  if self.epoch == 0U {
    self.epoch = 1U
  }
  self.live_icons.clear()
  self.key_to_id.clear()
  self.epoch
}

///|
/// Simulate host-side eviction/release of a single `icon_id` without bumping `icon_epoch`.
pub fn DeterministicIconPort::evict_icon(
  self : DeterministicIconPort,
  icon_id : UInt32,
) -> Unit {
  match self.live_icons.get(icon_id) {
    Some((k, _, _, _)) => {
      self.live_icons.remove(icon_id)
      match self.key_to_id.get(k) {
        Some(mapped) if mapped == icon_id => self.key_to_id.remove(k)
        _ => ()
      }
    }
    None => ()
  }
}

///|
pub fn DeterministicIconPort::is_live_icon(
  self : DeterministicIconPort,
  icon_id : UInt32,
  expected_epoch : UInt32,
) -> Bool {
  if self.epoch != expected_epoch {
    return false
  }
  match self.live_icons.get(icon_id) {
    Some((_, ep, _, _)) => ep == expected_epoch
    None => false
  }
}

///|
pub fn DeterministicIconPort::live_icon_count(
  self : DeterministicIconPort,
) -> Int32 {
  self.live_icons.length()
}

///|
pub fn DeterministicIconPort::release_call_count(
  self : DeterministicIconPort,
) -> Int32 {
  self.release_calls
}

///|
pub impl IconPort for DeterministicIconPort with fn icon_epoch(self) {
  self.epoch
}

///|
pub impl IconPort for DeterministicIconPort with fn resolve_icon(self, source) {
  let k = icon_source_key(source)
  match self.key_to_id.get(k) {
    Some(existing_id) =>
      match self.live_icons.get(existing_id) {
        Some((_, ep, w_pt, h_pt)) if ep == self.epoch =>
          return Some({
            icon_id: existing_id,
            icon_epoch: ep,
            width_pt: w_pt,
            height_pt: h_pt,
          })
        _ => self.key_to_id.remove(k)
      }
    None => ()
  }
  let (w_pt, h_pt) = match source {
    SfSymbol(name, point_size_pt, _) => {
      let clean_pt = @nb.sanitize_float(point_size_pt)
      if name.is_empty() || clean_pt <= 0.0 {
        return None
      }
      (clean_pt, clean_pt)
    }
    RawR8(raw_key) =>
      match self.raw_specs.get(raw_key) {
        Some((w_px, h_px, _)) => (Float::from_int(w_px), Float::from_int(h_px))
        None => return None
      }
  }
  let id = self.next_id
  self.next_id = self.next_id + 1U
  if self.next_id == 0U {
    self.next_id = 1U
  }
  self.live_icons[id] = (k, self.epoch, w_pt, h_pt)
  self.key_to_id[k] = id
  Some({ icon_id: id, icon_epoch: self.epoch, width_pt: w_pt, height_pt: h_pt, })
}

///|
pub impl IconPort for DeterministicIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  self.release_calls = self.release_calls + 1
  if self.epoch != expected_epoch {
    return
  }
  match self.live_icons.get(icon_id) {
    Some((k, ep, _, _)) if ep == expected_epoch => {
      self.live_icons.remove(icon_id)
      match self.key_to_id.get(k) {
        Some(mapped) if mapped == icon_id => self.key_to_id.remove(k)
        _ => ()
      }
    }
    _ => ()
  }
}
