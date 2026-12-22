///|
/// Icons and offscreen surfaces of a `WorkbenchExt` window: the icon handles
/// it resolved through its `IconPort`, and the surface revisions it last drew.
/// Both are per window, so windows sharing a port or a surface each track what
/// they themselves showed.

///|
priv struct IconCache {
  /// Resolved handles by `icon_source_key`, valid for `epoch`.
  handles : Map[String, @engine.IconMetrics]
  mut epoch : UInt32
  /// `r8_icon_atlas` was dropped after a second `NeedIconRefresh` in a row;
  /// it comes back once the port's epoch moves.
  mut downgraded : Bool
  /// `NeedIconRefresh` answers since the last `Accepted`.
  mut refreshes : Int32
}

///|
fn IconCache::new() -> IconCache {
  { handles: Map([]), epoch: 0U, downgraded: false, refreshes: 0, }
}

///|
/// Releases every handle held, each against the epoch it was resolved in.
fn IconCache::release_all(self : IconCache, port : &@engine.IconPort) -> Unit {
  for _, m in self.handles {
    port.release_icon(m.icon_id, m.icon_epoch)
  }
  self.handles.clear()
}

///|
/// Resolves the icons the scene shows at epoch `ep`, releases the handles no
/// node uses any more, and hands the scene the resolved ids. An icon the port
/// cannot resolve at `ep` is left out and drawn as its placeholder.
fn IconCache::sync(
  self : IconCache,
  scene : @engine.Scene,
  port : &@engine.IconPort,
  ep : UInt32,
) -> Unit {
  if ep != self.epoch {
    // Handles of another epoch are gone on the host side: forget, never release.
    self.handles.clear()
    self.epoch = ep
  }
  let active = scene.active_icon_sources()
  let used : Map[String, Bool] = Map([])
  for pair in active {
    used[@engine.icon_source_key(pair.1)] = true
  }
  let evict : Array[String] = []
  for k, m in self.handles {
    if !used.contains(k) {
      port.release_icon(m.icon_id, m.icon_epoch)
      evict.push(k)
    }
  }
  for k in evict {
    self.handles.remove(k)
  }
  let resolved : Map[UInt64, UInt32] = Map([])
  for pair in active {
    let (id, src) = pair
    let k = @engine.icon_source_key(src)
    let metrics = match self.handles.get(k) {
      Some(m) if m.icon_epoch == ep => Some(m)
      _ =>
        match port.resolve_icon(src) {
          Some(m) if m.icon_id > 0U && m.icon_epoch == ep => {
            self.handles[k] = m
            Some(m)
          }
          Some(m) => {
            if m.icon_id > 0U {
              port.release_icon(m.icon_id, m.icon_epoch)
            }
            None
          }
          None => None
        }
    }
    if metrics is Some(m) {
      resolved[engine_pack(id)] = m.icon_id
    }
  }
  scene.set_resolved_icons(resolved, ep)
}

///|
/// Sets the port icons resolve through; `None` draws every icon as its
/// placeholder. Handles from a previous port are released to it first.
pub fn WorkbenchExt::set_icon_port(
  self : WorkbenchExt,
  port : &@engine.IconPort?,
) -> Unit {
  if self.icon_port is Some(old) {
    self.icons.release_all(old)
  }
  // Released ids must not be drawn: placeholders until the new port resolves.
  self.driver.scene.set_resolved_icons(Map([]), 0U)
  self.icon_port = port
  self.icons.epoch = 0U
  self.icons.downgraded = false
  self.icons.refreshes = 0
  self.driver.scene.mark_dirty(@engine.dirty_paint)
}

///|
/// Releases every icon handle this window holds (window teardown).
pub fn WorkbenchExt::release_icons(self : WorkbenchExt) -> Unit {
  if self.icon_port is Some(port) {
    self.icons.release_all(port)
  }
}

///|
/// Number of icon handles this window holds.
pub fn WorkbenchExt::held_icons(self : WorkbenchExt) -> Int32 {
  self.icons.handles.length()
}

