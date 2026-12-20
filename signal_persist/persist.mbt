///|
/// Application state a window persists besides its scroll and focus: a
/// versioned payload the app writes and reads back.
pub(all) struct PersistHooks {
  version : Int32
  /// The payload to save.
  persist : () -> String
  /// Applies a saved payload; `false` when it cannot (the bundle is dropped).
  restore : (String) -> Bool
}

///|
/// How a restore went: what applied, what still waits for its data, what
/// was skipped.
#derive(Eq, Debug)
pub(all) struct PersistRestoreReport {
  version_mismatch : Bool
  app_restored : Bool
  applied_scrolls : Int32
  pending_vl_scrolls : Int32
  expired_vl_scrolls : Int32
  missing_keys : Int32
  duplicate_keys : Int32
  focus_restored : Bool
  warnings : Array[String]
}

///|
pub fn PersistRestoreReport::empty() -> PersistRestoreReport {
  {
    version_mismatch: false,
    app_restored: false,
    applied_scrolls: 0,
    pending_vl_scrolls: 0,
    expired_vl_scrolls: 0,
    missing_keys: 0,
    duplicate_keys: 0,
    focus_restored: false,
    warnings: [],
  }
}

///|
priv struct PendingList {
  key : UInt64
  first_row : Int32
  offset_bits : UInt64
  /// `0` for a variable-height list.
  row_h_bits : UInt64
  mut wait_frames : Int32
}

///|
priv struct Pending {
  plain : Array[(UInt64, UInt64, UInt64)]
  lists : Array[PendingList]
  mut focused_key : UInt64
  max_wait : Int32
  app_restored : Bool
  mut applied : Int32
  mut expired : Int32
  mut missing : Int32
  mut duplicate : Int32
  mut focus_restored : Bool
  warnings : Array[String]
}

///|
fn Pending::report(self : Pending) -> PersistRestoreReport {
  {
    version_mismatch: false,
    app_restored: self.app_restored,
    applied_scrolls: self.applied,
    pending_vl_scrolls: self.lists.length(),
    expired_vl_scrolls: self.expired,
    missing_keys: self.missing,
    duplicate_keys: self.duplicate,
    focus_restored: self.focus_restored,
    warnings: self.warnings.copy(),
  }
}

///|
/// Persistence of one window: exports its scroll offsets, list anchors, focus
/// and app payload as a bundle, and restores one after the layout that has
/// the nodes to restore into. A list anchor whose list has no rows or no
/// height yet waits for them, up to a bound of rendered frames.
pub struct SignalPersist {
  priv driver : @signal.SceneDriver
  priv hooks : PersistHooks?
  priv lists : Array[@signal.VarListHandle]
  priv mut pending : Pending?
  priv mut report : PersistRestoreReport?
  /// A waiting list anchor already counted this frame's wait.
  priv mut waited : Bool
}

///|
/// Persistence for the window `ext` extends, attached before every other
/// part, so a restored list anchor is in place before the list converges.
pub fn SignalPersist::new(
  ext : @signal.WorkbenchExt,
  hooks? : PersistHooks,
) -> SignalPersist {
  let p : SignalPersist = {
    driver: ext.driver(),
    hooks,
    lists: [],
    pending: None,
    report: None,
    waited: false,
  }
  ext.attach(
    @signal.ExtPart::new(
      before_layout=_ => p.waited = false,
      after_layout=_ => p.step(),
      needs_frame=() => p.pending is Some(_),
      teardown=() => p.pending = None,
    ),
    first=true,
  )
  p
}

///|
/// Includes `list` in exports and restores (its anchor is a row and offset).
pub fn SignalPersist::track_var_list(
  self : SignalPersist,
  list : @signal.VarListHandle,
) -> Unit {
  self.lists.push(list)
}

///|
fn SignalPersist::var_list(
  self : SignalPersist,
  key : UInt64,
) -> @signal.VarListHandle? {
  for l in self.lists {
    if l.node().key() == key && self.driver.scene().is_valid(l.id()) {
      return Some(l)
    }
  }
  None
}

///|
/// The window as a bundle: the app payload, focus, and the scroll offset of
/// every uniquely keyed scroll container and list.
pub fn SignalPersist::export_bundle(self : SignalPersist) -> String {
  let scene = self.driver.scene()
  let (version, payload) = match self.hooks {
    Some(h) => (h.version, (h.persist)())
    None => (0, "")
  }
  let slice = scene.export_ui_slice()
  for l in self.lists {
    let k = l.node().key()
    guard k != 0UL && scene.is_valid(l.id()) && !scene.is_key_duplicated(k) else {
      continue
    }
    let (row, off) = l.anchor()
    slice.scrolls.push(
      VirtualListAnchor(k, row, off.reinterpret_as_uint64(), 0UL),
    )
  }
  encode_persist_bundle(version, payload, slice)
}

///|
/// The progress of the last restore.
pub fn SignalPersist::last_restore_report(
  self : SignalPersist,
) -> PersistRestoreReport? {
  self.report
}

///|
fn SignalPersist::drop_with_mismatch(
  self : SignalPersist,
) -> PersistRestoreReport {
  let rep = { ..PersistRestoreReport::empty(), version_mismatch: true, }
  self.pending = None
  self.report = Some(rep)
  rep
}

///|
/// Restores a bundle. A malformed one, or one of another version, is dropped
/// whole (`version_mismatch`). The app payload applies now; scroll offsets,
/// list anchors and focus after the next layout.
pub fn SignalPersist::restore(
  self : SignalPersist,
  serialized : String,
  max_vl_wait_frames~ : Int32 = 120,
) -> PersistRestoreReport {
  guard decode_persist_bundle(serialized) is Some((app_ver, payload, slice)) else {
    return self.drop_with_mismatch()
  }
  let mut app_restored = false
  if self.hooks is Some(h) {
    guard app_ver == h.version && (h.restore)(payload) else {
      return self.drop_with_mismatch()
    }
    app_restored = true
  }
  let plain = []
  let lists = []
  for a in slice.scrolls {
    match a {
      PlainScroll(k, sx, sy) => plain.push((k, sx, sy))
      VirtualListAnchor(k, fr, off, rh) =>
        lists.push({
          key: k,
          first_row: fr,
          offset_bits: off,
          row_h_bits: rh,
          wait_frames: 0,
        })
    }
  }
  let pending : Pending = {
    plain,
    lists,
    focused_key: slice.focused_key,
    max_wait: if max_vl_wait_frames > 0 {
      max_vl_wait_frames
    } else {
      1
    },
    app_restored,
    applied: 0,
    expired: 0,
    missing: 0,
    duplicate: 0,
    focus_restored: false,
    warnings: [],
  }
  self.pending = Some(pending)
  let rep = pending.report()
  self.report = Some(rep)
  self.driver.scene().mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
  rep
}

///|
fn hex(v : UInt64) -> String {
  u64_to_hex(v)
}

///|
/// One list anchor against the current scene: `true` when it is settled
/// (applied, mismatched or expired), `false` while it waits for its data.
fn SignalPersist::apply_list(
  self : SignalPersist,
  p : Pending,
  vl : PendingList,
) -> Bool {
  let scene = self.driver.scene()
  if scene.is_key_duplicated(vl.key) {
    p.duplicate = p.duplicate + 1
    p.warnings.push("duplicate VL key skipped: " + hex(vl.key))
    return true
  }
  let id = scene.find_unique_by_key(vl.key)
  if vl.row_h_bits == 0UL {
    match self.var_list(vl.key) {
      Some(l) if scene.var_vl_restore_ready(id) && l.total_rows() > 0 => {
        let raw = vl.offset_bits.reinterpret_as_double()
        let off = if raw.is_nan() || raw.is_inf() || raw < 0.0 {
          0.0
        } else {
          raw
        }
        l.restore_anchor(vl.first_row, off)
        p.applied = p.applied + 1
        return true
      }
      _ =>
        if scene.virtual_list_restore_ready(id) is Some(_) {
          p.warnings.push(
            "VL restore kind mismatch (var anchor on fixed list): " +
            hex(vl.key),
          )
          return true
        }
    }
  } else {
    match scene.virtual_list_restore_ready(id) {
      Some(cur_h) => {
        let sy = @engine.decode_vl_anchor(
          vl.first_row,
          vl.offset_bits,
          vl.row_h_bits,
          cur_h,
        )
        scene.apply_scroll_request(id, 0.0, sy) |> ignore
        p.applied = p.applied + 1
        return true
      }
      None =>
        if scene.var_vl_restore_ready(id) {
          p.warnings.push(
            "VL restore kind mismatch (fixed anchor on var list): " +
            hex(vl.key),
          )
          return true
        }
    }
  }
  // A frame lays out more than once; it counts as one frame of waiting.
  if !self.waited {
    vl.wait_frames = vl.wait_frames + 1
  }
  guard vl.wait_frames >= p.max_wait else { return false }
  p.expired = p.expired + 1
  p.warnings.push("VL restore expired waiting for data: " + hex(vl.key))
  true
}

///|
/// The restore step, after layout: plain scrolls, the list anchors that are
/// ready, then focus once. `true` when it scrolled anything, so layout runs
/// again with the new offsets.
fn SignalPersist::step(self : SignalPersist) -> Bool {
  guard self.pending is Some(p) else { return false }
  let scene = self.driver.scene()
  let applied_before = p.applied
  for item in p.plain {
    let (k, sx, sy) = item
    if scene.is_key_duplicated(k) {
      p.duplicate = p.duplicate + 1
      p.warnings.push("duplicate scroll key skipped: " + hex(k))
    } else {
      let id = scene.find_unique_by_key(k)
      if id.is_present() {
        scene.apply_scroll_request(
          id,
          sx.reinterpret_as_double(),
          sy.reinterpret_as_double(),
        )
        |> ignore
        p.applied = p.applied + 1
      } else {
        p.missing = p.missing + 1
      }
    }
  }
  p.plain.clear()
  let waiting = p.lists.filter(vl => !self.apply_list(p, vl))
  self.waited = true
  p.lists.clear()
  p.lists.append(waiting)
  if p.focused_key != 0UL {
    let fk = p.focused_key
    p.focused_key = 0UL
    if scene.is_key_duplicated(fk) {
      p.duplicate = p.duplicate + 1
      p.warnings.push("duplicate focus key skipped: " + hex(fk))
    } else {
      let id = scene.find_unique_by_key(fk)
      if !id.is_present() {
        p.missing = p.missing + 1
      } else if self.driver.focus_id(id) {
        p.focus_restored = true
      }
    }
  }
  self.report = Some(p.report())
  if p.lists.is_empty() {
    self.pending = None
  }
  p.applied != applied_before
}