///|
/// Icon work of one encode: an `r8_icon_atlas` dropped after refreshes comes
/// back once the port moved to a new epoch, then the icons resolve.
fn WorkbenchExt::sync_icons(self : WorkbenchExt) -> Unit {
  guard self.icon_port is Some(port) else {
    self.driver.scene.set_resolved_icons(Map([]), 0U)
    return
  }
  let ep = port.icon_epoch()
  if ep != self.icons.epoch &&
    self.icons.downgraded &&
    (self.host_caps & @engine.host_cap_r8_icon_atlas) != 0U {
    self.effective_caps = self.effective_caps | @engine.host_cap_r8_icon_atlas
    self.icons.downgraded = false
  }
  self.icons.sync(self.driver.scene, port, ep)
}

///|
/// `NeedIconRefresh`: the first in a row drops every handle and resolves again
/// at the port's current epoch; the second drops `r8_icon_atlas`, so the icons
/// draw as placeholders until the epoch moves. The scene already owes the
/// packet (`dirty_paint`).
fn WorkbenchExt::icon_refresh(self : WorkbenchExt) -> Unit {
  self.icons.refreshes = self.icons.refreshes + 1
  if self.icons.refreshes == 1 {
    if self.icon_port is Some(port) {
      self.icons.release_all(port)
    }
    self.icons.epoch = 0U
  } else if (self.effective_caps & @engine.host_cap_r8_icon_atlas) != 0U {
    self.effective_caps = self.effective_caps &
      @engine.host_cap_r8_icon_atlas.lnot()
    self.icons.downgraded = true
  }
}

///|
/// Compares the revision of every surface the scene shows with the one this
/// window last saw, and owes a repaint (no layout) when one moved, was resized
/// or destroyed. Call it before asking whether a step is due, for each window:
/// windows that share a surface each see the change. While a frame is in
/// flight it sees nothing: the repaint it would owe is cleared when that frame
/// settles, so the revision is left for the first poll after it.
pub fn[S : @engine.SurfacePort] WorkbenchExt::poll_surfaces(
  self : WorkbenchExt,
  port : S,
) -> Bool {
  guard !(self.driver.phase() is InFlight) else { return false }
  let seen = self.surface_revs
  let active = self.driver.scene.active_surface_refs()
  if active.is_empty() {
    seen.clear()
    return false
  }
  let live : Map[UInt64, Bool] = Map([])
  let mut changed = false
  for pair in active {
    let sref = pair.1
    guard sref.is_valid() else { continue }
    let pk = sref.pack()
    guard !live.contains(pk) else { continue }
    live[pk] = true
    let rev = port.revision(sref)
    if seen.get(pk) is Some(prev) && prev == rev {
      continue
    }
    seen[pk] = rev
    changed = true
  }
  let dead : Array[UInt64] = []
  for pk, _ in seen {
    if !live.contains(pk) {
      dead.push(pk)
    }
  }
  for pk in dead {
    seen.remove(pk)
  }
  guard changed &&
    (self.effective_caps & @engine.host_cap_offscreen_surface) != 0U else {
    return false
  }
  self.driver.scene.mark_dirty(@engine.dirty_paint)
  true
}

///|
/// Binds the offscreen surface `node` shows; `None` shows none.
pub fn WorkbenchExt::bind_surface(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> @engine.SurfaceSpec?,
) -> Unit {
  let scene = self.driver.scene
  let id = node.id()
  node
  .scope()
  .effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_node_surface(id, v) |> ignore
    }
  })
}

///|
/// Binds the icon `node` draws and its tint; `None` draws none.
pub fn WorkbenchExt::bind_icon(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> (@engine.IconSource, @nb.Color)?,
) -> Unit {
  let scene = self.driver.scene
  let id = node.id()
  node
  .scope()
  .effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_node_icon(id, v) |> ignore
    }
  })
}
